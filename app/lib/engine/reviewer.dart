import 'dart:async';
import 'dart:typed_data';

import '../core/review_session.dart';
import '../sources/photo_source.dart';
import 'session_store.dart';

/// How a trip to the trash went.
class TrashResult {
  const TrashResult(this.asked, this.gone, [this.error]);

  final int asked;
  final Set<String> gone;
  final Object? error;

  /// Nothing reached the trash although something was asked to.
  bool get failed => asked > 0 && gone.isEmpty;
}

/// Carries out review decisions on the photos themselves.  Deciding a group
/// only marks its photos; [flush] then moves everything marked to the trash
/// in one request, so the system asks once (Android) however many groups
/// were reviewed.  Callers save afterwards with [save].
class Reviewer {
  Reviewer(this.session, this.source, this.store);

  final ReviewSession session;
  final PhotoSource source;
  final SessionStore store;

  /// Group [group] keeps [keep]; the rest of what it shows is marked.
  void decide(int group, Set<String> keep) => session.record(keep, group: group);

  /// Moves every marked photo to the trash at once.
  Future<TrashResult> flush() async {
    final marked = session.pending;
    if (marked.isEmpty) return const TrashResult(0, {});
    // Photos deleted elsewhere meanwhile have nothing left to move.
    Set<String> present;
    try {
      present = {for (final p in await source.present(marked)) p.id};
    } catch (_) {
      present = {for (final p in marked) p.id};
    }
    final drop = [
      for (final p in marked)
        if (present.contains(p.id)) p,
    ];
    session.trashed.addAll([
      for (final p in marked)
        if (!present.contains(p.id)) p.id,
    ]);

    // The home screen shows the latest choices with what they trashed: read
    // those photos while the files still exist, for thumbnails.
    final recent = {for (final d in session.decisions.reversed.take(3)) d.group};
    final groupOf = <String, int>{
      for (final g in recent)
        for (final p in session.groups[g].photos) p.id: g,
    };
    final thumbed = [
      for (final p in drop)
        if (groupOf.containsKey(p.id)) p,
    ];
    final encoded = await Future.wait([
      for (final p in thumbed) source.analysisBytes(p).then<Uint8List?>((b) => b, onError: (_) => null),
    ]);

    var gone = <String>{};
    Object? error;
    try {
      if (drop.isNotEmpty) gone = await source.delete(drop);
    } catch (e) {
      error = e;
    }
    session.trashed.addAll(gone);
    if (gone.isNotEmpty) {
      final byGroup = <int, Map<String, Uint8List>>{for (final g in recent) g: {}};
      for (final (k, p) in thumbed.indexed) {
        if (gone.contains(p.id) && encoded[k] != null) byGroup[groupOf[p.id]!]![p.id] = encoded[k]!;
      }
      unawaited(
        () async {
          for (final MapEntry(key: g, value: thumbs) in byGroup.entries) {
            await store.trashed.store(g, thumbs, recent);
          }
        }().catchError((_) {}),
      );
    }
    return TrashResult(drop.length, gone, error);
  }

  /// Takes back the latest decision, bringing back from the trash what it
  /// sent there (marked photos simply stay); with [reopen], its group is
  /// shown next.  Null when photos had to come back and none did (nothing
  /// changes then).
  Future<({Decision decision, Set<String> restored, int missing})?> undo({bool reopen = true}) async {
    final back = session.restoreAfterUndo;
    var restored = <String>{};
    if (back.isNotEmpty) {
      final g = session.groups[session.decisions.last.group];
      try {
        restored = await source.restore([
          for (final p in g.photos)
            if (back.contains(p.id)) p,
        ]);
      } catch (_) {}
      if (restored.isEmpty) return null;
      session.trashed.removeAll(restored);
    }
    final d = session.undo(reopen: reopen);
    return (decision: d, restored: restored, missing: back.length - restored.length);
  }

  Future<void> save() => store.saveProgress(session);
}
