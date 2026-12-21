import 'dart:math' as math;
import 'dart:typed_data';

import '../core/grouper.dart';
import '../core/photo.dart';
import '../sources/photo_source.dart';
import 'embedder.dart';
import 'feature_cache.dart';
import 'image_prep.dart';

class ScanProgress {
  const ScanProgress(this.stage, [this.done = 0, this.total = 0]);
  final String stage;
  final int done, total;
  double? get fraction => total > 0 ? done / total : null;
}

class ScanResult {
  ScanResult(this.scanned, this.unreadable);
  final int scanned, unreadable;
}

class ScanCancelled implements Exception {}

/// Runs the whole pipeline: list -> metadata -> features -> groups.
///
/// Photos are analysed newest first, a chunk at a time, and grouped as they
/// come: each group is handed to `onGroups` once no photo still to come can
/// join it, so review can start long before the scan ends.  Photos in [skip]
/// (already grouped by an earlier, interrupted run) are left out.
class Scanner {
  Scanner(this.source, this.spec, {this.strictness = 0, this.skip = const {}});

  final PhotoSource source;
  final ModelSpec spec;

  /// -1 (group eagerly) .. 1 (only near-identical).
  final double strictness;

  /// Ids of photos already in a group.
  final Set<String> skip;
  bool _cancelled = false;

  /// Photos analysed per grouping step.
  static const chunk = 48;

  /// The stage whose progress counts photos grouped.
  static const grouping = 'Finding look-alikes';

  void cancel() => _cancelled = true;

  void _check() {
    if (_cancelled) throw ScanCancelled();
  }

  Future<ScanResult> run(
    void Function(ScanProgress) onProgress, {
    required Future<void> Function(List<PhotoGroup>) onGroups,
  }) async {
    onProgress(const ScanProgress('Finding photos'));
    final listed = await source.list(onProgress: (n) => onProgress(ScanProgress('Finding photos', n)));
    _check();
    final photos = [
      for (final p in listed)
        if (!skip.contains(p.id)) p,
    ];

    final cache = await FeatureCache.open(spec.file.replaceAll('.onnx', ''), spec.dim);
    Embedder? embedder;
    GroupingWorker? worker;
    final features = <Photo, Features>{};
    var unreadable = 0, scanned = 0;
    try {
      for (var i = 0; i < photos.length; i++) {
        final ph = photos[i];
        await source.loadDetails(ph);
        final hit = cache[ph.cacheKey];
        if (hit != null) {
          features[ph] = hit.features;
          if (ph.width == 0) {
            ph.width = hit.width;
            ph.height = hit.height;
          }
        }
        if (i % 50 == 0) onProgress(ScanProgress('Reading photos', i, photos.length));
        _check();
      }
      // Newest first: what the review shows first is found first.
      photos.sort((a, b) => _byTime(b, a));
      final nearInTime = _nearInTime(photos);

      final params = spec.params.adjusted(strictness);
      worker = await GroupingWorker.spawn(
        spec.dim,
        params,
        exhaustive: photos.length <= IncrementalGrouper.exhaustiveLimit,
      );
      final grouped = <Photo>[]; // the worker's photo i is grouped[i]
      var sinceSave = 0;
      onProgress(ScanProgress(grouping, 0, photos.length));
      for (var start = 0; start < photos.length; start += chunk) {
        final part = photos.sublist(start, math.min(start + chunk, photos.length));
        final missing = [
          for (final p in part)
            if (!features.containsKey(p)) p,
        ];
        if (missing.isNotEmpty) embedder ??= await Embedder.load(spec);
        final batchSize = embedder?.batchSize ?? 1;
        for (var b = 0; b < missing.length; b += batchSize) {
          final batch = missing.sublist(b, math.min(b + batchSize, missing.length));
          final prepared = await Future.wait(
            batch.map((ph) async {
              final bytes = await source.analysisBytes(ph);
              return bytes == null ? null : prepareImage(bytes, size: spec.size, mean: spec.mean, std: spec.std);
            }),
          );
          final ok = [
            for (var k = 0; k < batch.length; k++)
              if (prepared[k] != null) k,
          ];
          unreadable += batch.length - ok.length;
          if (ok.isNotEmpty) {
            final embs = await embedder!.embed([for (final k in ok) prepared[k]!.chw]);
            for (var m = 0; m < ok.length; m++) {
              final ph = batch[ok[m]], pi = prepared[ok[m]]!;
              if (ph.width == 0) {
                ph.width = pi.width;
                ph.height = pi.height;
              }
              final f = Features(pi.dhash, embs[m]);
              features[ph] = f;
              cache.put(ph.cacheKey, CachedFeature(f, ph.width, ph.height));
              sinceSave++;
            }
          }
          _check();
        }
        // Saved often enough that an interrupted scan redoes little.
        if (sinceSave >= 200) {
          await cache.save();
          sinceSave = 0;
        }

        final analysed = [
          for (final p in part)
            if (features.containsKey(p)) p,
        ];
        for (final p in analysed) {
          if (nearInTime.contains(p)) await source.loadLocation(p);
        }
        _check();
        grouped.addAll(analysed);
        scanned += analysed.length;
        final settled = await worker.step(_input(analysed, features), _orderMs(part.last));
        if (settled.isNotEmpty) await onGroups(await _groups(settled, grouped));
        onProgress(ScanProgress(grouping, start + part.length, photos.length));
        _check();
      }
      final rest = await worker.finish();
      if (rest.isNotEmpty) await onGroups(await _groups(rest, grouped));
      await cache.save(keep: listed.map((p) => p.cacheKey));
    } finally {
      worker?.close();
      await embedder?.close();
      // Keep what was analysed, even when stopped part way.
      await cache.save().catchError((_) {});
    }
    return ScanResult(scanned, unreadable);
  }

