import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Thresholds for deciding that two photos show the same scene.
class GroupingParams {
  const GroupingParams({
    required this.weakSim,
    required this.strongSim,
    this.burstWindow = const Duration(seconds: 90),
    this.maxGpsMeters = 150,
    this.copyHashBits = 6,
  });

  /// Cosine similarity that is enough when time (and GPS) also agree.
  final double weakSim;

  /// Cosine similarity that is enough on its own (no usable time or place).
  final double strongSim;

  /// Photos further apart in time than this are not a "burst".
  final Duration burstWindow;

  /// Photos with GPS further apart than this are never a burst.
  final double maxGpsMeters;

  /// dHash Hamming distance at or below which a photo is a resized/re-encoded copy.
  final int copyHashBits;

  /// [strictness] in [-1, 1]: negative groups more eagerly, positive less.
  GroupingParams adjusted(double strictness) => GroupingParams(
        weakSim: (weakSim + 0.08 * strictness).clamp(0.3, 0.99),
        strongSim: (strongSim + 0.05 * strictness).clamp(0.5, 0.995),
        burstWindow: burstWindow,
        maxGpsMeters: maxGpsMeters,
        copyHashBits: copyHashBits,
      );
}

/// Everything the grouper needs, as plain typed data so it can be sent to an
/// isolate.  Index i refers to the i-th photo in all arrays.
class GroupingInput {
  GroupingInput({
    required this.dim,
    required this.embeddings,
    required this.dhash,
    required this.timeMs,
    required this.lat,
    required this.lon,
  });

  final int dim;

  /// n * dim, each row L2-normalised.
  final Float32List embeddings;
  final Int64List dhash;

  /// Reliable capture time in ms since epoch, or -1 when unknown.
  final Int64List timeMs;

  /// NaN when unknown.
  final Float64List lat, lon;

  int get length => dhash.length;
}

enum EdgeKind { burst, lookalike, copy }

class GroupResult {
  GroupResult(this.members, this.kind);
  final List<int> members;
  final EdgeKind kind;
}

/// Groups near-identical photos.
///
/// Candidate pairs come from two passes:
///  1. photos taken within [GroupingParams.burstWindow] of each other (and not
///     far apart by GPS) that look at least weakly alike;
///  2. any two photos that look strongly alike, or whose dHash says one is a
///     copy of the other, regardless of metadata (for backups with lost dates).
/// Pairs are then merged strongest-first, and two clusters only merge when
/// their centroids are still similar, which stops long chains of slowly
/// changing photos from collapsing into one group.
/// Runs [groupPhotos] on another isolate.  Top level so the closure captures
/// only its arguments, never a caller's state or UI callbacks.
Future<List<GroupResult>> groupPhotosInBackground(GroupingInput input, GroupingParams params) =>
    Isolate.run(() => groupPhotos(input, params));

List<GroupResult> groupPhotos(GroupingInput input, GroupingParams p, {void Function(double)? onProgress}) {
  final n = input.length;
  if (n < 2) return [];
  final d = input.dim;
  final emb = input.embeddings;
  final vec = Float32x4List.view(emb.buffer, emb.offsetInBytes, n * d ~/ 4);
  final d4 = d ~/ 4;

  double dot(int i, int j) {
    var acc = Float32x4.zero();
    final a = i * d4, b = j * d4;
    for (var k = 0; k < d4; k++) {
      acc += vec[a + k] * vec[b + k];
    }
    return acc.x + acc.y + acc.z + acc.w;
  }

  final edges = <_Edge>[];
  // Pairs already examined (i < j, keyed i * n + j).  Only the time sweep and
  // the LSH pass record here; the exhaustive pass just checks it.
  final seen = <int>{};
  void consider(int i, int j, bool inBurstWindow) {
    final s = dot(i, j);
    if (s >= p.strongSim) {
      edges.add(_Edge(i, j, s, inBurstWindow ? EdgeKind.burst : EdgeKind.lookalike));
    } else if (s >= p.weakSim && _hamming(input.dhash[i], input.dhash[j]) <= p.copyHashBits) {
      edges.add(_Edge(i, j, s, EdgeKind.copy));
    } else if (s >= p.weakSim && inBurstWindow) {
      edges.add(_Edge(i, j, s, EdgeKind.burst));
    }
  }

  // Pass 1: time sweep.
  final timed = [for (var i = 0; i < n; i++) if (input.timeMs[i] >= 0) i]
    ..sort((a, b) => input.timeMs[a].compareTo(input.timeMs[b]));
  final window = p.burstWindow.inMilliseconds;
  for (var a = 0; a < timed.length; a++) {
    final i = timed[a];
    for (var b = a + 1; b < timed.length && input.timeMs[timed[b]] - input.timeMs[i] <= window; b++) {
      final j = timed[b];
      if (_metersApart(input, i, j) > p.maxGpsMeters) continue;
      final (lo, hi) = i < j ? (i, j) : (j, i);
      seen.add(lo * n + hi);
      consider(lo, hi, true);
    }
  }
  onProgress?.call(0.1);

  // Pass 2: global visual search.  Exhaustive for small libraries, LSH buckets
  // of random-hyperplane signatures for large ones.
  if (n <= 6000) {
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        if (!seen.contains(i * n + j)) consider(i, j, false);
      }
      if (i % 200 == 0) onProgress?.call(0.1 + 0.8 * i / n);
    }
  } else {
    final buckets = _lshBuckets(input);
    var done = 0;
    for (final bucket in buckets) {
      for (var a = 0; a < bucket.length; a++) {
        for (var b = a + 1; b < bucket.length; b++) {
          final i = bucket[a], j = bucket[b];
          final (lo, hi) = i < j ? (i, j) : (j, i);
          if (seen.add(lo * n + hi)) consider(lo, hi, false);
        }
      }
      if (++done % 500 == 0) onProgress?.call(0.1 + 0.8 * done / buckets.length);
    }
  }
  onProgress?.call(0.9);

  return _cluster(edges, input, p);
}

