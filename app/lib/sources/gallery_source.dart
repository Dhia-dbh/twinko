import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:photo_manager_image_provider/photo_manager_image_provider.dart';

import '../core/orientation.dart';
import '../core/photo.dart';
import '../engine/background.dart';
import 'photo_source.dart';

/// The phone's photo library (Android MediaStore / iOS Photos): every photo,
/// or one album of it.  Each album keeps its own review.
class GallerySource extends PhotoSource {
  GallerySource({this.album}) {
    if (Platform.isAndroid) BackgroundWork.androidSdk().then((v) => _sdk = v).ignore();
  }

  /// Android's version, 0 until known.
  int _sdk = 0;

  /// Null for every photo on the device.
  final Album? album;

  final _assets = <String, AssetEntity>{};

  @override
  String get title => album?.name ?? 'All photos';

  @override
  String get key => album == null ? 'gallery' : 'gallery:${album!.id}';

  /// Whether photo access is already granted, without asking.
  static Future<bool> hasAccess() async => (await PhotoManager.getPermissionState(
    requestOption: const PermissionRequestOption(
      androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: true),
    ),
  )).hasAccess;

  /// The albums holding photos, largest first.
  static Future<List<Album>> albums() async {
    final paths = await PhotoManager.getAssetPathList(type: RequestType.image, hasAll: false);
    final out = <Album>[];
    for (final p in paths) {
      final n = await p.assetCountAsync;
      if (n > 0) out.add((id: p.id, name: p.name.isEmpty ? 'Untitled' : p.name, count: n));
    }
    return out..sort((a, b) => b.count.compareTo(a.count));
  }

  /// Number of photos on the device.
  static Future<int> totalCount() async {
    final paths = await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true);
    return paths.isEmpty ? 0 : await paths.first.assetCountAsync;
  }

  @override
  String get trashName => 'trash';

  /// Android 12+ can skip the system prompt shown for every trashed group,
  /// once the user allows "media management" for the app in Settings.
  static Future<bool> canSkipPrompts() async => Platform.isAndroid && await PhotoManager.canManageMedia();

  /// Whether this phone has that setting (Android 12+).
  static Future<bool> canOfferSkipPrompts() async => await BackgroundWork.androidSdk() >= 31;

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

  /// Every image of the library or album, 500 at a time.
  Stream<List<AssetEntity>> _pages() async* {
    final AssetPathEntity all;
    if (album == null) {
      final paths = await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true);
      if (paths.isEmpty) return;
      all = paths.first;
    } else {
      all = await AssetPathEntity.fromId(album!.id, type: RequestType.image);
    }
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
        photos.add(
          Photo(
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
          ),
        );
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
      photo.bytes = await _entity(photo).fileSize;
    } catch (_) {
      photo.bytes = (await (await _entity(photo).file)?.length()) ?? 0;
    }
  }

  @override
  Future<Uint8List?> analysisBytes(Photo photo) =>
      _entity(photo).thumbnailDataWithSize(const ThumbnailSize(320, 320), quality: 90);

  /// The asset for [p], looked up during the scan or rebuilt from its id:
  /// a saved review shows its photos before any lookup.
  AssetEntity _entity(Photo p) => _assets[p.id] ?? AssetEntity(id: p.id, typeInt: 1, width: p.width, height: p.height);

  @override
  Future<String?> folder(Photo photo) async {
    // A rebuilt entity knows only its id, so look the asset up then.
    final rel = _assets[photo.id]?.relativePath ?? (await AssetEntity.fromId(photo.id))?.relativePath;
    return rel == null ? null : folderLabel(rel);
  }

  @override
  ImageProvider image(Photo photo, {required int size}) =>
      AssetEntityImageProvider(_entity(photo), isOriginal: false, thumbnailSize: ThumbnailSize.square(size));

  static const _channel = MethodChannel('twinko/android');

  @override
  // Android 10 and older cannot ask to change another app's photo.
  bool get canEdit => _sdk >= 30;

  @override
  bool canRotate(Photo photo) => canEdit && isJpeg(photo.name);

  @override
  Future<Set<String>> rotate(Map<Photo, int> turns) async {
    // Android 11+ asks once for all of them, or not at all when TwinKO may
    // manage media.
    final ids = [for (final p in turns.keys) p.id];
    if (await _channel.invokeMethod<bool>('askToEdit', {'ids': ids}) != true) return {};
    final saved = <String>{};
    for (final MapEntry(key: photo, value: n) in turns.entries) {
      try {
        final head = await _channel.invokeMethod<Uint8List>('readHead', {'id': photo.id, 'length': orientationHead});
        final edit = head == null ? null : turnLeft(head, n);
        if (edit == null) continue;
        await _channel.invokeMethod<void>('edit', {
          'id': photo.id,
          'offset': edit.offset,
          'remove': edit.remove,
          'insert': edit.insert,
        });
        saved.add(photo.id);
      } on PlatformException {
        // Gone, or not ours to change: reported as not saved.
      }
    }
    return saved;
  }

  @override
  Future<Set<String>> delete(List<Photo> photos) async {
    final entities = [for (final p in photos) _entity(p)];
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
    final entities = [for (final p in photos) _entity(p)];
    try {
      return (await PhotoManager.editor.android.restoreFromTrash(entities)).toSet();
    } catch (_) {
      return {}; // Android 10 and older: deletion was permanent
    }
  }

  @override
  Future<List<Photo>> present(List<Photo> photos) async {
    if (photos.isEmpty) return [];
    final ids = {for (final p in photos) p.id};
    Set<String>? found;
    // Android: ask MediaStore for just these ids, a few hundred per query,
    // rather than one call per photo or a pass over the whole library.
    final numeric = RegExp(r'^\d+$');
    if (Platform.isAndroid && ids.every(numeric.hasMatch)) {
      try {
        found = {};
        final list = ids.toList();
        const chunk = 400;
        for (var s = 0; s < list.length; s += chunk) {
          final part = list.sublist(s, math.min(s + chunk, list.length));
          final assets = await PhotoManager.getAssetListRange(
            start: 0,
            end: part.length,
            type: RequestType.image,
            filterOption: CustomFilter.sql(where: '${CustomColumns.base.id} IN (${part.join(',')})'),
          );
          for (final a in assets) {
            _assets[a.id] = a;
            found.add(a.id);
          }
        }
      } catch (_) {
        found = null;
      }
    }
    // Elsewhere (iOS ids are not numbers), or if that query failed: one
    // lookup per photo, all at once.
    if (found == null) {
      final assets = await Future.wait([for (final id in ids) AssetEntity.fromId(id)]);
      found = {};
      for (final a in assets) {
        if (a == null) continue;
        _assets[a.id] = a;
        found.add(a.id);
      }
    }
    return [
      for (final p in photos)
        if (found.contains(p.id)) p,
    ];
  }
}
