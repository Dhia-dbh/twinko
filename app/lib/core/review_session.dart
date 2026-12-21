import 'photo.dart';

/// What the user chose for one group at one time.  [dropped] holds every
/// photo of the group that is to leave: marked for the trash first, and
/// moved there in one go later (see [ReviewSession.pending]).
class Decision {
  Decision(this.group, this.keep, this.dropped, this.freedBytes);

  final int group;
  final Set<String> keep;
  final Set<String> dropped;

  /// Size of [dropped].
  final int freedBytes;
}

/// How a scan was set up, so an interrupted one resumes the same way.
typedef ScanSettings = ({String tier, double strictness});

/// The user's decisions, with undo.  Groups can be reviewed in any order and
/// reviewed again: [decisions] is the history, newest last, and a group's
/// latest decision is its outcome.
///
/// Deciding a group only marks photos; [trashed] holds those that have
/// since reached the system trash, so the user is asked once for many groups.
/// While a scan is still running ([complete] false), [addGroups] appends the
/// groups it finds; group indices never change.
class ReviewSession {
  ReviewSession(
    this.groups, {
    List<Decision>? decisions,
    Set<String>? trashed,
    int? at,
    this.complete = true,
    this.settings,
  }) : decisions = decisions ?? [],
       trashed = trashed ?? {} {
    for (final d in this.decisions) {
      _latest[d.group] = d;
    }
    index = at != null && at >= 0 && at < groups.length && needsReview(at) ? at : _nextOpen(-1);
  }

  final List<PhotoGroup> groups;
  final List<Decision> decisions;
  final _latest = <int, Decision>{};

  /// Ids of photos already moved to the trash.
  final Set<String> trashed;

  /// False while the scan that makes the groups is still finding more.
  bool complete;
  final ScanSettings? settings;

  /// The group on screen; null when no group needs review (yet).
  int? index;

  Decision? decisionFor(int i) => _latest[i];
  bool isReviewed(int i) => _latest.containsKey(i);

  /// Unreviewed and still a group: photos deleted elsewhere can leave one.
  bool needsReview(int i) => !isReviewed(i) && groups[i].photos.where((p) => !trashed.contains(p.id)).length >= 2;

  int get reviewed => _latest.length;
  int get remaining => [
    for (var i = 0; i < groups.length; i++)
      if (needsReview(i)) i,
  ].length;

  /// Every group the scan will ever find has been reviewed.
  bool get isDone => complete && remaining == 0;
  bool get canUndo => decisions.isNotEmpty;

  /// Group [i]'s photos still on the device, marked ones included, so a
  /// reviewed group can be changed until its photos leave.
  PhotoGroup shown(int i) {
    final g = groups[i];
    return PhotoGroup([
      for (final p in g.photos)
        if (!trashed.contains(p.id)) p,
    ], g.reason);
  }

  /// What group [i] keeps: everything until reviewed.
  PhotoGroup kept(int i) {
    final d = _latest[i];
    final s = shown(i);
    return d == null
        ? s
        : PhotoGroup([
            for (final p in s.photos)
              if (d.keep.contains(p.id)) p,
          ], s.reason);
  }

  PhotoGroup get current => shown(index!);

  /// Records that group [group] (default: the current one) keeps [keep];
  /// the rest of it is marked for the trash.  Deciding the current group
  /// moves on to the next that needs review, wrapping around to earlier ones
  /// skipped.
  void record(Set<String> keep, {int? group}) {
    final i = group ?? index!;
    final g = groups[i];
    final dropped = {
      for (final p in g.photos)
        if (!keep.contains(p.id)) p.id,
    };
    final before = _latest[i];
    // Reviewing a group again without changing anything changes nothing.
    if (before == null || !_sameSet(before.dropped, dropped)) {
      final freed = g.photos.where((p) => dropped.contains(p.id)).fold(0, (s, p) => s + p.bytes);
      final d = Decision(
        i,
        {
          for (final p in g.photos)
            if (keep.contains(p.id)) p.id,
        },
        dropped,
        freed,
      );
      decisions.add(d);
      _latest[i] = d;
    }
    if (i == index) index = _nextOpen(i);
  }

  /// Takes back the latest decision and, with [reopen] (or when nothing is
  /// on screen), shows its group again.  The caller should bring back
  /// [restoreAfterUndo] from the trash first.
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

  /// Photos that undoing the latest decision would take out of the trash.
  Set<String> get restoreAfterUndo {
    final d = decisions.last;
    final before = decisions.reversed.skip(1).where((x) => x.group == d.group).firstOrNull;
    return {
      for (final id in d.dropped)
        if (trashed.contains(id) && !(before?.dropped.contains(id) ?? false)) id,
    };
  }

  /// Moves off the group on screen if it stopped being one (its photos were
  /// deleted elsewhere), or onto one if none is.
  void settle() {
    final i = index;
    if (i == null ? remaining > 0 : !isReviewed(i) && !needsReview(i)) index = _nextOpen(i ?? -1);
  }

  /// Appends groups a running scan found; if nothing was on screen, the
  /// first of them is.
  void addGroups(List<PhotoGroup> more) {
    groups.addAll(more);
    settle();
  }

  int? _nextOpen(int after) {
    for (var k = 1; k <= groups.length; k++) {
      final i = (after + k) % groups.length;
      if (needsReview(i)) return i;
    }
    return null;
  }

  /// Photos marked for the trash that are still on the device.
  List<Photo> get pending => [
    for (final d in _latest.values)
      for (final p in groups[d.group].photos)
        if (d.dropped.contains(p.id) && !trashed.contains(p.id)) p,
  ];

  int get pendingBytes => pending.fold(0, (s, p) => s + p.bytes);

  /// Photos of the review that are in the trash, and their size.
  Iterable<Photo> get _inTrash => groups.expand((g) => g.photos).where((p) => trashed.contains(p.id));
  int get bytesFreed => _inTrash.fold(0, (s, p) => s + p.bytes);
  int get photosTrashed => _inTrash.length;

  /// Everything the decisions so far will free, marked or already trashed.
  int get bytesDropped => _latest.values.fold(0, (s, d) => s + d.freedBytes);

  /// How many of group [i]'s photos are to leave.
  int droppedIn(int i) => _latest[i]?.dropped.length ?? 0;

  /// Groups that lose at least one photo.
  int get groupsTrimmed => _latest.values.where((d) => d.dropped.isNotEmpty).length;
}

bool _sameSet(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);
