import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show ImageProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:twinko/core/grouper.dart';
import 'package:twinko/core/photo.dart';
import 'package:twinko/core/review_session.dart';
import 'package:twinko/engine/places.dart';
import 'package:twinko/engine/reviewer.dart';
import 'package:twinko/engine/session_store.dart';
import 'package:twinko/sources/folder_source.dart';
import 'package:twinko/sources/photo_source.dart';

/// Records each trip to the trash.
class _TrashSource extends PhotoSource {
  final requests = <List<String>>[];
  final trash = <String>{}, elsewhere = <String>{};
  bool refuse = false;

  @override
  String get title => 'fake';
  @override
  String get key => 'fake';
  @override
  String get trashName => 'trash';
  @override
  Future<List<Photo>> list({void Function(int found)? onProgress}) async => [];
  @override
  Future<Uint8List?> analysisBytes(Photo photo) async => null;
  @override
  ImageProvider image(Photo photo, {required int size}) => throw UnimplementedError();
  @override
  Future<Set<String>> delete(List<Photo> photos) async {
    requests.add([for (final p in photos) p.id]);
    if (refuse) return {};
    return {for (final p in photos) p.id}..forEach(trash.add);
  }

  @override
  Future<Set<String>> restore(List<Photo> photos) async => {
    for (final p in photos)
      if (trash.remove(p.id)) p.id,
  };
  @override
  Future<List<Photo>> present(List<Photo> photos) async => [
    for (final p in photos)
      if (!trash.contains(p.id) && !elsewhere.contains(p.id)) p,
  ];
}

/// Builds a unit vector near [base] (noise ~ [jitter]).
List<double> _vec(int dim, int base, double jitter, math.Random r) {
  final v = List<double>.generate(
    dim,
    (k) => (k % 7 == base % 7 ? 1.0 : 0.0) + (k == base ? 2.0 : 0.0) + r.nextDouble() * jitter,
  );
  final n = math.sqrt(v.fold(0.0, (s, x) => s + x * x));
  return [for (final x in v) x / n];
}

GroupingInput _input(List<List<double>> vs, List<int> timeMs, {List<double>? lat}) {
  final dim = vs.first.length;
  return GroupingInput(
    dim: dim,
    embeddings: Float32List.fromList([for (final v in vs) ...v]),
    dhash: Int64List.fromList([for (var i = 0; i < vs.length; i++) i * 0x0F0F0F0F0F0F0F1 ^ (i << 32)]),
    timeMs: Int64List.fromList(timeMs),
    lat: Float64List.fromList(lat ?? List.filled(vs.length, double.nan)),
    lon: Float64List.fromList(lat == null ? List.filled(vs.length, double.nan) : List.filled(vs.length, 10.0)),
  );
}

