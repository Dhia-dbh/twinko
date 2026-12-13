import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/photo.dart';

/// Persists features per model so re-scans only process new or changed photos.
///
/// File layout (little-endian): magic, dim, count, then per entry
/// [keyLen u32][key utf8][dhash i64][width u32][height u32][dim x f32].
class FeatureCache {
  FeatureCache._(this._file, this.dim, this._entries);

  static const _magic = 0x53494D31; // "SIM1"

  final File _file;
  final int dim;
  final Map<String, CachedFeature> _entries;
  bool _dirty = false;

  static Future<FeatureCache> open(String modelName, int dim) async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'cache'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, '$modelName.bin'));
    final entries = <String, CachedFeature>{};
    if (await file.exists()) {
      try {
        _read(await file.readAsBytes(), dim, entries);
      } catch (_) {
        entries.clear(); // corrupt or old format: rebuild
      }
    }
    return FeatureCache._(file, dim, entries);
  }

  CachedFeature? operator [](String key) => _entries[key];

  void put(String key, CachedFeature f) {
    _entries[key] = f;
    _dirty = true;
  }

  /// Drops entries for photos that no longer exist, then writes to disk.
  Future<void> save({Iterable<String>? keep}) async {
    if (keep != null) {
      final live = keep.toSet();
      final before = _entries.length;
      _entries.removeWhere((k, _) => !live.contains(k));
      _dirty |= _entries.length != before;
    }
    if (!_dirty) return;
    final b = BytesBuilder(copy: false);
    final head = ByteData(12)
      ..setUint32(0, _magic, Endian.little)
      ..setUint32(4, dim, Endian.little)
      ..setUint32(8, _entries.length, Endian.little);
    b.add(head.buffer.asUint8List());
    for (final MapEntry(:key, :value) in _entries.entries) {
      final k = utf8.encode(key);
      final meta = ByteData(4 + k.length + 16);
      meta.setUint32(0, k.length, Endian.little);
      meta.buffer.asUint8List().setAll(4, k);
      meta
        ..setInt64(4 + k.length, value.features.dhash, Endian.little)
        ..setUint32(12 + k.length, value.width, Endian.little)
        ..setUint32(16 + k.length, value.height, Endian.little);
      b.add(meta.buffer.asUint8List());
      b.add(value.features.embedding.buffer.asUint8List(value.features.embedding.offsetInBytes, dim * 4));
    }
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsBytes(b.takeBytes(), flush: true);
    await tmp.rename(_file.path);
    _dirty = false;
  }

  static void _read(Uint8List bytes, int dim, Map<String, CachedFeature> out) {
    final bd = ByteData.sublistView(bytes);
    if (bd.getUint32(0, Endian.little) != _magic || bd.getUint32(4, Endian.little) != dim) return;
    final count = bd.getUint32(8, Endian.little);
    var o = 12;
    for (var i = 0; i < count; i++) {
      final kl = bd.getUint32(o, Endian.little);
      final key = utf8.decode(bytes.sublist(o + 4, o + 4 + kl));
      o += 4 + kl;
      final dhash = bd.getInt64(o, Endian.little);
      final w = bd.getUint32(o + 8, Endian.little), h = bd.getUint32(o + 12, Endian.little);
      o += 16;
      // Copy: the source buffer may not be 4-byte aligned at this offset.
      final emb = Float32List(dim);
      emb.buffer.asUint8List().setAll(0, bytes.sublist(o, o + dim * 4));
      o += dim * 4;
      out[key] = CachedFeature(Features(dhash, emb), w, h);
    }
  }
}

class CachedFeature {
  CachedFeature(this.features, this.width, this.height);
  final Features features;
  final int width, height;
}
