import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:twinko/core/grouper.dart';
import 'package:twinko/core/photo.dart';
import 'package:twinko/core/review_session.dart';
import 'package:twinko/engine/session_store.dart';
import 'package:twinko/sources/folder_source.dart';

/// Builds a unit vector near [base] (noise ~ [jitter]).
List<double> _vec(int dim, int base, double jitter, math.Random r) {
  final v = List<double>.generate(dim, (k) => (k % 7 == base % 7 ? 1.0 : 0.0) + (k == base ? 2.0 : 0.0) + r.nextDouble() * jitter);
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
    final vs = [a, [...a], _vec(64, 3, 0.6, r)];
    final g = groupPhotos(_input(vs, [-1, -1, -1]), params);
    expect(g.single.members..sort(), [0, 1]);
    expect(g.single.kind, EdgeKind.lookalike);
  });

  test('GPS far apart vetoes a burst', () {
    final vs = [_vec(64, 3, 0.4, r), _vec(64, 3, 0.4, r)];
    final g = groupPhotos(_input(vs, [0, 1000], lat: [10.0, 11.0]), const GroupingParams(weakSim: 0.5, strongSim: 0.999));
    expect(g, isEmpty);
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

  test('review session records, undoes and counts what left', () {
    final s = ReviewSession(groups());
    expect(s.dropping({'a'}).map((x) => x.id), ['b']);
    s.record({'a'}, {'b'});
    expect((s.index, s.bytesFreed), (1, 20));
    // Only 'd' actually reached the trash.
    s.record({'c'}, {'d'});
    expect((s.isDone, s.bytesFreed, s.photosDeleted), (true, 60, 2));
    expect(s.undo().deleted, {'d'});
    s.record({}, {'c', 'd', 'e'}); // delete all
    expect(s.bytesFreed, 140);
  });

  test('saved progress reloads after every decision', () async {
    final dir = await Directory.systemTemp.createTemp('twinko_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = SessionStore(dir, 'folder:/photos');
    final s = ReviewSession(groups());
    await store.start(s);
    s.record({'a'}, {'b'});
    await store.saveProgress(s);

    final back = (await store.load())!;
    expect(back.index, 1);
    expect(back.current.photos.map((x) => x.id), ['c', 'd', 'e']);
    expect(back.decisions.single.deleted, {'b'});
    expect(await SessionStore(dir, 'folder:/other').load(), isNull);
    await store.clear();
    expect(await store.load(), isNull);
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
}
