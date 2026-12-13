import '../core/review_session.dart';
import '../sources/photo_source.dart';
import 'session_store.dart';

/// How a trip to the trash went.
class TrashResult {
  const TrashResult(this.asked, this.gone, [this.error]);

  final int asked;
  final Set<String> gone;
  final Object? error;

  /// Nothing reached the trash although something was asked to; nothing
  /// was recorded.
  bool get failed => asked > 0 && gone.isEmpty;
}

/// Carries out review decisions on the photos themselves: to the trash and
/// back.  Callers save afterwards with [save].
class Reviewer {
  Reviewer(this.session, this.source, this.store);

  final ReviewSession session;
  final PhotoSource source;
  final SessionStore store;

  /// Trashes what group [group] shows outside [keep], then records it.
  Future<TrashResult> trash(int group, Set<String> keep) async {
    final drop = [
      for (final p in session.shown(group).photos)
        if (!keep.contains(p.id)) p,
    ];
    var gone = <String>{};
    Object? error;
    try {
      if (drop.isNotEmpty) gone = await source.delete(drop);
    } catch (e) {
      error = e;
    }
    final r = TrashResult(drop.length, gone, error);
    if (!r.failed) session.record(keep, gone, group: group);
    return r;
  }

  /// Takes back the latest decision, restoring its photos from the trash;
  /// with [reopen], its group is shown next.  Null when none came back
  /// (nothing changes then).
  Future<({Decision decision, Set<String> restored})?> undo({bool reopen = true}) async {
    final d = session.decisions.last;
    final g = session.groups[d.group];
    var restored = <String>{};
    if (d.deleted.isNotEmpty) {
      try {
        restored = await source.restore([
          for (final p in g.photos)
            if (d.deleted.contains(p.id)) p,
        ]);
      } catch (_) {}
      if (restored.isEmpty) return null;
    }
    session.undo(reopen: reopen);
    // Photos that did not come back can no longer be shown.
    g.photos.removeWhere((p) => d.deleted.contains(p.id) && !restored.contains(p.id));
    return (decision: d, restored: restored);
  }

  Future<void> save() => store.saveProgress(session);
}
