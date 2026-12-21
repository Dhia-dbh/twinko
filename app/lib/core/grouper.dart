import 'dart:async';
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
    Int64List? order,
  }) : order = order ?? timeMs;

  final int dim;

  /// n * dim, each row L2-normalised.
  final Float32List embeddings;
  final Int64List dhash;

  /// Reliable capture time in ms since epoch, or -1 when unknown.
  final Int64List timeMs;

  /// NaN when unknown.
  final Float64List lat, lon;

  /// Time the photos are added in, newest first: capture time, else the
  /// file's.  Decides when a group is complete ([IncrementalGrouper.settle]).
  final Int64List order;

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
/// Candidate pairs:
///  1. photos taken within [GroupingParams.burstWindow] of each other (and not
///     far apart by GPS) that look at least weakly alike;
///  2. any two photos that look strongly alike, or whose dHash says one is a
///     copy of the other, regardless of metadata (for backups with lost dates).
/// Pairs are then merged strongest-first, and two clusters only merge when
/// their centroids are still similar, which stops long chains of slowly
/// changing photos from collapsing into one group.
List<GroupResult> groupPhotos(GroupingInput input, GroupingParams p) {
  final g = IncrementalGrouper(input.dim, p, exhaustive: input.length <= IncrementalGrouper.exhaustiveLimit);
  g.add(input);
  return g.finish();
}

/// Runs [groupPhotos] on another isolate.  Top level so the closure captures
/// only its arguments, never a caller's state or UI callbacks.
Future<List<GroupResult>> groupPhotosInBackground(GroupingInput input, GroupingParams params) =>
    Isolate.run(() => groupPhotos(input, params));

/// Groups photos as they arrive, so a scan can hand out groups long before it
/// ends.  Photos are added newest first; once the scan has moved further
/// back in time than a burst could reach, a group is [settle]d: handed out
/// and frozen.  Its photos then leave the grouping, so later ones never
/// change a group someone may already be reviewing.
///
/// Only pairs with a new photo are compared on [add]: the whole scan costs
/// what grouping everything at the end would.  Index i is the i-th photo
/// added, across all calls.
class IncrementalGrouper {
  IncrementalGrouper(this.dim, this.params, {this.exhaustive = true});

  /// Past this many photos, only likely neighbours are compared (LSH).
  static const exhaustiveLimit = 6000;

  final int dim;
  final GroupingParams params;

  /// Compare every pair, rather than likely neighbours only.
  final bool exhaustive;

  final _rows = <Float32x4List>[];
  final _dhash = <int>[], _time = <int>[], _order = <int>[];
  final _lat = <double>[], _lon = <double>[];

  /// Photos handed out in a group: no longer compared or grouped.
  final _released = <bool>[];
  var _edges = <_Edge>[];

  // Neighbours by time (indices sorted by time) and LSH tables, for large sets.
  final _byTime = <int>[];
  final _tables = <Map<int, List<int>>>[];
  Float32List? _planes;
  static const _bands = 12, _bits = 10, _maxBucket = 2000;

  int get length => _rows.length;

  /// Adds photos.  [GroupingInput.order] must not increase from one photo
  /// to the next, across calls, for [settle] to be right.
  void add(GroupingInput input) {
    assert(input.dim == dim);
    final d4 = dim ~/ 4;
    for (var k = 0; k < input.length; k++) {
      final i = _rows.length;
      final off = input.embeddings.offsetInBytes + k * dim * 4;
      _rows.add(
        off % 16 == 0 && dim % 4 == 0
            ? Float32x4List.view(input.embeddings.buffer, off, d4)
            : Float32x4List.view(
                Float32List.fromList(Float32List.sublistView(input.embeddings, k * dim, k * dim + dim)).buffer,
              ),
      );
      _dhash.add(input.dhash[k]);
      _time.add(input.timeMs[k]);
      _order.add(input.order[k]);
      _lat.add(input.lat[k]);
      _lon.add(input.lon[k]);
      _released.add(false);

      if (exhaustive) {
        for (var j = 0; j < i; j++) {
          if (!_released[j]) _consider(j, i);
        }
      } else {
        for (final j in _neighbours(i)) {
          if (!_released[j]) _consider(j, i);
        }
      }
    }
  }

