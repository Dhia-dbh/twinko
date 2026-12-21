import 'package:flutter/foundation.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import '../sources/photo_source.dart';
import '../ui/format.dart';
import 'background.dart';
import 'embedder.dart';
import 'scanner.dart';
import 'session_store.dart';

/// A scan feeding a review while it runs.  Groups are saved, then added to
/// [session], as the scanner hands them out, so the review can start early
/// and an interrupted scan resumes from what was saved: photos already
/// grouped are skipped and analysed ones come from the feature cache.
class ScanJob extends ChangeNotifier {
  ScanJob({required this.source, required this.spec, required this.session, required this.store});

  final PhotoSource source;
  final ModelSpec spec;
  final ReviewSession session;
  final SessionStore store;

  /// What the scan is doing; null once it stopped.
  ScanProgress? progress = const ScanProgress('Starting');

  /// How it ended, once it has.
  bool cancelled = false;
  Object? error;
  int scanned = 0, unreadable = 0;

  Scanner? _scanner;

  bool get running => progress != null;

  /// Photos grouped so far in this run.
  int analysed = 0;

  /// Review starts once this many groups are found...
  static const startAfter = 5;

  /// ...or, on a library with few look-alikes, once this many photos are
  /// grouped and there is at least one.
  static const startAfterPhotos = 200;

  /// Enough to review while the scan carries on, or the scan is over and
  /// found something.
  bool get ready =>
      session.remaining > 0 &&
      (session.complete || session.groups.length >= startAfter || analysed >= startAfterPhotos);

  void cancel() {
    _scanner?.cancel();
    if (_scanner == null) cancelled = true;
  }

  void _report(ScanProgress p) {
    progress = p;
    if (p.stage == Scanner.grouping) analysed = p.done;
    BackgroundWork.update(p.stage, p.done, p.total);
    notifyListeners();
  }

  Future<void> run() async {
    // Android would freeze the app soon after it leaves the screen; this
    // keeps the scan going, with its progress in a notification.
    await BackgroundWork.start(source.title);
    String? done;
    try {
      if (!await spec.isAvailable()) {
        _report(const ScanProgress('Downloading model'));
        await spec.download((f) => _report(ScanProgress('Downloading model', (f * 100).round(), 100)));
      }
      if (cancelled) throw ScanCancelled();
      final scanner = _scanner = Scanner(
        source,
        spec,
        strictness: session.settings?.strictness ?? 0,
        skip: {
          for (final g in session.groups)
            for (final p in g.photos) p.id,
        },
      );
      final r = await scanner.run(_report, onGroups: _add);
      scanned = r.scanned;
      unreadable = r.unreadable;
      session.complete = true;
      await store.saveGroups(session);
      done = session.groups.isEmpty
          ? 'No look-alikes among ${formatCount(scanned, 'photo')}.'
          : '${formatCount(session.groups.length, 'group')} of look-alikes to review.';
    } on ScanCancelled {
      cancelled = true;
    } catch (e) {
      error = e;
      done = 'The scan stopped.';
    } finally {
      _scanner = null;
      progress = null;
      await BackgroundWork.stop(doneText: done);
      notifyListeners();
    }
  }

  Future<void> _add(List<PhotoGroup> groups) async {
    // Saved first: a decision on a group must never outlive it.
    await store.saveGroups(session, groups);
    session.addGroups(groups);
    notifyListeners();
  }
}
