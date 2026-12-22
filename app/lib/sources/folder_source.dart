import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:exif/exif.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/orientation.dart';
import '../core/photo.dart';
import 'photo_source.dart';

/// A folder on disk (typically a phone backup), scanned recursively, or
/// only the photos directly in one of its subfolders.  Each keeps its own
/// review.
class FolderSource extends PhotoSource {
  FolderSource(this.root, {this.album});

  final String root;

  /// A folder under [root] (or [root] itself) whose own photos alone are
  /// scanned, subfolders left out.  Null for the whole tree.
  final Album? album;

  /// Formats the desktop engine can decode.  HEIC is skipped: neither the
  /// Linux nor the Windows build of Flutter ships a decoder for it.
  static const extensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  /// Fallback trash, used when the OS trash is unavailable.
  static const trashDirName = '.twinko_trash';

  @override
  String get title => album?.name ?? p.basename(root);

  @override
  String get key =>
      'folder:${p.normalize(p.absolute(root))}${album == null ? '' : '#${p.normalize(p.absolute(album!.id))}'}';

  /// The folders under [root] that hold photos directly, largest first, and
  /// the number of photos in the whole tree.  Walked on another isolate.
  static Future<(List<Album>, int)> albums(String root) => Isolate.run(() {
    final counts = <String, int>{};
    void walk(Directory d) {
      final List<FileSystemEntity> entries;
      try {
        entries = d.listSync(followLinks: false);
      } catch (_) {
        return; // unreadable folder
      }
      for (final e in entries) {
        if (e is Directory) {
          if (p.basename(e.path) != trashDirName) walk(e);
        } else if (e is File && extensions.contains(p.extension(e.path).toLowerCase())) {
          counts[d.path] = (counts[d.path] ?? 0) + 1;
        }
      }
    }

    walk(Directory(root));
    final albums = [
      for (final MapEntry(key: dir, value: n) in counts.entries)
        (id: dir, name: p.equals(dir, root) ? '${p.basename(root)} (top)' : p.relative(dir, from: root), count: n),
    ]..sort((a, b) => b.count.compareTo(a.count));
    return (albums, counts.values.fold(0, (a, b) => a + b));
  });

  @override
  String get trashName => Platform.isWindows ? 'Recycle Bin' : 'trash';

  @override
  Future<List<Photo>> list({void Function(int found)? onProgress}) async {
    final photos = <Photo>[];
    final dir = album?.id ?? root;
    await for (final e in Directory(dir).list(recursive: album == null, followLinks: false)) {
      if (e is! File || !extensions.contains(p.extension(e.path).toLowerCase())) continue;
      if (p.split(p.relative(e.path, from: root)).any((s) => s == trashDirName)) continue;
      final st = await e.stat();
      photos.add(
        Photo(
          id: e.path,
          path: e.path,
          name: p.basename(e.path),
          bytes: st.size,
          modified: st.modified,
          // The file time is a placeholder until EXIF is read: copies reset it.
          takenAt: st.modified,
          timeReliable: false,
        ),
      );
      if (photos.length % 200 == 0) onProgress?.call(photos.length);
    }
    onProgress?.call(photos.length);
    return photos;
  }

  @override
  Future<void> loadDetails(Photo photo) async {
    RandomAccessFile? f;
    try {
      f = await File(photo.path!).open();
      // EXIF lives in the first APP1 segment, which is at most 64 KB.
      final head = await f.read(128 * 1024);
      final tags = await readExifFromBytes(head, details: false);
      final taken = _exifDate(tags['EXIF DateTimeOriginal'] ?? tags['Image DateTime']);
      if (taken != null) {
        photo.takenAt = taken;
        photo.timeReliable = true;
      }
      final lat = _gps(tags['GPS GPSLatitude'], tags['GPS GPSLatitudeRef'], 'S');
      final lon = _gps(tags['GPS GPSLongitude'], tags['GPS GPSLongitudeRef'], 'W');
      if (lat != null && lon != null) {
        photo.lat = lat;
        photo.lon = lon;
      }
    } catch (_) {
      // No or broken EXIF: keep the file-system metadata.
    } finally {
      await f?.close();
    }
  }