  /// Groups of the photos not yet handed out, as they stand now.
  List<GroupResult> current() => _cluster();

  /// Hands out the groups no photo still to come can join: their oldest
  /// photo is more than a burst window newer than [frontierMs], the order
  /// time of the oldest photo added so far.  Copies and look-alikes found
  /// later start groups of their own.
  List<GroupResult> settle(int frontierMs) {
    final window = params.burstWindow.inMilliseconds;
    return _release(_cluster().where((g) => g.members.map((i) => _order[i]).reduce(math.min) - window > frontierMs));
  }

  /// Hands out every group left: no more photos are coming.
  List<GroupResult> finish() => _release(_cluster());

  List<GroupResult> _release(Iterable<GroupResult> groups) {
    final out = groups.toList();
    if (out.isEmpty) return out;
    for (final g in out) {
      for (final i in g.members) {
        _released[i] = true;
      }
    }
    _edges = [
      for (final e in _edges)
        if (!_released[e.i] && !_released[e.j]) e,
    ];
    return out;
  }

  double _dot(int i, int j) {
    final a = _rows[i], b = _rows[j];
    var acc = Float32x4.zero();
    for (var k = 0; k < a.length; k++) {
      acc += a[k] * b[k];
    }
    return acc.x + acc.y + acc.z + acc.w;
  }

  void _consider(int i, int j) {
    final p = params;
    final inBurstWindow =
        _time[i] >= 0 &&
        _time[j] >= 0 &&
        (_time[i] - _time[j]).abs() <= p.burstWindow.inMilliseconds &&
        _metersApart(_lat[i], _lon[i], _lat[j], _lon[j]) <= p.maxGpsMeters;
    final s = _dot(i, j);
    if (s >= p.strongSim) {
      _edges.add(_Edge(i, j, s, inBurstWindow ? EdgeKind.burst : EdgeKind.lookalike));
    } else if (s >= p.weakSim && _hamming(_dhash[i], _dhash[j]) <= p.copyHashBits) {
      _edges.add(_Edge(i, j, s, EdgeKind.copy));
    } else if (s >= p.weakSim && inBurstWindow) {
      _edges.add(_Edge(i, j, s, EdgeKind.burst));
    }
  }

  /// Earlier photos likely to pair with photo [i]: those close in time, and
  /// those sharing an LSH bucket of random-hyperplane signatures.  Adds [i]
  /// to both indexes.
  Set<int> _neighbours(int i) {
    final out = <int>{};
    final t = _time[i];
    if (t >= 0) {
      final w = params.burstWindow.inMilliseconds;
      for (var k = _lowerBound(t - w); k < _byTime.length && _time[_byTime[k]] <= t + w; k++) {
        out.add(_byTime[k]);
      }
      _byTime.insert(_lowerBound(t), i);
    }

    final planes = _planes ??= () {
      final rnd = math.Random(42);
      double gauss() => math.sqrt(-2 * math.log(1 - rnd.nextDouble())) * math.cos(2 * math.pi * rnd.nextDouble());
      for (var b = 0; b < _bands; b++) {
        _tables.add({});
      }
      return Float32List.fromList([for (var k = 0; k < _bands * _bits * dim; k++) gauss()]);
    }();
    final row = Float32List.view(_rows[i].buffer, _rows[i].offsetInBytes, dim);
    for (var b = 0; b < _bands; b++) {
      var key = 0;
      for (var k = 0; k < _bits; k++) {
        final pl = (b * _bits + k) * dim;
        var s = 0.0;
        for (var x = 0; x < dim; x++) {
          s += planes[pl + x] * row[x];
        }
        if (s > 0) key |= 1 << k;
      }
      final bucket = _tables[b][key] ??= [];
      // A huge bucket says little about likeness, and costs the most.
      if (bucket.length < _maxBucket) out.addAll(bucket);
      bucket.add(i);
    }
    return out;
  }

