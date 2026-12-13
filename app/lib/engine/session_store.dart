import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/photo.dart';
import '../core/review_session.dart';

/// Saves a review after every decision so it survives quitting or a crash.
///
/// Per source, two JSON files: `<key>.groups.json` (written once per scan)
/// and `<key>.progress.json` (rewritten after each decision).  Both are
/// replaced atomically: write a temp file, then rename over the old one.
class SessionStore {
  SessionStore(this.dir, this.sourceKey);

  final Directory dir;
  final String sourceKey;

  static Future<SessionStore> open(String sourceKey) async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'sessions'));
    await dir.create(recursive: true);
    return SessionStore(dir, sourceKey);
  }

  String get _base => p.join(dir.path, sha1.convert(utf8.encode(sourceKey)).toString().substring(0, 16));
  File get _groups => File('$_base.groups.json');
  File get _progress => File('$_base.progress.json');

  /// Starts saving a new review, replacing any earlier one for this source.
  Future<void> start(ReviewSession s) async {
    await _write(_groups, {
      'version': 1,
      'source': sourceKey,
      'groups': [
        for (final g in s.groups) {'reason': g.reason.name, 'photos': [for (final ph in g.photos) _photoToJson(ph)]},
      ],
    });
    await saveProgress(s);
  }

  Future<void> saveProgress(ReviewSession s) => _write(_progress, {
        'savedAt': DateTime.now().toIso8601String(),
        'current': s.index,
        'decisions': [
          for (final d in s.decisions)
            {'group': d.group, 'keep': [...d.keep], 'deleted': [...d.deleted], 'freed': d.freedBytes},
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
          PhotoGroup(
            [for (final ph in x['photos'] as List) _photoFromJson(ph as Map<String, dynamic>)],
            GroupReason.values.byName(x['reason'] as String),
          ),
      ];
      final decisions = <Decision>[];
      int? current;
      if (await _progress.exists()) {
        final pr = jsonDecode(await _progress.readAsString()) as Map<String, dynamic>;
        current = pr['current'] as int?;
        for (final (i, d) in (pr['decisions'] as List).indexed) {
          decisions.add(Decision(
            d['group'] as int? ?? i, // older saves decided groups in order
            {...(d['keep'] as List).cast<String>()},
            {...(d['deleted'] as List).cast<String>()},
            d['freed'] as int,
          ));
        }
      }
      if (decisions.any((d) => d.group < 0 || d.group >= groups.length)) return null;
      return ReviewSession(groups, decisions, current);
    } catch (_) {
      return null; // unreadable save: treat as none
    }
  }

  Future<void> clear() async {
    for (final f in [_groups, _progress]) {
      if (await f.exists()) await f.delete();
    }
  }

  Future<void> _write(File f, Object json) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(f.path);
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
