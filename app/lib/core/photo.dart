import 'dart:typed_data';

/// One photo, wherever it lives (phone gallery or a folder on disk).
class Photo {
  Photo({
    required this.id,
    required this.name,
    required this.bytes,
    required this.modified,
    this.path,
    this.takenAt,
    this.timeReliable = false,
    this.lat,
    this.lon,
    this.width = 0,
    this.height = 0,
  });

  /// Gallery asset id on mobile, absolute path on desktop.
  final String id;
  final String name;
  final String? path;
  int bytes;
  final DateTime modified;

  /// Capture time. [timeReliable] is false when it only comes from the file's
  /// modification time, which backups and copies routinely rewrite.
  DateTime? takenAt;
  bool timeReliable;
  double? lat;
  double? lon;
  int width;
  int height;

  bool get hasGps => lat != null && lon != null && !(lat == 0 && lon == 0);
  int get pixels => width * height;

  /// Changes whenever the file changes, so cached features stay valid.
  String get cacheKey => '$id|$bytes|${modified.millisecondsSinceEpoch}';
}

/// What the models extract from a photo.
class Features {
  Features(this.dhash, this.embedding);

  /// 64-bit difference hash of the whole frame (cheap, layout-sensitive).
  final int dhash;

  /// L2-normalised image embedding.
  final Float32List embedding;
}

enum GroupReason { burst, lookalike, copy }

class PhotoGroup {
  PhotoGroup(this.photos, this.reason);

  final List<Photo> photos;
  final GroupReason reason;

  /// Index of the photo we suggest keeping: most pixels, then largest file.
  int get suggested {
    var best = 0;
    for (var i = 1; i < photos.length; i++) {
      final a = photos[i], b = photos[best];
      if (a.pixels > b.pixels || (a.pixels == b.pixels && a.bytes > b.bytes)) best = i;
    }
    return best;
  }

  int bytesFreedKeeping(Set<String> keepIds) =>
      photos.where((p) => !keepIds.contains(p.id)).fold(0, (s, p) => s + p.bytes);
}