  int _lowerBound(int t) {
    var lo = 0, hi = _byTime.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_time[_byTime[mid]] < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  List<GroupResult> _cluster() {
    final n = _rows.length, d = dim;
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

    Float32List sumOf(int root) => centroid[root] ?? Float32List.view(_rows[root].buffer, _rows[root].offsetInBytes, d);

    double cosine(Float32List a, Float32List b) {
      var ab = 0.0, aa = 0.0, bb = 0.0;
      for (var k = 0; k < d; k++) {
        ab += a[k] * b[k];
        aa += a[k] * a[k];
        bb += b[k] * b[k];
      }
      return ab / math.sqrt(aa * bb + 1e-12);
    }

    final edges = [..._edges]..sort((a, b) => b.sim.compareTo(a.sim));
    for (final e in edges) {
      final ra = find(e.i), rb = find(e.j);
      if (ra == rb) continue;
      final ca = sumOf(ra), cb = sumOf(rb);
      // Copies are merged unconditionally; otherwise the merged group must stay coherent.
      if (e.kind != EdgeKind.copy && (size[ra] > 1 || size[rb] > 1) && cosine(ca, cb) < params.weakSim) continue;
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
      if (_released[i]) continue;
      final r = find(i);
      if (size[r] > 1) (groups[r] ??= []).add(i);
    }
    return [
      for (final MapEntry(key: root, value: members) in groups.entries)
        GroupResult(members, _summarise(kinds[root] ?? const {})),
    ];
  }
}

/// An [IncrementalGrouper] on its own isolate, so comparing photos never
/// stalls the UI.  Calls are answered in order.
class GroupingWorker {
  GroupingWorker._(this._isolate, this._send, this._replies, this._waiting);

  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _replies;
  final List<Completer<Object?>> _waiting;

  static Future<GroupingWorker> spawn(int dim, GroupingParams params, {required bool exhaustive}) async {
    final replies = ReceivePort();
    final first = Completer<SendPort>();
    final waiting = <Completer<Object?>>[];
    replies.listen((m) {
      if (!first.isCompleted) return first.complete(m as SendPort);
      final (ok, value) = m as (bool, Object?);
      final c = waiting.removeAt(0);
      ok ? c.complete(value) : c.completeError(StateError('Grouping failed: $value'));
    });
    final isolate = await Isolate.spawn(_workerMain, (replies.sendPort, dim, params, exhaustive));
    return GroupingWorker._(isolate, await first.future, replies, waiting);
  }

  Future<Object?> _ask(Object message) {
    final c = Completer<Object?>();
    _waiting.add(c);
    _send.send(message);
    return c.future;
  }

  /// Adds [chunk] and returns the groups that settled ([IncrementalGrouper.settle]).
  Future<List<GroupResult>> step(GroupingInput chunk, int frontierMs) async =>
      (await _ask(('step', chunk, frontierMs)) as List).cast<GroupResult>();

  /// Returns every group left ([IncrementalGrouper.finish]).
  Future<List<GroupResult>> finish() async => (await _ask(('finish', null, 0)) as List).cast<GroupResult>();

  void close() {
    _replies.close();
    _isolate.kill(priority: Isolate.immediate);
    for (final c in _waiting) {
      c.completeError(StateError('Grouping stopped'));
    }
    _waiting.clear();
  }
}

void _workerMain((SendPort, int, GroupingParams, bool) args) {
  final (out, dim, params, exhaustive) = args;
  final grouper = IncrementalGrouper(dim, params, exhaustive: exhaustive);
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  inbox.listen((m) {
    final (op, chunk, frontier) = m as (String, GroupingInput?, int);
    try {
      if (op == 'step') {
        grouper.add(chunk!);
        out.send((true, grouper.settle(frontier)));
      } else {
        out.send((true, grouper.finish()));
      }
    } catch (e) {
      out.send((false, '$e'));
    }
  });
}

class _Edge {
  _Edge(this.i, this.j, this.sim, this.kind);
  final int i, j;
  final double sim;
  final EdgeKind kind;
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

double _metersApart(double la1, double lo1, double la2, double lo2) {
  if (la1.isNaN || la2.isNaN || lo1.isNaN || lo2.isNaN) return 0; // unknown: don't veto
  const r = 6371000.0, rad = math.pi / 180;
  final dLat = (la2 - la1) * rad, dLon = (lo2 - lo1) * rad;
  final h =
      math.pow(math.sin(dLat / 2), 2) + math.cos(la1 * rad) * math.cos(la2 * rad) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}