  @override
  Future<String?> folder(Photo photo) async {
    final path = photo.path;
    if (path == null) return null;
    final rel = p.relative(p.dirname(path), from: root);
    return folderLabel(rel == '.' ? p.basename(root) : rel);
  }

  @override
  Future<Uint8List?> analysisBytes(Photo photo) async {
    try {
      return await File(photo.path!).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  ImageProvider image(Photo photo, {required int size}) =>
      ResizeImage(FileImage(File(photo.path!)), width: size, height: size, policy: ResizeImagePolicy.fit);

  @override
  bool get canEdit => true;

  @override
  bool canRotate(Photo photo) => isJpeg(photo.name);

  @override
  Future<Set<String>> rotate(Map<Photo, int> turns) async {
    final saved = <String>{};
    for (final MapEntry(key: photo, value: n) in turns.entries) {
      try {
        if (await _turn(File(photo.path!), n)) saved.add(photo.id);
      } catch (_) {
        // Read-only or gone: reported as not saved.
      }
    }
    return saved;
  }

  static Future<bool> _turn(File file, int turns) async {
    final reader = await file.open();
    final ByteEdit? edit;
    try {
      edit = turnLeft(await reader.read(orientationHead), turns);
    } finally {
      await reader.close();
    }
    if (edit == null) return false;
    if (edit.insert.length == edit.remove) {
      // "append" is the mode that writes without emptying the file first.
      final f = await file.open(mode: FileMode.append);
      try {
        await f.setPosition(edit.offset);
        await f.writeFrom(edit.insert);
        await f.flush();
      } finally {
        await f.close();
      }
      return true;
    }
    // The file grows: write it whole beside the old one, then swap, so a
    // crash never leaves half a photo.
    final all = await file.readAsBytes();
    final next = File('${file.path}.twinko-part');
    try {
      await next.writeAsBytes([
        ...Uint8List.sublistView(all, 0, edit.offset),
        ...edit.insert,
        ...Uint8List.sublistView(all, edit.offset + edit.remove),
      ], flush: true);
      await next.rename(file.path);
    } catch (_) {
      if (await next.exists()) await next.delete();
      rethrow;
    }
    return true;
  }

  @override
  Future<Set<String>> delete(List<Photo> photos) async {
    final paths = [for (final ph in photos) ph.path!];
    try {
      if (Platform.isLinux) {
        for (var i = 0; i < paths.length; i += 200) {
          await Process.run('gio', ['trash', '--', ...paths.skip(i).take(200)]);
        }
      } else if (Platform.isWindows) {
        await _windowsRecycle(paths);
      }
    } catch (_) {
      // Fall through: anything still present goes to the fallback trash.
    }
    final gone = <String>{};
    for (final ph in photos) {
      final f = File(ph.path!);
      if (!await f.exists()) {
        gone.add(ph.id);
        continue;
      }
      try {
        final dest = File(p.join(root, trashDirName, p.relative(f.path, from: root)));
        await dest.parent.create(recursive: true);
        await f.rename(dest.path);
        gone.add(ph.id);
      } catch (_) {}
    }
    return gone;
  }

  @override
  Future<Set<String>> restore(List<Photo> photos) async {
    final want = {for (final ph in photos) p.normalize(ph.path!): ph.id};
    final back = <String>{};
    // The fallback trash first: those files never reached the OS trash.
    for (final MapEntry(key: path, value: id) in want.entries) {
      final kept = File(p.join(root, trashDirName, p.relative(path, from: root)));
      try {
        if (await kept.exists() && !await File(path).exists()) {
          await kept.rename(path);
          back.add(id);
        }
      } catch (_) {}
    }
    final rest = {
      for (final e in want.entries)
        if (!back.contains(e.value)) e.key,
    };
    if (rest.isEmpty) return back;
    try {
      if (Platform.isLinux) {
        await _linuxRestore(rest);
      } else if (Platform.isWindows) {
        await _windowsRestore(rest);
      }
    } catch (_) {}
    for (final path in rest) {
      if (await File(path).exists()) back.add(want[path]!);
    }
    return back;
  }

  @override
  Future<List<Photo>> present(List<Photo> photos) async {
    // One pass on a background isolate: awaiting each check on the UI isolate
    // costs ~7 ms a file (22 s for 3,000 photos).
    final paths = [for (final ph in photos) ph.path!];
    final there = await Isolate.run(() => [for (final x in paths) File(x).existsSync()]);
    return [
      for (var i = 0; i < photos.length; i++)
        if (there[i]) photos[i],
    ];
  }

  /// `gio trash --list` prints `trash:///name<TAB>/original/path` per item.
  Future<void> _linuxRestore(Set<String> paths) async {
    final listed = await Process.run('gio', ['trash', '--list']);
    for (final line in (listed.stdout as String).split('\n')) {
      final tab = line.indexOf('\t');
      if (tab < 0 || !paths.contains(p.normalize(line.substring(tab + 1)))) continue;
      await Process.run('gio', ['trash', '--restore', line.substring(0, tab)]);
    }
  }

  /// Restores like Explorer does: each deleted file is `$R<id>` in the
  /// drive's `$Recycle.Bin\<user SID>`, next to a `$I<id>` index holding its
  /// original path (v1: fixed 260 UTF-16 chars at byte 24; v2: length at 24,
  /// path from 28).
  Future<void> _windowsRestore(Set<String> paths) async {
    final want = {for (final x in paths) x.toLowerCase(): x};
    final bin = Directory(p.join(p.rootPrefix(p.absolute(root)), r'$Recycle.Bin'));
    await for (final sid in bin.list(followLinks: false)) {
      if (sid is! Directory) continue;
      try {
        await for (final f in sid.list(followLinks: false)) {
          final name = p.basename(f.path);
          if (f is! File || !name.startsWith(r'$I')) continue;
          final b = await f.readAsBytes();
          if (b.length < 28) continue;
          final d = ByteData.sublistView(b);
          final version = d.getInt64(0, Endian.little);
          final (start, chars) = version == 2 ? (28, d.getInt32(24, Endian.little)) : (24, 260);
          if (start + chars * 2 > b.length) continue;
          final units = [for (var i = 0; i < chars; i++) d.getUint16(start + i * 2, Endian.little)];
          final end = units.indexOf(0);
          final original = want[String.fromCharCodes(end < 0 ? units : units.sublist(0, end)).toLowerCase()];
          if (original == null || await File(original).exists()) continue;
          final data = File(p.join(sid.path, '\$R${name.substring(2)}'));
          if (!await data.exists()) continue;
          await File(original).parent.create(recursive: true);
          await data.rename(original);
          await f.delete();
          want.remove(original.toLowerCase());
        }
      } catch (_) {
        // Other users' bins are not readable.
      }
    }
  }

  Future<void> _windowsRecycle(List<String> paths) async {
    // Paths go through a UTF-8 list file so no path is ever parsed as code.
    final list = File(p.join(Directory.systemTemp.path, 'twinko_recycle_${DateTime.now().microsecondsSinceEpoch}.txt'));
    await list.writeAsString(paths.join('\n'), flush: true);
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'Add-Type -AssemblyName Microsoft.VisualBasic; '
            r'Get-Content -LiteralPath $args[0] -Encoding UTF8 | ForEach-Object { '
            r"[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($_, 'OnlyErrorDialogs', 'SendToRecycleBin') }",
        list.path,
      ]);
    } finally {
      await list.delete();
    }
  }
}

DateTime? _exifDate(IfdTag? tag) {
  final m = RegExp(r'(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})').firstMatch(tag?.printable ?? '');
  if (m == null) return null;
  final v = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  if (v[0] < 1980) return null; // unset camera clocks
  return DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
}

double? _gps(IfdTag? value, IfdTag? ref, String negative) {
  final parts = value?.values.toList();
  if (parts == null || parts.length < 3) return null;
  double r(Object x) => x is Ratio ? (x.denominator == 0 ? 0 : x.numerator / x.denominator) : (x as num).toDouble();
  final deg = r(parts[0]) + r(parts[1]) / 60 + r(parts[2]) / 3600;
  return ref?.printable.trim().toUpperCase() == negative ? -deg : deg;
}
