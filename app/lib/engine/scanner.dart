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
  ScanResult(this.groups, this.scanned, this.unreadable);
  final List<PhotoGroup> groups;
  final int scanned, unreadable;
}

class ScanCancelled implements Exception {}

/// Runs the whole pipeline: list -> metadata -> features -> groups.
class Scanner {
  Scanner(this.source, this.spec, {this.strictness = 0});

  final PhotoSource source;
  final ModelSpec spec;

  /// -1 (group eagerly) .. 1 (only near-identical).
  final double strictness;
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  void _check() {
    if (_cancelled) throw ScanCancelled();
  }

  Future<ScanResult> run(void Function(ScanProgress) onProgress) async {
    onProgress(const ScanProgress('Finding photos'));
    final photos = await source.list(onProgress: (n) => onProgress(ScanProgress('Finding photos', n)));
    _check();

    final cache = await FeatureCache.open(spec.file.replaceAll('.onnx', ''), spec.dim);
    Embedder? embedder;
    final features = <Photo, Features>{};
    var unreadable = 0;
    try {
      final pending = <Photo>[];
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
        } else {
          pending.add(ph);
        }
        if (i % 50 == 0) onProgress(ScanProgress('Reading photos', i, photos.length));
        _check();
      }

      if (pending.isNotEmpty) embedder = await Embedder.load(spec);
      final batchSize = embedder?.batchSize ?? 1;
      var done = 0;
      for (var start = 0; start < pending.length; start += batchSize) {
        final batch = pending.sublist(start, math.min(start + batchSize, pending.length));
        final prepared = await Future.wait(batch.map((ph) async {
          final bytes = await source.analysisBytes(ph);
          return bytes == null ? null : prepareImage(bytes, size: spec.size, mean: spec.mean, std: spec.std);
        }));
        final ok = [for (var k = 0; k < batch.length; k++) if (prepared[k] != null) k];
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
          }
        }
        done += batch.length;
        onProgress(ScanProgress('Analysing photos', done, pending.length));
        if (done % 400 < batchSize) await cache.save();
        _check();
      }
      await cache.save(keep: photos.map((p) => p.cacheKey));
    } finally {
      await embedder?.close();
    }

    final analysed = [for (final p in photos) if (features.containsKey(p)) p];
    await _loadLocationsNearInTime(analysed);
    _check();

    onProgress(const ScanProgress('Grouping similar photos'));
    final input = _input(analysed, features);
    final params = spec.params.adjusted(strictness);
    final raw = await groupPhotosInBackground(input, params);
    _check();

    final groups = [
      for (final g in raw)
        PhotoGroup(
          ([for (final i in g.members) analysed[i]]..sort(_byTime)),
          switch (g.kind) {
            EdgeKind.burst => GroupReason.burst,
            EdgeKind.copy => GroupReason.copy,
            EdgeKind.lookalike => GroupReason.lookalike,
          },
        ),
    ]..sort((a, b) => _byTime(b.photos.first, a.photos.first)); // newest first
    onProgress(const ScanProgress('Measuring sizes'));
    for (final g in groups) {
      for (final ph in g.photos) {
        await source.loadSize(ph);
      }
    }
    return ScanResult(groups, analysed.length, unreadable);
  }

  /// GPS only matters for photos that are close in time; read it just for those.
  Future<void> _loadLocationsNearInTime(List<Photo> photos) async {
    final timed = photos.where((p) => p.timeReliable && p.takenAt != null).toList()..sort(_byTime);
    final window = spec.params.burstWindow;
    for (var i = 0; i < timed.length; i++) {
      final near = (i > 0 && timed[i].takenAt!.difference(timed[i - 1].takenAt!) <= window) ||
          (i + 1 < timed.length && timed[i + 1].takenAt!.difference(timed[i].takenAt!) <= window);
      if (near) await source.loadLocation(timed[i]);
    }
  }

  GroupingInput _input(List<Photo> photos, Map<Photo, Features> f) {
    final n = photos.length, d = spec.dim;
    final emb = Float32List(n * d);
    final dhash = Int64List(n), time = Int64List(n);
    final lat = Float64List(n), lon = Float64List(n);
    for (var i = 0; i < n; i++) {
      final p = photos[i];
      emb.setAll(i * d, f[p]!.embedding);
      dhash[i] = f[p]!.dhash;
      time[i] = p.timeReliable && p.takenAt != null ? p.takenAt!.millisecondsSinceEpoch : -1;
      lat[i] = p.hasGps ? p.lat! : double.nan;
      lon[i] = p.hasGps ? p.lon! : double.nan;
    }
    return GroupingInput(dim: d, embeddings: emb, dhash: dhash, timeMs: time, lat: lat, lon: lon);
  }
}

int _byTime(Photo a, Photo b) => (a.takenAt ?? a.modified).compareTo(b.takenAt ?? b.modified);
