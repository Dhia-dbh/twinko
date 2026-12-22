import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exif/exif.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twinko/core/orientation.dart';
import 'package:twinko/core/photo.dart';
import 'package:twinko/sources/folder_source.dart';

/// 48x32, a different colour in each corner, without EXIF.
final _plain = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAoHBwgHBgoICAgLCgoLDhgQDg0NDh0VFhEYIx8lJCIfIiEmKzcvJik0KSEiMEExNDk7Pj4+JS5ESU'
  'M8SDc9Pjv/2wBDAQoLCw4NDhwQEBw7KCIoOzs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozv/wAARCAAg'
  'ADADAREAAhEBAxEB/8QAFwABAQEBAAAAAAAAAAAAAAAAAAYIBf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAYAQEBAQEBAAAAAAAAAAAAAAAABQ'
  'gHBv/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AOCiOoAAAKBNZ2AT6k0SAAAoE1nYBAu+vWAAANBsvrQDPjUCKAAA0Gy+tAP/'
  '2Q==',
);

/// The same with a camera, a date and a place, but no orientation.
final _dated = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/4QC0RXhpZgAATU0AKgAAAAgAAwEPAAIAAAAEQ2FtAAEyAAIAAAAUAAAAMoglAAQAAAABAAAARgAAAAAyMD'
  'I2OjA3OjA2IDE2OjA2OjQyAAAEAAEAAgAAAAJOAAAAAAIABQAAAAMAAAB8AAMAAgAAAAJFAAAAAAQABQAAAAMAAACUAAAAAAAAACQAAAABAAAA'
  'MAAAAAEAAAAAAAAAAQAAAAoAAAABAAAACgAAAAEAAAAAAAAAAf/bAEMACgcHCAcGCggICAsKCgsOGBAODQ0OHRUWERgjHyUkIh8iISYrNy8mKT'
  'QpISIwQTE0OTs+Pj4lLkRJQzxINz0+O//bAEMBCgsLDg0OHBAQHDsoIig7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7'
  'Ozs7Ozs7Ozs7O//AABEIACAAMAMBEQACEQEDEQH/xAAXAAEBAQEAAAAAAAAAAAAAAAAABggF/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/EABgBAQ'
  'EBAQEAAAAAAAAAAAAAAAAFCAcG/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8A4KI6gAAAoE1nYBPqTRIAACgTWdgEC769YAAA'
  '0Gy+tAM+NQIoAADQbL60A//Z',
);

Uint8List _apply(Uint8List file, int turns) {
  final e = turnLeft(file, turns)!;
  return Uint8List.fromList([...file.sublist(0, e.offset), ...e.insert, ...file.sublist(e.offset + e.remove)]);
}

/// Size, then the corners as shown: top left, top right, bottom right, bottom left.
Future<(int, int, List<String>)> _shown(Uint8List file) async {
  final image = (await (await ui.instantiateImageCodec(file)).getNextFrame()).image;
  final px = (await image.toByteData())!;
  final w = image.width, h = image.height;
  String at(int x, int y) {
    bool on(int c) => px.getUint8((y * w + x) * 4 + c) > 128;
    return '${on(0) ? 'r' : ''}${on(1) ? 'g' : ''}${on(2) ? 'b' : ''}';
  }

  return (w, h, [at(3, 3), at(w - 4, 3), at(w - 4, h - 4), at(3, h - 4)]);
}

Future<Map<String, IfdTag>> _tags(Uint8List file) => readExifFromBytes(file);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, file) in [('no EXIF', _plain), ('EXIF without orientation', _dated)]) {
    test('$name: each turn is a quarter to the left, four bring it back', () async {
      final (w, h, corners) = await _shown(file);
      var now = file;
      for (var n = 1; n <= 4; n++) {
        now = _apply(now, 1);
        final (tw, th, turned) = await _shown(now);
        expect((tw, th), n.isOdd ? (h, w) : (w, h));
        // What was top right is now top left.
        expect(turned, [for (var i = 0; i < 4; i++) corners[(i + n) % 4]], reason: 'after $n');
        final (aw, ah, atOnce) = await _shown(_apply(file, n));
        expect((aw, ah), (tw, th));
        expect(atOnce, turned);
      }
    });
  }

  test('mirrored orientations turn left too', () async {
    final e = turnLeft(_plain, 1)!;
    for (var o = 1; o <= 8; o++) {
      final start = _apply(_plain, 1);
      final at = e.offset + 10 + 18; // the tag's value in the EXIF just added
      start[at + 1] = o;
      final (w, h, corners) = await _shown(start);
      final (tw, th, turned) = await _shown(_apply(start, 1));
      expect((tw, th), (h, w), reason: 'from $o');
      expect(turned, [for (var i = 0; i < 4; i++) corners[(i + 1) % 4]], reason: 'from $o');
    }
  });

  test('the rest of the EXIF survives', () async {
    final before = await _tags(_dated), after = await _tags(_apply(_apply(_dated, 1), 2));
    expect(before.keys, contains('GPS GPSLatitude'));
    for (final k in before.keys) {
      if (k == 'Image GPSInfo') continue; // an offset
      expect(after[k]?.printable, before[k]!.printable, reason: k);
    }
    expect(after['Image Orientation']!.values.toList(), [6]);
  });

  test('other files and broken ones are left alone', () {
    expect(turnLeft(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]), 1), isNull);
    expect(turnLeft(Uint8List(0), 1), isNull);
    // Cut inside the EXIF.
    expect(turnLeft(Uint8List.sublistView(_dated, 0, 60), 1), isNull);
  });

  test('a folder saves turns to its files', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_turn');
    addTearDown(() => dir.delete(recursive: true));
    Future<Photo> put(String name, List<int> bytes) async {
      final f = await File('${dir.path}/$name').writeAsBytes(bytes);
      return Photo(id: f.path, path: f.path, name: name, bytes: bytes.length, modified: DateTime(2026));
    }

    final a = await put('a.jpg', _plain), b = await put('b.JPEG', _dated), c = await put('c.png', _plain.sublist(4));
    final gone = Photo(id: 'gone', path: '${dir.path}/gone.jpg', name: 'gone.jpg', bytes: 1, modified: DateTime(2026));
    final source = FolderSource(dir.path);
    expect([a, b, c].map(source.canRotate), [true, true, false]);
    expect(await source.rotate({a: 1, b: 3, c: 1, gone: 1}), {a.id, b.id});
    expect(await File(a.path!).readAsBytes(), _apply(_plain, 1));
    expect(await File(b.path!).readAsBytes(), _apply(_dated, 3));
    // Now the tag is there: only its two bytes change.
    expect(await source.rotate({a: 1}), {a.id});
    expect(await File(a.path!).readAsBytes(), _apply(_plain, 2));
    expect(await dir.list().length, 3); // nothing left behind
  });
}
