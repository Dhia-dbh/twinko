import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:twinko/engine/trashed_thumbs.dart';

/// A real 800x600 PNG, so shrinking has work to do.
Future<Uint8List> _photo() async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 800, 600), ui.Paint()..color = const ui.Color(0xFF3366AA));
  final img = await rec.endRecording().toImage(800, 600);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('trashed photos keep a thumbnail until their group drops out of the recent decisions', (tester) async {
    final dir = Directory.systemTemp.createTempSync('twinko_thumbs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final thumbs = TrashedThumbs(Directory('${dir.path}/t'));
    final png = (await tester.runAsync(_photo))!;

    await tester.runAsync(() => thumbs.store(5, {'a': png, 'b': Uint8List(3)}, {5}));
    expect(thumbs.fileFor(5, 'a').existsSync(), isTrue);
    expect(thumbs.fileFor(5, 'b').existsSync(), isFalse); // undecodable: skipped
    final small = (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(thumbs.fileFor(5, 'a').readAsBytesSync());
      return (await codec.getNextFrame()).image;
    }))!;
    expect((small.width, small.height), (TrashedThumbs.size, 360));

    await tester.runAsync(() => thumbs.store(6, {'c': png}, {6}));
    expect(thumbs.fileFor(6, 'c').existsSync(), isTrue);
    expect(thumbs.fileFor(5, 'a').existsSync(), isFalse);

    await tester.runAsync(thumbs.clear);
    expect(thumbs.dir.existsSync(), isFalse);
  });
}