class _Edge {
  _Edge(this.i, this.j, this.sim, this.kind);
  final int i, j;
  final double sim;
  final EdgeKind kind;
}

List<GroupResult> _cluster(List<_Edge> edges, GroupingInput input, GroupingParams p) {
  final n = input.length, d = input.dim;
  final parent = List<int>.generate(n, (i) => i);
  final size = List<int>.filled(n, 1);
  final centroid = <int, Float32List>{};
  final kinds = <int, Set<EdgeKind>>{};

  int find(int x) {
    while (parent[x] != x) {
      parent[x] = parent[parent[x]];
      x = parent[x];
    }
    return x;
  }

  Float32List sumOf(int root) =>
      centroid[root] ?? Float32List.sublistView(input.embeddings, root * d, root * d + d);

  double cosine(Float32List a, Float32List b) {
    var ab = 0.0, aa = 0.0, bb = 0.0;
    for (var k = 0; k < d; k++) {
      ab += a[k] * b[k];
      aa += a[k] * a[k];
      bb += b[k] * b[k];
    }
    return ab / math.sqrt(aa * bb + 1e-12);
  }

  edges.sort((a, b) => b.sim.compareTo(a.sim));
  for (final e in edges) {
    final ra = find(e.i), rb = find(e.j);
    if (ra == rb) continue;
    final ca = sumOf(ra), cb = sumOf(rb);
    // Copies are merged unconditionally; otherwise the merged group must stay coherent.
    if (e.kind != EdgeKind.copy && (size[ra] > 1 || size[rb] > 1) && cosine(ca, cb) < p.weakSim) continue;
    final (big, small) = size[ra] >= size[rb] ? (ra, rb) : (rb, ra);
    final merged = Float32List(d);
    for (var k = 0; k < d; k++) {
      merged[k] = ca[k] + cb[k];
    }
    parent[small] = big;
    size[big] += size[small];
    centroid[big] = merged;
    centroid.remove(small);
    kinds[big] = {...?kinds[big], ...?kinds[small], e.kind};
    kinds.remove(small);
  }

  final groups = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    final r = find(i);
    if (size[r] > 1) (groups[r] ??= []).add(i);
  }
  return [
    for (final MapEntry(key: root, value: members) in groups.entries)
      GroupResult(members, _summarise(kinds[root] ?? const {})),
  ];
}

EdgeKind _summarise(Set<EdgeKind> kinds) {
  if (kinds.contains(EdgeKind.burst)) return EdgeKind.burst;
  if (kinds.length == 1 && kinds.single == EdgeKind.copy) return EdgeKind.copy;
  return EdgeKind.lookalike;
}

int _hamming(int a, int b) {
  var x = a ^ b, c = 0;
  while (x != 0) {
    x &= x - 1;
    c++;
  }
  return c;
}

double _metersApart(GroupingInput g, int i, int j) {
  final la1 = g.lat[i], lo1 = g.lon[i], la2 = g.lat[j], lo2 = g.lon[j];
  if (la1.isNaN || la2.isNaN || lo1.isNaN || lo2.isNaN) return 0; // unknown: don't veto
  const r = 6371000.0, rad = math.pi / 180;
  final dLat = (la2 - la1) * rad, dLon = (lo2 - lo1) * rad;
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(la1 * rad) * math.cos(la2 * rad) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// Buckets of photo indices that are likely neighbours.
List<List<int>> _lshBuckets(GroupingInput g) {
  const bands = 12, bits = 10;
  final n = g.length, d = g.dim;
  final rnd = math.Random(42);
  double gauss() => math.sqrt(-2 * math.log(1 - rnd.nextDouble())) * math.cos(2 * math.pi * rnd.nextDouble());
  final planes = Float32List.fromList([for (var k = 0; k < bands * bits * d; k++) gauss()]);

  final tables = <Map<int, List<int>>>[for (var b = 0; b < bands; b++) {}];
  for (var i = 0; i < n; i++) {
    final row = i * d;
    for (var b = 0; b < bands; b++) {
      var key = 0;
      for (var k = 0; k < bits; k++) {
        final pl = (b * bits + k) * d;
        var s = 0.0;
        for (var t = 0; t < d; t++) {
          s += planes[pl + t] * g.embeddings[row + t];
        }
        if (s > 0) key |= 1 << k;
      }
      (tables[b][key] ??= []).add(i);
    }
  }
  return [
    for (final t in tables)
      for (final bucket in t.values)
        if (bucket.length > 1 && bucket.length < 2000) bucket,
  ];
}
