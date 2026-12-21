import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Small copies of the photos the latest decisions sent to the trash, so the
/// home screen can still show them once the files are gone.  One folder per
/// group; only the groups of the last few decisions are kept.
class TrashedThumbs {
  TrashedThumbs(this.dir);

  final Directory dir;

  /// Longest side of a stored thumbnail, in pixels.
  static const size = 480;

  File fileFor(int group, String photoId) =>
      File(p.join(dir.path, '$group', '${sha1.convert(utf8.encode(photoId)).toString().substring(0, 16)}.png'));

  /// Adds thumbnails of group [group]'s trashed photos from their encoded
  /// bytes, then drops the folders of groups not in [keepGroups].
  Future<void> store(int group, Map<String, Uint8List> encoded, Set<int> keepGroups) async {
    final folder = Directory(p.join(dir.path, '$group'));
    if (encoded.isNotEmpty) await folder.create(recursive: true);
    for (final MapEntry(key: id, value: bytes) in encoded.entries) {
      try {
        final png = await _shrink(bytes);
        if (png != null) await fileFor(group, id).writeAsBytes(png, flush: true);
      } catch (_) {
        // An undecodable photo (HEIC on desktop) just has no thumbnail.
      }
    }
    await _prune(keepGroups);
  }

  Future<void> clear() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> _prune(Set<int> keepGroups) async {
    if (!await dir.exists()) return;
    await for (final e in dir.list()) {
      final g = int.tryParse(p.basename(e.path));
      if (e is Directory && (g == null || !keepGroups.contains(g))) await e.delete(recursive: true);
    }
  }

  static Future<Uint8List?> _shrink(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        if (w <= size && h <= size) return ui.TargetImageSize(width: w, height: h);
        return w >= h ? ui.TargetImageSize(width: size) : ui.TargetImageSize(height: size);
      },
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  }
}