void main() {
  const params = GroupingParams(weakSim: 0.7, strongSim: 0.95);
  final r = math.Random(1);

  test('groups a burst and leaves an unrelated photo alone', () {
    final vs = [_vec(64, 3, 0.2, r), _vec(64, 3, 0.2, r), _vec(64, 3, 0.2, r), _vec(64, 40, 0.2, r)];
    final g = groupPhotos(_input(vs, [0, 2000, 4000, 6000]), params);
    expect(g, hasLength(1));
    expect(g.single.members..sort(), [0, 1, 2]);
    expect(g.single.kind, EdgeKind.burst);
  });

  test('grouping runs on another isolate while the caller holds unsendable state', () async {
    final pending = Completer<void>(); // like the scanner's UI callbacks: cannot cross isolates
    final vs = [_vec(64, 3, 0.2, r), _vec(64, 3, 0.2, r), _vec(64, 40, 0.2, r)];
    final g = await groupPhotosInBackground(_input(vs, [0, 2000, 4000]), params);
    pending.complete();
    expect(g.single.members..sort(), [0, 1]);
  });

  test('without timestamps only strong look-alikes group', () {
    final a = _vec(64, 3, 0.05, r);
    final vs = [
      a,
      [...a],
      _vec(64, 3, 0.6, r),
    ];
    final g = groupPhotos(_input(vs, [-1, -1, -1]), params);
    expect(g.single.members..sort(), [0, 1]);
    expect(g.single.kind, EdgeKind.lookalike);
  });

  test('GPS far apart vetoes a burst', () {
    final vs = [_vec(64, 3, 0.4, r), _vec(64, 3, 0.4, r)];
    final g = groupPhotos(
      _input(vs, [0, 1000], lat: [10.0, 11.0]),
      const GroupingParams(weakSim: 0.5, strongSim: 0.999),
    );
    expect(g, isEmpty);
  });

  test('groups settle once the scan has moved a burst window past them', () {
    // Newest first, as a scan adds them: a burst at 500 s, one at 10 s.
    final vs = [_vec(64, 3, 0.2, r), _vec(64, 3, 0.2, r), _vec(64, 20, 0.2, r), _vec(64, 20, 0.2, r)];
    final input = _input(vs, [500000, 498000, 10000, 8000]);
    GroupingInput part(int from, int to) => GroupingInput(
      dim: 64,
      embeddings: Float32List.sublistView(input.embeddings, from * 64, to * 64),
      dhash: Int64List.sublistView(input.dhash, from, to),
      timeMs: Int64List.sublistView(input.timeMs, from, to),
      lat: Float64List.sublistView(input.lat, from, to),
      lon: Float64List.sublistView(input.lon, from, to),
    );
    final g = IncrementalGrouper(64, params);
    g.add(part(0, 2));
    expect(g.settle(498000), isEmpty); // an older photo could still join
    g.add(part(2, 3));
    expect(g.settle(10000).single.members..sort(), [0, 1]);
    g.add(part(3, 4));
    expect(g.current().single.members..sort(), [2, 3]); // settled groups are gone
    expect(g.finish().single.members..sort(), [2, 3]);
    expect(g.finish(), isEmpty);
  });

  test('adding photos a few at a time groups them as all at once does', () {
    final vs = [for (var i = 0; i < 60; i++) _vec(64, i % 9, 0.3, r)];
    final times = [for (var i = 0; i < 60; i++) 1000000 - i * 20000];
    final input = _input(vs, times);
    Set<String> key(List<GroupResult> gs) => {for (final g in gs) (g.members..sort()).join(',')};
    final batch = key(groupPhotos(input, params));
    for (final exhaustive in [true, false]) {
      final g = IncrementalGrouper(64, params, exhaustive: exhaustive);
      for (var from = 0; from < 60; from += 7) {
        final to = math.min(from + 7, 60);
        g.add(
          GroupingInput(
            dim: 64,
            embeddings: Float32List.fromList(input.embeddings.sublist(from * 64, to * 64)),
            dhash: Int64List.fromList(input.dhash.sublist(from, to)),
            timeMs: Int64List.fromList(input.timeMs.sublist(from, to)),
            lat: Float64List.fromList(input.lat.sublist(from, to)),
            lon: Float64List.fromList(input.lon.sublist(from, to)),
          ),
        );
      }
      expect(key(g.finish()), batch, reason: exhaustive ? 'exhaustive' : 'LSH');
    }
  });

  test('the grouping worker answers on its own isolate', () async {
    final vs = [_vec(64, 3, 0.2, r), _vec(64, 3, 0.2, r), _vec(64, 40, 0.2, r)];
    final w = await GroupingWorker.spawn(64, params, exhaustive: true);
    addTearDown(w.close);
    expect(await w.step(_input(vs, [400000, 398000, 0]), 0), hasLength(1));
    expect(await w.finish(), isEmpty);
  });

  test('LSH path finds duplicates in a large set', () {
    final vs = [for (var i = 0; i < 6100; i++) _vec(32, i % 32, 3.0, r)];
    vs[5000] = [...vs[10]];
    final g = groupPhotos(_input(vs, List.filled(vs.length, -1)), const GroupingParams(weakSim: 0.9, strongSim: 0.999));
    expect(g.any((x) => x.members.contains(10) && x.members.contains(5000)), isTrue);
  });

  Photo p(String id, int b) => Photo(id: id, name: id, bytes: b, modified: DateTime(2026));
  List<PhotoGroup> groups() => [
    PhotoGroup([p('a', 10), p('b', 20)], GroupReason.burst),
    PhotoGroup([p('c', 30), p('d', 40), p('e', 50)], GroupReason.copy),
  ];

  test('review session marks, undoes and counts what is to leave', () {
    final s = ReviewSession(groups());
    s.record({'a'});
    expect((s.index, s.bytesDropped, s.bytesFreed), (1, 20, 0)); // only marked
    expect(s.pending.map((x) => x.id), ['b']);
    s.record({'c'});
    expect((s.isDone, s.index, s.bytesDropped), (true, null, 110));
    expect(s.undo().dropped, {'d', 'e'});
    expect(s.index, 1);
    s.record({}); // delete all
    expect((s.bytesDropped, s.pending.length, s.groupsTrimmed), (140, 4, 2));
  });

  test('groups can be skipped, revisited and changed until their photos leave', () {
    final s = ReviewSession([
      ...groups(),
      PhotoGroup([p('f', 1), p('g', 2)], GroupReason.burst),
    ]);
    s.index = 1; // skip the first group
    s.record({'c', 'd'});
    expect(s.index, 2);
    s.record({'f'});
    expect(s.index, 0); // wraps back to the skipped one

    s.index = 1; // a reviewed group still shows what it marked, to change
    expect(s.current.photos.map((x) => x.id), ['c', 'd', 'e']);
    expect(s.kept(1).photos.map((x) => x.id), ['c', 'd']);
    s.record({'c', 'd'}); // nothing changed: no history entry
    expect((s.decisions.length, s.index), (2, 0));

    s.index = 1;
    s.record({'c', 'e'}); // 'e' is kept after all, 'd' leaves instead
    expect((s.droppedIn(1), s.groupsTrimmed), (1, 2));
    expect(s.pending.map((x) => x.id).toSet(), {'d', 'g'});
    s.undo(); // back to the first review of group 1
    expect(s.index, 1);
    expect(s.decisionFor(1)!.keep, {'c', 'd'});
    s.undo(); // undo goes by when decisions were made: group 2 was next
    expect((s.index, s.isReviewed(2), s.remaining), (2, false, 2));
  });

  test('a group marked from the list leaves the current group alone', () {
    final s = ReviewSession(groups());
    s.record({}, group: 1);
    expect((s.index, s.isReviewed(1), s.remaining), (0, true, 1));
    s.undo(reopen: false);
    expect((s.index, s.isReviewed(1)), (0, false));
  });

  test('marked photos go to the trash in one request, and undo brings them back', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final s = ReviewSession(groups());
    final source = _TrashSource();
    final r = Reviewer(s, source, SessionStore(dir, 'fake'));
    r.decide(0, {'a'});
    r.decide(1, {'c'});
    expect(source.requests, isEmpty); // nothing leaves while reviewing
    // Photo 'e' was deleted elsewhere meanwhile.
    source.elsewhere.add('e');

    final t = await r.flush();
    expect(source.requests, [
      ['b', 'd'],
    ]); // one prompt for every group
    expect(t.asked, 2);
    expect(t.gone, {'b', 'd'});
    expect(s.pending, isEmpty);
    expect((s.photosTrashed, s.bytesFreed), (3, 110));
    expect((await r.flush()).asked, 0);

    final u = (await r.undo())!;
    expect(u.restored, {'d'});
    expect(u.missing, 1); // 'e' is not in the trash to restore
    expect(s.isReviewed(1), isFalse);
    expect(s.current.photos.map((x) => x.id), ['c', 'd']);
  });

  test('a refused trash request keeps the photos marked', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final s = ReviewSession(groups());
    final source = _TrashSource()..refuse = true;
    final r = Reviewer(s, source, SessionStore(dir, 'fake'))..decide(0, {'a'});
    expect((await r.flush()).failed, isTrue);
    expect(s.pending.map((x) => x.id), ['b']);
    expect((await r.undo())!.restored, isEmpty); // nothing to bring back: just unmarked
    expect(s.pending, isEmpty);
  });

  test('groups added by a running scan join the review', () {
    final s = ReviewSession([], complete: false);
    expect((s.index, s.isDone), (null, false));
    s.addGroups([groups().first]);
    expect(s.index, 0);
    s.record({'a'});
    expect((s.index, s.isDone), (null, false)); // caught up, more to come
    s.addGroups([groups().last]);
    expect(s.index, 1);
    s.record({'c'});
    s.complete = true;
    expect(s.isDone, isTrue);
  });

  test('place names come from the nearest town, offline', () {
    final places = Places.parse('=TN\tTunisia\n=DE\tGermany\nMonastir\tTN\t35.78\t10.83\nMunich\tDE\t48.14\t11.58\n');
    expect(places.near(35.76, 10.81), 'Monastir, Tunisia');
    expect(places.near(48.0, 11.5), 'Munich, Germany');
    expect(places.near(40.0, 5.0), 'Tunisia'); // far from any town: the country of the nearest
  });

  test('saves from before skipping existed still load', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = SessionStore(dir, 'folder:/photos');
    await store.start(ReviewSession(groups()));
    final progress = dir.listSync().whereType<File>().singleWhere((f) => f.path.endsWith('.progress.json'));
    progress.writeAsStringSync('{"savedAt":"x","decisions":[{"keep":["a"],"deleted":["b"],"freed":20}]}');
    final back = (await store.load())!;
    expect(back.decisionFor(0)!.dropped, {'b'});
    expect(back.trashed, {'b'}); // they went to the trash at once then
    expect(back.index, 1);
  });

  test('saved progress reloads after every decision', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = SessionStore(dir, 'folder:/photos');
    final s = ReviewSession(groups());
    await store.start(s);
    s.record({'a'});
    s.record({'c'});
    s.trashed.add('d');
    await store.saveProgress(s);

    var back = (await store.load())!;
    expect(back.index, null);
    expect(back.decisions.first.dropped, {'b'});
    expect(back.trashed, {'d'});
    expect(back.pending.map((x) => x.id).toSet(), {'b', 'e'});
    await store.clear();

    final skipped = ReviewSession(groups())..index = 1; // left after skipping ahead
    await store.start(skipped);
    back = (await store.load())!;
    expect(back.index, 1);
    expect(await SessionStore(dir, 'folder:/other').load(), isNull);
    await store.clear();
    expect(await store.load(), isNull);
  });

  test('a scan saves its groups as it goes, and how it was set up', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = SessionStore(dir, 'folder:/photos');
    final s = ReviewSession([], complete: false, settings: (tier: 'mobile', strictness: 0.5));
    await store.start(s);
    final found = groups();
    await store.saveGroups(s, [found.first]);
    s.addGroups([found.first]);
    s.record({'a'});
    await store.saveProgress(s);
    // The app dies after deciding a group whose save had not finished.
    s.addGroups([found.last]);
    s.record({'c'}, group: 1);
    await store.saveProgress(s);

    final back = (await store.load())!;
    expect((back.groups.length, back.complete, back.settings), (1, false, (tier: 'mobile', strictness: 0.5)));
    expect(back.decisions.single.dropped, {'b'}); // the decision on the lost group alone is dropped
  });

  test('folder source trashes and restores files', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_src');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/IMG_1.jpg')..writeAsBytesSync([1, 2, 3]);
    final src = FolderSource(dir.path);
    final ph = Photo(id: f.path, path: f.path, name: 'IMG_1.jpg', bytes: 3, modified: DateTime(2026));
    expect(await src.delete([ph]), {f.path});
    expect(f.existsSync(), isFalse);
    expect(await src.present([ph]), isEmpty);
    expect(await src.restore([ph]), {f.path});
    expect(f.readAsBytesSync(), [1, 2, 3]);
  }, skip: Platform.isLinux || Platform.isWindows ? false : 'desktop only');

  test('folder source splits into subfolders, each scanned on its own', () async {
    final root = Directory.systemTemp.createTempSync('twinko_albums');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final f in [
      'top.jpg',
      'DCIM/Camera/1.jpg',
      'DCIM/Camera/2.jpg',
      'DCIM/Camera/notes.txt',
      'Pictures/Screenshots/s.png',
      '.twinko_trash/DCIM/Camera/old.jpg',
    ]) {
      File('${root.path}/$f')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
    }
    final (albums, total) = await FolderSource.albums(root.path);
    expect(total, 4); // the fallback trash and other files left out
    expect(albums.first.name, 'DCIM/Camera');
    expect(
      {for (final a in albums) a.name: a.count},
      {'DCIM/Camera': 2, 'Pictures/Screenshots': 1, '${root.path.split('/').last} (top)': 1},
    );

    final camera = FolderSource(root.path, album: albums.first);
    expect([for (final p in await camera.list()) p.name]..sort(), ['1.jpg', '2.jpg']);
    final top = FolderSource(root.path, album: albums.firstWhere((a) => a.name.endsWith('(top)')));
    expect([for (final p in await top.list()) p.name], ['top.jpg']); // subfolders left out
    expect(camera.key, isNot(FolderSource(root.path).key)); // its own saved review
  });
}
