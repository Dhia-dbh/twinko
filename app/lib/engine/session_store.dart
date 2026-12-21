import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import 'trashed_thumbs.dart';

/// Saves a review after every decision so it survives quitting or a crash.
///
/// Per source, two JSON files: `<key>.groups.json` (rewritten whenever the
/// scan finds more groups, and once it ends) and `<key>.progress.json`
/// (rewritten after each decision).  Both are replaced atomically: write a
/// temp file, then rename over the old one.
class SessionStore {
  SessionStore(this.dir, this.sourceKey);

  final Directory dir;
  final String sourceKey;

  /// One write at a time per file, whichever store object asks.
  static final _queues = <String, Future<void>>{};

  static Future<SessionStore> open(String sourceKey) async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'sessions'));
    await dir.create(recursive: true);
    return SessionStore(dir, sourceKey);
  }

  String get _base => p.join(dir.path, sha1.convert(utf8.encode(sourceKey)).toString().substring(0, 16));
  File get _groups => File('$_base.groups.json');
  File get _progress => File('$_base.progress.json');

  /// Thumbnails of what the latest decisions trashed, for the home screen.
  TrashedThumbs get trashed => TrashedThumbs(Directory('$_base.trashed'));

  /// Starts saving a new review, replacing any earlier one for this source.
  Future<void> start(ReviewSession s) async {
    await trashed.clear();
    await saveGroups(s);
    await saveProgress(s);
  }

  /// Saves the groups of [s] followed by [adding], which a running scan is
  /// about to add: saved before anyone can decide on them.
  Future<void> saveGroups(ReviewSession s, [List<PhotoGroup> adding = const []]) => _write(_groups, {
    'version': 1,
    'source': sourceKey,
    'complete': s.complete,
    if (s.settings case final st?) 'scan': {'tier': st.tier, 'strictness': st.strictness},
    'groups': [
      for (final g in [...s.groups, ...adding])
        {
          'reason': g.reason.name,
          'photos': [for (final ph in g.photos) _photoToJson(ph)],
        },
    ],
  });

  Future<void> saveProgress(ReviewSession s) => _write(_progress, {
    'version': 2,
    'savedAt': DateTime.now().toIso8601String(),
    'current': s.index,
    'trashed': [...s.trashed],
    'decisions': [
      for (final d in s.decisions)
        {
          'group': d.group,
          'keep': [...d.keep],
          'dropped': [...d.dropped],
          'freed': d.freedBytes,
        },
    ],
  });

  /// The saved review for this source, or null when there is none.
  Future<ReviewSession?> load() async {
    try {
      if (!await _groups.exists()) return null;
      final g = jsonDecode(await _groups.readAsString()) as Map<String, dynamic>;
      if (g['version'] != 1 || g['source'] != sourceKey) return null;
      final groups = [
        for (final x in g['groups'] as List)
          PhotoGroup([
            for (final ph in x['photos'] as List) _photoFromJson(ph as Map<String, dynamic>),
          ], GroupReason.values.byName(x['reason'] as String)),
      ];
      final scan = g['scan'] as Map<String, dynamic>?;
      final decisions = <Decision>[];
      final trashed = <String>{};
      int? current;
      if (await _progress.exists()) {
        final pr = jsonDecode(await _progress.readAsString()) as Map<String, dynamic>;
        current = pr['current'] as int?;
        final legacy = pr['version'] == null; // trashed at once, each time
        if (!legacy) trashed.addAll((pr['trashed'] as List).cast<String>());
        final droppedSoFar = <int, Set<String>>{};
        for (final (i, d) in (pr['decisions'] as List).indexed) {
          final group = d['group'] as int? ?? i; // older saves decided groups in order
          // A decision on a group whose save did not make it: drop it alone.
          if (group < 0 || group >= groups.length) continue;
          final keep = {...(d['keep'] as List).cast<String>()};
          Set<String> dropped;
          if (legacy) {
            // Then a decision listed only what left that time, all trashed.
            final now = (d['deleted'] as List).cast<String>();
            trashed.addAll(now);
            dropped = droppedSoFar[group] = {...?droppedSoFar[group], ...now};
            dropped = {...dropped};
          } else {
            dropped = {...(d['dropped'] as List).cast<String>()};
          }
          final freed = groups[group].photos.where((p) => dropped.contains(p.id)).fold(0, (s, p) => s + p.bytes);
          decisions.add(Decision(group, keep, dropped, freed));
        }
      }
      return ReviewSession(
        groups,
        decisions: decisions,
        trashed: trashed,
        at: current,
        complete: g['complete'] as bool? ?? true,
        settings: scan == null
            ? null
            : (tier: scan['tier'] as String, strictness: (scan['strictness'] as num).toDouble()),
      );
    } catch (_) {
      return null; // unreadable save: treat as none
    }
  }

  Future<void> clear() async {
    for (final f in [_groups, _progress]) {
      await _queued(f, () async {
        if (await f.exists()) await f.delete();
      });
    }
    await trashed.clear();
  }

  Future<void> _write(File f, Object json) => _queued(f, () async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(f.path);
  });

  Future<void> _queued(File f, Future<void> Function() job) {
    final next = (_queues[f.path] ?? Future.value()).then((_) => job());
    _queues[f.path] = next.catchError((_) {});
    return next;
  }
}

Map<String, Object?> _photoToJson(Photo ph) => {
  'id': ph.id,
  'name': ph.name,
  'path': ph.path,
  'bytes': ph.bytes,
  'modified': ph.modified.millisecondsSinceEpoch,
  'takenAt': ph.takenAt?.millisecondsSinceEpoch,
  'timeReliable': ph.timeReliable,
  'lat': ph.lat,
  'lon': ph.lon,
  'width': ph.width,
  'height': ph.height,
};

Photo _photoFromJson(Map<String, dynamic> j) {
  DateTime? t(Object? ms) => ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);
  return Photo(
    id: j['id'] as String,
    name: j['name'] as String,
    path: j['path'] as String?,
    bytes: j['bytes'] as int,
    modified: t(j['modified'])!,
    takenAt: t(j['takenAt']),
    timeReliable: j['timeReliable'] as bool,
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
    width: j['width'] as int,
    height: j['height'] as int,
  );
}
