import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';

import '../core/photo.dart';
import 'photo_source.dart';

/// The phone's photo library (Android MediaStore / iOS Photos).
class GallerySource extends PhotoSource {
  final _assets = <String, AssetEntity>{};

  @override
  String get title => 'Phone gallery';

  @override
  String get key => 'gallery';

  @override
  String get trashName => 'trash';

  /// Android 12+ can skip the system prompt shown for every trashed group,
  /// once the user allows "media management" for the app in Settings.
  static Future<bool> canSkipPrompts() async => Platform.isAndroid && await PhotoManager.canManageMedia();

  /// Opens that Settings page; false where the platform has no such setting.
  static Future<bool> askToSkipPrompts() async => Platform.isAndroid && await PhotoManager.requestManageMedia();

  /// Asks for photo access; true when at least some photos are readable.
  static Future<bool> requestAccess() async {
    final state = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: true),
      ),
    );
    return state.hasAccess;
  }

  /// Every image in the library, 500 at a time.
  Stream<List<AssetEntity>> _pages() async* {
    final paths = await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true);
    if (paths.isEmpty) return;
    final all = paths.first;
    final total = await all.assetCountAsync;
    const page = 500;
    for (var start = 0; start < total; start += page) {
      yield await all.getAssetListRange(start: start, end: start + page);
    }
  }

  @override
  Future<List<Photo>> list({void Function(int found)? onProgress}) async {
    final photos = <Photo>[];
    await for (final assets in _pages()) {
      for (final a in assets) {
        _assets[a.id] = a;
        final created = a.createDateSecond ?? 0;
        photos.add(Photo(
          id: a.id,
          name: a.title ?? a.id,
          bytes: 0,
          modified: a.modifiedDateTime,
          takenAt: created > 0 ? a.createDateTime : null,
          timeReliable: created > 0,
          lat: a.latLng?.latitude,
          lon: a.latLng?.longitude,
          width: a.width,
          height: a.height,
        ));
      }
      onProgress?.call(photos.length);
    }
    return photos;
  }

  @override
  Future<void> loadLocation(Photo photo) async {
    if (photo.hasGps) return;
    final ll = await _assets[photo.id]?.latlngAsync();
    if (ll != null) {
      photo.lat = ll.latitude;
      photo.lon = ll.longitude;
    }
  }

  @override
  Future<void> loadSize(Photo photo) async {
    if (photo.bytes > 0) return;
    try {
      photo.bytes = await _assets[photo.id]!.fileSize;
    } catch (_) {
      photo.bytes = (await (await _assets[photo.id]?.file)?.length()) ?? 0;
    }
  }

  @override
  Future<Uint8List?> analysisBytes(Photo photo) =>
      _assets[photo.id]!.thumbnailDataWithSize(const ThumbnailSize(320, 320), quality: 90);

  @override
  ImageProvider image(Photo photo, {required int size}) => AssetEntityImageProvider(
        _assets[photo.id]!,
        isOriginal: false,
        thumbnailSize: ThumbnailSize.square(size),
      );

  @override
  Future<Set<String>> delete(List<Photo> photos) async {
    final entities = [for (final p in photos) _assets[p.id]!];
    List<String>? gone;
    if (Platform.isAndroid) {
      try {
        // Android 11+: system trash, restorable for 30 days.  One system dialog.
        gone = await PhotoManager.editor.android.moveToTrash(entities);
      } catch (_) {
        // Android 10 and older have no trash.
      }
    }
    // iOS moves deleted photos to "Recently Deleted" by itself.
    gone ??= await PhotoManager.editor.deleteWithIds([for (final p in photos) p.id]);
    return gone.toSet();
  }

  @override
  Future<Set<String>> restore(List<Photo> photos) async {
    if (!Platform.isAndroid) return {}; // iOS: only from "Recently Deleted"
    // Trashed items are hidden from queries, so rebuild the entities by id.
    final entities = [
      for (final p in photos) _assets[p.id] ?? AssetEntity(id: p.id, typeInt: 1, width: p.width, height: p.height),
    ];
    try {
      return (await PhotoManager.editor.android.restoreFromTrash(entities)).toSet();
    } catch (_) {
      return {}; // Android 10 and older: deletion was permanent
    }
  }

  @override
  Future<List<Photo>> present(List<Photo> photos) async {
    // A lookup per photo is a platform call each; past a few dozen, paging
    // through the whole library is far quicker.
    if (photos.length <= 50) {
      final out = <Photo>[];
      for (final p in photos) {
        final a = await AssetEntity.fromId(p.id);
        if (a == null) continue;
        _assets[p.id] = a;
        out.add(p);
      }
      return out;
    }
    final ids = <String>{};
    await for (final assets in _pages()) {
      for (final a in assets) {
        _assets[a.id] = a;
        ids.add(a.id);
      }
    }
    return [for (final p in photos) if (ids.contains(p.id)) p];
  }
}
