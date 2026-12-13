import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:twinko/core/photo.dart';
import 'package:twinko/core/review_session.dart';
import 'package:twinko/engine/session_store.dart';
import 'package:twinko/sources/photo_source.dart';
import 'package:twinko/ui/photo_viewer.dart';
import 'package:twinko/ui/review_screen.dart';

/// 1x1 transparent PNG.
final _png = Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137,
  0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 0, 1, 0, 0, 5, 0, 1, 13, 10, 45, 180, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
]);

class _FakeSource extends PhotoSource {
  final trashed = <String>{};

  @override
  String get title => 'fake';
  @override
  String get key => 'fake';
  @override
  String get trashName => 'trash';
  @override
  Future<List<Photo>> list({void Function(int found)? onProgress}) async => [];
  @override
  Future<Uint8List?> analysisBytes(Photo photo) async => _png;
  @override
  ImageProvider image(Photo photo, {required int size}) => MemoryImage(_png);
  @override
  Future<Set<String>> delete(List<Photo> photos) async => {for (final p in photos) p.id}..forEach(trashed.add);
  @override
  Future<Set<String>> restore(List<Photo> photos) async => {for (final p in photos) if (trashed.remove(p.id)) p.id};
  @override
  Future<List<Photo>> present(List<Photo> photos) async => [for (final p in photos) if (!trashed.contains(p.id)) p];
}

void main() {
  testWidgets('keep several: tap keeps, tapping again un-keeps, long-press un-keeps; each choice is trashed and saved',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reviewMode': 'several'});
    final dir = Directory.systemTemp.createTempSync('twinko_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    Photo p(String id, int px) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
    final session = ReviewSession([
      PhotoGroup([p('a', 10), p('b', 20), p('c', 5)], GroupReason.burst),
      PhotoGroup([p('d', 10), p('e', 20)], GroupReason.burst),
    ]);
    final store = SessionStore(dir, 'fake');
    final source = _FakeSource();
    await tester.runAsync(() => store.start(session));
    await tester.pumpWidget(MaterialApp(home: ReviewScreen(session: session, source: source, store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Keep 1 · Next'), findsOneWidget); // 'b' is suggested

    final tile = find.bySemanticsLabel(RegExp(r'^Photo 1 of 3'));
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 400)); // past the double-tap window
    await tester.pumpAndSettle();
    expect(find.text('Keep 2 · Next'), findsOneWidget);
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 400)); // past the double-tap window
    await tester.pumpAndSettle();
    expect(find.text('Keep 1 · Next'), findsOneWidget);
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Keep 2 · Next'), findsOneWidget);
    await tester.longPress(tile);
    await tester.pumpAndSettle();
    expect(find.text('Keep 1 · Next'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Keep 1 · Next'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(source.trashed, {'a', 'c'});
    expect(find.text('2 of 2'), findsOneWidget);
    final saved = (await tester.runAsync(store.load))!;
    expect(saved.index, 1);
  });

  testWidgets('a double-tap opens the viewer and leaves the choice as it was', (tester) async {
    SharedPreferences.setMockInitialValues({'reviewMode': 'one'});
    final dir = Directory.systemTemp.createTempSync('twinko_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    Photo p(String id, int px) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
    final session = ReviewSession([
      PhotoGroup([p('a', 10), p('b', 20)], GroupReason.burst),
    ]);
    final store = SessionStore(dir, 'fake');
    final source = _FakeSource();
    await tester.runAsync(() => store.start(session));
    await tester.pumpWidget(MaterialApp(home: ReviewScreen(session: session, source: source, store: store)));
    await tester.pumpAndSettle();

    final tile = find.bySemanticsLabel(RegExp(r'^Photo 1 of 2'));
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsOneWidget);
    expect(source.trashed, isEmpty); // the first tap's "keep this one" was taken back
    expect(session.index, 0);
  });
}
