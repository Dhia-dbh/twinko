import 'photo.dart';

/// What the user chose for one group at one time.  Photos not kept go to the
/// trash at once, so [deleted] holds the ids that actually left this time
/// (possibly fewer than asked for, e.g. when the system prompt was refused).
class Decision {
  Decision(this.group, this.keep, this.deleted, this.freedBytes);

  final int group;
  final Set<String> keep;
  final Set<String> deleted;
  final int freedBytes;
}

/// The user's decisions, with undo.  Groups can be reviewed in any order and
/// reviewed again: [decisions] is the history, newest last, and a group's
/// latest decision is its outcome.
class ReviewSession {
  ReviewSession(this.groups, [List<Decision>? decisions, int? at]) : decisions = decisions ?? [] {
    for (final d in this.decisions) {
      _latest[d.group] = d;
    }
    index = at != null && at >= 0 && at < groups.length && needsReview(at) ? at : _nextOpen(-1);
  }

  final List<PhotoGroup> groups;
  final List<Decision> decisions;
  final _latest = <int, Decision>{};

  /// The group on screen; null once every group is reviewed.
  int? index;

  Decision? decisionFor(int i) => _latest[i];
  bool isReviewed(int i) => _latest.containsKey(i);

  /// Unreviewed and still a group: photos deleted elsewhere can leave one.
  bool needsReview(int i) => !isReviewed(i) && groups[i].photos.length >= 2;

  int get reviewed => _latest.length;
  int get remaining => [for (var i = 0; i < groups.length; i++) if (needsReview(i)) i].length;
  bool get isDone => remaining == 0;
  bool get canUndo => decisions.isNotEmpty;

  /// What group [i] shows: everything until reviewed, then what was kept.
  PhotoGroup shown(int i) {
    final g = groups[i], d = _latest[i];
    return d == null ? g : PhotoGroup([for (final p in g.photos) if (d.keep.contains(p.id)) p], g.reason);
  }

  PhotoGroup get current => shown(index!);

  /// Photos of the current group that keeping [keep] would delete.
  List<Photo> dropping(Set<String> keep) => [
        for (final p in current.photos)
          if (!keep.contains(p.id)) p,
      ];

  /// Records the outcome of [group] (default: the current one).  Deciding
  /// the current group moves on to the next that needs review, wrapping
  /// around to earlier ones skipped.
  void record(Set<String> keep, Set<String> deleted, {int? group}) {
    final i = group ?? index!;
    // Reviewing a group again without deleting anything changes nothing.
    if (!(isReviewed(i) && deleted.isEmpty)) {
      final freed = groups[i].photos.where((p) => deleted.contains(p.id)).fold(0, (s, p) => s + p.bytes);
      final d = Decision(i, Set.of(keep), Set.of(deleted), freed);
      decisions.add(d);
      _latest[i] = d;
    }
    if (i == index) index = _nextOpen(i);
  }

  /// Takes back the latest decision and, with [reopen] (or when nothing is
  /// on screen), shows its group again; the caller should restore its
  /// [Decision.deleted] photos.
  Decision undo({bool reopen = true}) {
    final d = decisions.removeLast();
    final before = decisions.lastWhere((x) => x.group == d.group, orElse: () => d);
    if (identical(before, d)) {
      _latest.remove(d.group);
    } else {
      _latest[d.group] = before;
    }
    if (reopen || index == null) index = d.group;
    return d;
  }

  /// Moves off the group on screen if it stopped being one (its photos were
  /// deleted elsewhere), or onto one if none is.
  void settle() {
    final i = index;
    if (i == null ? !isDone : !isReviewed(i) && !needsReview(i)) index = _nextOpen(i ?? -1);
  }

  int? _nextOpen(int after) {
    for (var k = 1; k <= groups.length; k++) {
      final i = (after + k) % groups.length;
      if (needsReview(i)) return i;
    }
    return null;
  }

  int get bytesFreed => decisions.fold(0, (s, d) => s + d.freedBytes);
  int get photosDeleted => decisions.fold(0, (s, d) => s + d.deleted.length);

  /// How many of group [i]'s photos went to the trash, over every review.
  int trashedIn(int i) => decisions.where((d) => d.group == i).fold(0, (s, d) => s + d.deleted.length);

  /// Groups that lost at least one photo to the trash.
  int get groupsTrimmed => {for (final d in decisions) if (d.deleted.isNotEmpty) d.group}.length;
}
