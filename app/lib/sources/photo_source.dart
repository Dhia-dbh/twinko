import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';

/// A part of a library scanned on its own: an album on phones (Camera,
/// Screenshots, ...), a subfolder on desktop.  [id] is the album id or the
/// folder's path.
typedef Album = ({String id, String name, int count});

/// A friendly name for the folder at [path] ("DCIM/Camera/",
/// "Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images/"): the app
/// that saved it when the path names one, else its last folder.
String? folderLabel(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty && s != '.').toList();
  if (parts.isEmpty) return null;
  final lower = path.toLowerCase();
  const apps = {
    'whatsapp': 'WhatsApp',
    'telegram': 'Telegram',
    'instagram': 'Instagram',
    'messenger': 'Messenger',
    'snapchat': 'Snapchat',
    'viber': 'Viber',
  };
  for (final e in apps.entries) {
    if (lower.contains(e.key)) return e.value;
  }
  if (lower.contains('screenshot')) return 'Screenshots';
  final last = parts.last;
  if (last.toLowerCase() == 'camera' || (parts.length == 1 && last.toUpperCase() == 'DCIM')) return 'Camera';
  return last;
}

final _jpeg = RegExp(r'\.jpe?g$', caseSensitive: false);

/// Whether [name] is a JPEG's.
bool isJpeg(String name) => _jpeg.hasMatch(name);

/// Where photos come from and how they are removed.
abstract class PhotoSource {
  /// Short label for the home screen ("Phone gallery", a folder name, ...).
  String get title;

  /// Stable identity, used to save review progress per source.
  String get key;

  /// Where deleted photos go ("trash", "Recycle Bin").
  String get trashName;

  /// Lists all photos.  [onProgress] receives the number found so far.
  Future<List<Photo>> list({void Function(int found)? onProgress});

  /// Fills in metadata missing from the listing (EXIF time and GPS on
  /// desktop).  Called once per photo during the scan.
  Future<void> loadDetails(Photo photo) async {}

  /// Fills in GPS when it is expensive to read.  Only called for photos taken
  /// close in time to another one, where location decides if it is a burst.
  Future<void> loadLocation(Photo photo) async {}

  /// Fills in [Photo.bytes] when the listing could not.
  Future<void> loadSize(Photo photo) async {}

  /// An encoded image (any format the platform decodes) for analysis; a
  /// thumbnail is enough.  Null if the photo can't be read.
  Future<Uint8List?> analysisBytes(Photo photo);

  /// The folder [photo] lives in, named as people know it ("Camera",
  /// "WhatsApp", "Screenshots"); null when the platform does not say.
  Future<String?> folder(Photo photo) async => null;

  /// For display, decoded at roughly [size] px on the long edge.
  ImageProvider image(Photo photo, {required int size});

  /// Whether this source can change photos at all, so edit buttons show.
  bool get canEdit => false;

  /// Whether [photo] can be turned and saved: JPEGs, where the platform lets
  /// us write.
  bool canRotate(Photo photo) => false;

  /// Turns each photo by its number of quarter turns to the left and saves
  /// it, without recompressing.  Returns the ids saved.
  Future<Set<String>> rotate(Map<Photo, int> turns) async => {};

  /// Removes [photos] (to the system trash where one exists).  Returns the ids
  /// that are actually gone.
  Future<Set<String>> delete(List<Photo> photos);

  /// Brings [photos] back from the trash.  Returns the ids restored.
  Future<Set<String>> restore(List<Photo> photos);

  /// The subset of [photos] that still exists, ready for [image].  Used when
  /// a saved review is reopened, since photos may have changed meanwhile.
  Future<List<Photo>> present(List<Photo> photos);
}
