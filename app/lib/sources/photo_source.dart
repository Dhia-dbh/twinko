import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';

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

  /// For display, decoded at roughly [size] px on the long edge.
  ImageProvider image(Photo photo, {required int size});

  /// Removes [photos] (to the system trash where one exists).  Returns the ids
  /// that are actually gone.
  Future<Set<String>> delete(List<Photo> photos);

  /// Brings [photos] back from the trash.  Returns the ids restored.
  Future<Set<String>> restore(List<Photo> photos);

  /// The subset of [photos] that still exists, ready for [image].  Used when
  /// a saved review is reopened, since photos may have changed meanwhile.
  Future<List<Photo>> present(List<Photo> photos);
}
