import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:twinko/core/photo.dart';
import 'package:twinko/core/review_session.dart';
import 'package:twinko/engine/embedder.dart';
import 'package:twinko/engine/scan_job.dart';
import 'package:twinko/engine/scanner.dart';
import 'package:twinko/engine/session_store.dart';
import 'package:twinko/sources/photo_source.dart';
import 'package:twinko/ui/brand.dart';
import 'package:twinko/ui/format.dart';
import 'package:twinko/ui/photo_viewer.dart';
import 'package:twinko/ui/review_screen.dart';

/// 1x1 transparent PNG.
final _png = Uint8List.fromList([
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  13,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  0,
  1,
  0,
  0,
  5,
  0,
  1,
  13,
  10,
  45,
  180,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
]);

class _FakeSource extends PhotoSource {
  final trashed = <String>{};

  /// Trips to the trash: each one is a system prompt on Android.
  var requests = 0;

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
  Future<Set<String>> delete(List<Photo> photos) async {
    requests++;
    return {for (final p in photos) p.id}..forEach(trashed.add);
  }

  @override
  Future<Set<String>> restore(List<Photo> photos) async => {
    for (final p in photos)
      if (trashed.remove(p.id)) p.id,
  };
  @override
  Future<List<Photo>> present(List<Photo> photos) async => [
    for (final p in photos)
      if (!trashed.contains(p.id)) p,
  ];
}

/// A scan that reports what the test tells it to.
class _Scan extends ScanJob {
  _Scan(ReviewSession session, SessionStore store)
    : super(
        source: _FakeSource(),
        spec: ModelSpec(ModelTier.mobile, {
          'file': 'x.onnx',
          'size': 8,
          'dim': 8,
          'mean': [0, 0, 0],
          'std': [1, 1, 1],
          'weak': 0.7,
          'strong': 0.9,
        }),
        session: session,
        store: store,
      );

  void found(List<PhotoGroup> groups) {
    session.addGroups(groups);
    notifyListeners();
  }

  void end() {
    session.complete = true;
    progress = null;
    notifyListeners();
  }
}