  /// Photo groups from the worker's, each in shooting order, newest first.
  Future<List<PhotoGroup>> _groups(List<GroupResult> raw, List<Photo> grouped) async {
    final groups = [
      for (final g in raw)
        PhotoGroup(([for (final i in g.members) grouped[i]]..sort(_byTime)), switch (g.kind) {
          EdgeKind.burst => GroupReason.burst,
          EdgeKind.copy => GroupReason.copy,
          EdgeKind.lookalike => GroupReason.lookalike,
        }),
    ]..sort((a, b) => _byTime(b.photos.first, a.photos.first));
    for (final g in groups) {
      for (final ph in g.photos) {
        await source.loadSize(ph);
      }
    }
    return groups;
  }

  /// GPS only matters for photos that are close in time; read it just for those.
  Set<Photo> _nearInTime(List<Photo> photos) {
    final timed = photos.where((p) => p.timeReliable && p.takenAt != null).toList()..sort(_byTime);
    final window = spec.params.burstWindow;
    return {
      for (var i = 0; i < timed.length; i++)
        if ((i > 0 && timed[i].takenAt!.difference(timed[i - 1].takenAt!) <= window) ||
            (i + 1 < timed.length && timed[i + 1].takenAt!.difference(timed[i].takenAt!) <= window))
          timed[i],
    };
  }

  GroupingInput _input(List<Photo> photos, Map<Photo, Features> f) {
    final n = photos.length, d = spec.dim;
    final emb = Float32List(n * d);
    final dhash = Int64List(n), time = Int64List(n), order = Int64List(n);
    final lat = Float64List(n), lon = Float64List(n);
    for (var i = 0; i < n; i++) {
      final p = photos[i];
      emb.setAll(i * d, f[p]!.embedding);
      dhash[i] = f[p]!.dhash;
      time[i] = p.timeReliable && p.takenAt != null ? p.takenAt!.millisecondsSinceEpoch : -1;
      order[i] = _orderMs(p);
      lat[i] = p.hasGps ? p.lat! : double.nan;
      lon[i] = p.hasGps ? p.lon! : double.nan;
    }
    return GroupingInput(dim: d, embeddings: emb, dhash: dhash, timeMs: time, lat: lat, lon: lon, order: order);
  }
}

int _orderMs(Photo p) => (p.takenAt ?? p.modified).millisecondsSinceEpoch;

int _byTime(Photo a, Photo b) => (a.takenAt ?? a.modified).compareTo(b.takenAt ?? b.modified);
