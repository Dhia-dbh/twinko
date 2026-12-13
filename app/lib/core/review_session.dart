import 'photo.dart';

/// What the user chose for one group.  Photos not kept go to the trash at
/// once, so [deleted] holds the ids that actually left (possibly fewer than
/// asked for, e.g. when the system prompt was refused).
class Decision {
  Decision(this.keep, this.deleted, this.freedBytes);

  final Set<String> keep;
  final Set<String> deleted;
  final int freedBytes;
}

/// The user's decisions, one group at a time, with undo.  Groups are decided
/// in order, so the decision for group i is `decisions[i]`.
class ReviewSession {
  ReviewSession(this.groups, [List<Decision>? decisions]) : decisions = decisions ?? [];

  final List<PhotoGroup> groups;
  final List<Decision> decisions;

  int get index => decisions.length;
  bool get isDone => index >= groups.length;
  bool get canUndo => decisions.isNotEmpty;
  PhotoGroup get current => groups[index];
  int get remaining => groups.length - index;

  /// Photos of the current group that keeping [keep] would delete.
  List<Photo> dropping(Set<String> keep) => [
        for (final p in current.photos)
          if (!keep.contains(p.id)) p,
      ];

  /// Records the current group's outcome and moves on.
  void record(Set<String> keep, Set<String> deleted) {
    final freed = current.photos.where((p) => deleted.contains(p.id)).fold(0, (s, p) => s + p.bytes);
    decisions.add(Decision(Set.of(keep), Set.of(deleted), freed));
  }

  /// Steps back to the previous group and returns its decision, whose
  /// [Decision.deleted] photos the caller should restore.
  Decision undo() => decisions.removeLast();

  int get bytesFreed => decisions.fold(0, (s, d) => s + d.freedBytes);
  int get photosDeleted => decisions.fold(0, (s, d) => s + d.deleted.length);
}