/// Runs [action] where the file I/O it starts (saving) can finish.  Pass
/// [settle] false when it leads to a screen that animates without end.
Future<void> _withIO(WidgetTester tester, void Function() action, {bool settle = true}) async {
  await tester.runAsync(() async {
    action();
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// [screen] opened over a blank page, so it can be left.
Widget _over(Widget screen) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
          child: const Text('open'),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'keep several: tap keeps, tapping again un-keeps, long-press un-keeps; choices are marked, saved, and trashed together on leaving',
    (tester) async {
      SharedPreferences.setMockInitialValues({'reviewMode': 'several'});
      final dir = Directory.systemTemp.createTempSync('twinko_ui');
      addTearDown(() => dir.deleteSync(recursive: true));
      Photo p(String id, int px) =>
          Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
      final session = ReviewSession([
        PhotoGroup([p('a', 10), p('b', 20), p('c', 5)], GroupReason.burst),
        PhotoGroup([p('d', 10), p('e', 20)], GroupReason.burst),
      ]);
      final store = SessionStore(dir, 'fake');
      final source = _FakeSource();
      await tester.runAsync(() => store.start(session));
      await tester.pumpWidget(_over(ReviewScreen(session: session, source: source, store: store)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Keep 1 of 3'), findsOneWidget); // 'b' is suggested

      final tile = find.bySemanticsLabel(RegExp(r'^Photo 1 of 3'));
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 400)); // past the double-tap window
      await tester.pumpAndSettle();
      expect(find.text('Keep 2 of 3'), findsOneWidget);
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 400)); // past the double-tap window
      await tester.pumpAndSettle();
      expect(find.text('Keep 1 of 3'), findsOneWidget);
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Keep 2 of 3'), findsOneWidget);
      await tester.longPress(tile);
      await tester.pumpAndSettle();
      expect(find.text('Keep 1 of 3'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('Keep 1 of 3'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(source.trashed, isEmpty); // only marked so far
      expect(find.text('2 of 2'), findsOneWidget);
      final saved = (await tester.runAsync(store.load))!;
      expect(saved.index, 1);
      expect({for (final p in saved.pending) p.id}, {'a', 'c'});

      // Leaving for later sends what is marked to the trash, in one request.
      await tester.runAsync(() async {
        await tester.tap(find.text('Continue later'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(source.trashed, {'a', 'c'});
      expect(source.requests, 1);
      expect(find.text('open'), findsOneWidget);
      final after = (await tester.runAsync(store.load))!;
      expect(after.pending, isEmpty);
      expect(after.trashed, {'a', 'c'});
    },
  );

  testWidgets('finishing the review trashes every group at once', (tester) async {
    SharedPreferences.setMockInitialValues({'reviewMode': 'several'});
    final dir = Directory.systemTemp.createTempSync('twinko_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    Photo p(String id, int px) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
    final session = ReviewSession([
      PhotoGroup([p('a', 10), p('b', 20)], GroupReason.burst),
      PhotoGroup([p('c', 10), p('d', 20)], GroupReason.burst),
      PhotoGroup([p('e', 10), p('f', 20)], GroupReason.burst),
    ]);
    final store = SessionStore(dir, 'fake');
    final source = _FakeSource();
    await tester.runAsync(() => store.start(session));
    await tester.pumpWidget(
      MaterialApp(
        home: ReviewScreen(session: session, source: source, store: store),
      ),
    );
    await tester.pumpAndSettle();
    for (final n in [1, 2]) {
      await _withIO(tester, () => tester.tap(find.text('Keep 1 of 2')));
      expect(find.text('${n + 1} of 3'), findsOneWidget);
    }
    expect(source.requests, 0);
    await _withIO(tester, () => tester.tap(find.text('Keep 1 of 2')));
    expect(source.trashed, {'a', 'c', 'e'});
    expect(source.requests, 1);
    expect(find.textContaining('3 photos from 3 groups moved to the trash'), findsOneWidget);
  });

  test('the review can start at 5 groups, or at 200 photos with one', () {
    Photo p(String id) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026));
    var n = 0;
    PhotoGroup g() => PhotoGroup([p('${n++}'), p('${n++}')], GroupReason.burst);
    final session = ReviewSession([], complete: false);
    final scan = _Scan(session, SessionStore(Directory.systemTemp, 'unused'));
    expect(scan.ready, isFalse);
    session.addGroups([g()]);
    scan.analysed = 199;
    expect(scan.ready, isFalse);
    scan.analysed = 200;
    expect(scan.ready, isTrue);
    scan.analysed = 0;
    session.addGroups([g(), g(), g()]);
    expect(scan.ready, isFalse);
    session.addGroups([g()]);
    expect(scan.ready, isTrue);
    // Nothing left to review: nothing to open.
    for (var i = 0; i < 5; i++) {
      session.record({}, group: i);
    }
    expect(scan.ready, isFalse);
    // A finished scan with a single group opens it.
    session.addGroups([g()]);
    scan.analysed = 0;
    session.complete = true;
    expect(scan.ready, isTrue);
  });

  testWidgets('review starts while the scan runs, waits for it, and goes on with what it finds', (tester) async {
    SharedPreferences.setMockInitialValues({'reviewMode': 'several'});
    final dir = Directory.systemTemp.createTempSync('twinko_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    Photo p(String id, int px) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
    final session = ReviewSession([
      PhotoGroup([p('a', 10), p('b', 20)], GroupReason.burst),
    ], complete: false);
    final store = SessionStore(dir, 'fake');
    final source = _FakeSource();
    final scan = _Scan(session, store)..progress = const ScanProgress('Finding look-alikes', 10, 40);
    await tester.runAsync(() => store.start(session));
    await tester.pumpWidget(
      MaterialApp(
        home: ReviewScreen(session: session, source: source, store: store, scan: scan),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 of 1+'), findsOneWidget);

    await _withIO(tester, () => tester.tap(find.text('Keep 1 of 2')), settle: false);
    expect(find.text('Still looking'), findsOneWidget);
    // The strip numbers its frames with the photos being read, and keeps moving.
    expect(find.text('0011'), findsOneWidget);
    expect(find.text('Finding look-alikes · 10 of 40'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);
    expect(source.requests, 0); // not done: more may come

    scan.found([
      PhotoGroup([p('c', 10), p('d', 20)], GroupReason.burst),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('2 of 2+'), findsOneWidget);
    await _withIO(tester, () => tester.tap(find.text('Keep 1 of 2')), settle: false);
    expect(find.text('Still looking'), findsOneWidget);

    await _withIO(tester, scan.end);
    expect(source.trashed, {'a', 'c'});
    expect(source.requests, 1);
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
    await tester.pumpWidget(
      MaterialApp(
        home: ReviewScreen(session: session, source: source, store: store),
      ),
    );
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

  testWidgets('the keep button says what it keeps and keeps one size', (tester) async {
    SharedPreferences.setMockInitialValues({'reviewMode': 'several'});
    final dir = Directory.systemTemp.createTempSync('twinko_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    Photo p(String id, int px) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: px, height: px);
    final session = ReviewSession([
      PhotoGroup([p('a', 10), p('b', 20)], GroupReason.burst), // 'b' is suggested
    ]);
    final store = SessionStore(dir, 'fake');
    await tester.runAsync(() => store.start(session));
    await tester.pumpWidget(
      MaterialApp(
        home: ReviewScreen(session: session, source: _FakeSource(), store: store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Keep all'), findsNothing); // no separate button any more
    final button = find.ancestor(of: find.text('Keep 1 of 2'), matching: find.byType(FilledButton));
    final size = tester.getSize(button);

    Future<void> tap(int n) async {
      await tester.tap(find.bySemanticsLabel(RegExp('^Photo $n of 2')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    await tap(1);
    expect(find.text('Keep all 2'), findsOneWidget);
    expect(tester.getSize(find.ancestor(of: find.text('Keep all 2'), matching: find.byType(FilledButton))), size);
    await tap(1);
    await tap(2);
    expect(find.text('Tap photos to keep'), findsOneWidget);
    expect(
      tester.getSize(find.ancestor(of: find.text('Tap photos to keep'), matching: find.byType(FilledButton))),
      size,
    );
  });

  testWidgets('double-tap zooms the full-screen photo in, and out again', (tester) async {
    Photo p(String id) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: 10, height: 10);
    final group = PhotoGroup([p('a'), p('b')], GroupReason.burst);
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoViewer(group: group, source: _FakeSource(), initial: 0, keepOne: true, kept: const {}),
      ),
    );
    await tester.pumpAndSettle();
    double scale() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    final photo = find.byType(InteractiveViewer).first;

    Future<void> doubleTap() async {
      await tester.tap(photo);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(photo);
      await tester.pumpAndSettle();
    }

    expect(scale(), 1);
    await doubleTap();
    expect(scale(), closeTo(2.5, 0.01));
    expect(find.text('Zoom out to choose'), findsOneWidget);
    await doubleTap();
    expect(scale(), 1);
  });

  testWidgets('full screen: tapping the photo toggles it, the keep button and details replace Delete all', (
    tester,
  ) async {
    Photo p(String id) => Photo(
      id: id,
      name: id,
      bytes: 2000000,
      modified: DateTime(2026),
      takenAt: DateTime(2026, 7, 6, 16, 6, 42),
      timeReliable: true,
      width: 10,
      height: 10,
    );
    final group = PhotoGroup([p('a'), p('b'), p('c')], GroupReason.burst);
    ViewerResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => result = await Navigator.of(c).push<ViewerResult>(
              MaterialPageRoute(
                builder: (_) =>
                    PhotoViewer(group: group, source: _FakeSource(), initial: 0, keepOne: false, kept: const {'a'}),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Delete all'), findsNothing);
    expect(find.text('Keep 1 of 3'), findsOneWidget);
    expect(find.text('16:06'), findsOneWidget); // no seconds
    expect(find.text('10×10 · 2.0 MB'), findsOneWidget);

    await tester.tap(find.byType(InteractiveViewer).first); // un-keep 'a'
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Tap photos to keep'), findsOneWidget);
    await tester.tap(find.byType(InteractiveViewer).first); // keep it again
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Keep 1 of 3'), findsOneWidget);

    await tester.tap(find.text('Keep 1 of 3'));
    await tester.pumpAndSettle();
    expect(result?.next, isTrue);
    expect(result?.kept, {'a'});
  });

  testWidgets('picking a far photo in the filmstrip loads only that photo', (tester) async {
    Photo p(String id) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: 10, height: 10);
    final group = PhotoGroup([for (var i = 0; i < 6; i++) p('$i')], GroupReason.burst);
    final source = _RecordingSource();
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoViewer(group: group, source: source, initial: 0, keepOne: false, kept: const {'0'}),
      ),
    );
    await tester.pumpAndSettle();
    source.large.clear();
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Photo 6')));
    await tester.pumpAndSettle();
    expect(find.text('6 of 6'), findsOneWidget);
    expect(source.large, contains('5'));
    expect(source.large.intersection({'1', '2', '3', '4'}), isEmpty); // nothing in between
  });

  testWidgets('full screen: a tap toggles at once, even while a swipe is still settling', (tester) async {
    Photo p(String id) => Photo(id: id, name: id, bytes: 100, modified: DateTime(2026), width: 10, height: 10);
    final group = PhotoGroup([p('a'), p('b'), p('c')], GroupReason.burst);
    await tester.pumpWidget(
      MaterialApp(
        home: PhotoViewer(group: group, source: _FakeSource(), initial: 0, keepOne: false, kept: const {'a'}),
      ),
    );
    await tester.pumpAndSettle();
    final photo = find.byType(PageView);

    await tester.tap(photo);
    await tester.pump(); // one frame: no double-tap wait
    expect(find.text('Tap photos to keep'), findsOneWidget);
    expect(find.text('Tap to keep'), findsWidgets);
    await tester.pump(const Duration(milliseconds: 400));

    // Fling to the next photo and tap before it has come to rest.
    await tester.fling(photo, const Offset(-300, 0), 1500);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('2 of 3'), findsOneWidget);
    final page = tester.widget<PageView>(photo).controller!.page!;
    expect(page, isNot(closeTo(page.roundToDouble(), 0.001))); // still moving
    await tester.tap(photo, warnIfMissed: false);
    await tester.pump();
    expect(find.text('Keep 1 of 3'), findsOneWidget); // 'b' kept
    await tester.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('Keep 1 of 3'), findsOneWidget);
  });

  group('rotate', () {
    Photo p(String name) => Photo(id: name, name: name, bytes: 100, modified: DateTime(2026), width: 20, height: 10);
    ViewerResult? result;

    Future<void> open(WidgetTester tester, PhotoSource source) async {
      final group = PhotoGroup([p('a.jpg'), p('b.png'), p('c.jpg')], GroupReason.burst);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => result = await Navigator.of(c).push<ViewerResult>(
                MaterialPageRoute(
                  builder: (_) =>
                      PhotoViewer(group: group, source: source, initial: 0, keepOne: false, kept: const {'a.jpg'}),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    final button = find.byTooltip('Rotate left (R)');

    testWidgets('each press turns the photo a quarter to the left', (tester) async {
      await open(tester, _TurningSource());
      RotatedBox big() => tester.widget(find.descendant(of: find.byType(PageView), matching: find.byType(RotatedBox)));
      expect(big().quarterTurns, 0);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(big().quarterTurns, -1);
      expect(find.textContaining('10×20'), findsOneWidget);
      expect(find.text('Keep 1 of 3'), findsOneWidget); // the choice is untouched
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(big().quarterTurns, -2);
      expect(find.textContaining('20×10'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(result!.turns, {'a.jpg': 2});
    });

    testWidgets('four presses leave nothing to save; a PNG says why not', (tester) async {
      await open(tester, _TurningSource());
      for (var i = 0; i < 4; i++) {
        await tester.tap(button);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      expect(find.text('Only JPEG photos can be rotated for now.'), findsOneWidget);
      await tester.tap(find.text('Keep 1 of 3'));
      await tester.pumpAndSettle();
      expect(result!.next, isTrue);
      expect(result!.turns, isEmpty);
    });

    testWidgets('closing full screen saves the turns, and says when it could not', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('twinko_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photos = [p('a.jpg'), p('b.jpg')];
      final session = ReviewSession([PhotoGroup(photos, GroupReason.burst)]);
      final store = SessionStore(dir, 'fake');
      await tester.runAsync(() => store.start(session));
      final source = _TurningSource();
      await tester.pumpWidget(
        MaterialApp(
          theme: twinkoTheme(Brightness.light),
          home: ReviewScreen(session: session, source: source, store: store),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> turnOnce() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        // The review is saved to a real file, a few steps at a time.
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
      }

      await turnOnce();
      expect(source.saved, {'a.jpg': 1});
      expect((photos[0].width, photos[0].height), (10, 20));
      expect((photos[1].width, photos[1].height), (20, 10));
      expect((await tester.runAsync(store.load))!.groups.first.photos.first.width, 10);
      source.refuse = true;
      await turnOnce();
      expect(find.text('1 rotation not saved.'), findsOneWidget);
      expect((photos[0].width, photos[0].height), (10, 20));
    });

    testWidgets('no button where photos cannot be changed', (tester) async {
      await open(tester, _FakeSource());
      expect(button, findsNothing);
    });
  });

  test('times show hours and minutes on a 24- or 12-hour clock', () {
    final t = DateTime(2026, 7, 6, 16, 6, 42);
    expect(formatTime(t), '16:06');
    Clock.use24h.value = false;
    addTearDown(() => Clock.use24h.value = true);
    expect(formatTime(t), '4:06 PM');
    expect(formatTime(DateTime(2026, 1, 1, 0, 5)), '12:05 AM');
  });
}

/// Turns photos, except those refused.
class _TurningSource extends _FakeSource {
  final saved = <String, int>{};
  var refuse = false;

  @override
  bool get canEdit => true;
  @override
  bool canRotate(Photo photo) => isJpeg(photo.name);
  @override
  Future<Set<String>> rotate(Map<Photo, int> turns) async {
    if (refuse) return {};
    for (final e in turns.entries) {
      saved[e.key.id] = e.value;
    }
    return {for (final p in turns.keys) p.id};
  }
}

/// Records which photos were asked for at full-screen size.
class _RecordingSource extends _FakeSource {
  final large = <String>{};

  @override
  ImageProvider image(Photo photo, {required int size}) {
    if (size > 400) large.add(photo.id);
    return super.image(photo, size: size);
  }
}
