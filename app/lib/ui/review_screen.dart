import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import '../engine/reviewer.dart';
import '../engine/scan_job.dart';
import '../engine/scanner.dart';
import '../engine/session_store.dart';
import '../sources/gallery_source.dart';
import '../sources/photo_source.dart';
import 'brand.dart';
import 'format.dart';
import 'photo_viewer.dart';
import 'place_text.dart';
import 'done_view.dart';
import 'groups_view.dart';
import 'keep_bar.dart';
import 'keys.dart';

enum ReviewMode { one, several }

/// One group at a time: pick what to keep.  Each choice marks the rest and
/// is saved, so leaving (or a crash) loses nothing; marked photos go to the
/// trash together when the review ends or is left for later, so the system
/// asks once.  With a running [scan], groups keep arriving meanwhile.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.session, required this.source, required this.store, this.scan});

  final ReviewSession session;
  final PhotoSource source;
  final SessionStore store;
  final ScanJob? scan;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  ReviewSession get s => widget.session;
  late final _reviewer = Reviewer(s, widget.source, widget.store);

  ReviewMode _mode = ReviewMode.one;

  /// A reviewed group shows what was kept, all selected, to un-keep from.
  ReviewMode get _shownMode => s.index != null && s.isReviewed(s.index!) ? ReviewMode.several : _mode;
  Set<String> _keep = {};

  /// Photo just tapped in "Keep one" mode, shown kept until it is applied.
  String? _picked;

  String? _lastTap;
  Timer? _tapWindow;
  bool _forward = true;

  /// Moving photos to or from the trash; input is ignored meanwhile.
  bool _busy = false;

  /// Goes up when photos were changed, so the grid loads them again.
  int _edits = 0;

  /// The group the selection was last set up for.
  int? _onScreen;

  /// The end of the review already tried to empty the marked photos once.
  bool _flushTried = false;

  /// The photo the keyboard acts on, and whether its ring shows: keys turn
  /// it on, a mouse press turns it off.
  int _cursor = 0;
  bool _keyboard = false;
  final _shift = LoneShift();

  /// Columns of the grid as last laid out, for the up and down arrows.
  int _cols = 1;

  @override
  void initState() {
    super.initState();
    _resetSelection();
    widget.scan?.addListener(_onScan);
    SharedPreferences.getInstance().then((p) {
      final m = ReviewMode.values.asNameMap()[p.getString('reviewMode')];
      if (m != null && mounted) setState(() => _mode = m);
    });
  }

  @override
  void dispose() {
    widget.scan?.removeListener(_onScan);
    super.dispose();
  }

  /// The scan found more groups, or ended.
  void _onScan() {
    if (!mounted) return;
    setState(() {
      if (s.index != _onScreen && !_busy) {
        _forward = true;
        _resetSelection();
      }
    });
    _maybeFinish();
  }

  void _resetSelection() {
    _picked = null;
    final i = _onScreen = s.index;
    if (i == null) {
      _keep = {};
    } else {
      final g = s.current;
      final d = s.decisionFor(i);
      // A reviewed group starts as it was decided, to change until its
      // photos leave.
      _keep = d != null
          ? {
              for (final p in g.photos)
                if (d.keep.contains(p.id)) p.id,
            }
          : g.photos.isEmpty
          ? {}
          : {g.photos[g.suggested].id};
      _cursor = g.photos.isEmpty ? 0 : g.suggested;
    }
  }

  /// Space, F, Shift and the arrows; each also shows the keyboard ring.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    final i = s.index;
    if (i == null || _busy) return KeyEventResult.ignored;
    final photos = s.current.photos;
    if (_shift.complete(e)) {
      setState(() => _keyboard = true);
      if (!s.isReviewed(i)) _setMode(_mode == ReviewMode.one ? ReviewMode.several : ReviewMode.one);
      return KeyEventResult.handled;
    }
    if (photos.isEmpty || (e is! KeyDownEvent && e is! KeyRepeatEvent)) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isControlPressed) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final step = switch (k) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp => -_cols,
      LogicalKeyboardKey.arrowDown => _cols,
      _ => null,
    };
    final cursor = _cursor.clamp(0, photos.length - 1);
    if (step != null) {
      setState(() {
        // The first press only shows where the ring is.
        if (_keyboard) _cursor = (cursor + step).clamp(0, photos.length - 1);
        _keyboard = true;
      });
    } else if (e is KeyDownEvent && k == LogicalKeyboardKey.space) {
      setState(() {
        _keyboard = true;
        _cursor = cursor;
      });
      _select(photos[cursor]);
    } else if (e is KeyDownEvent && k == LogicalKeyboardKey.keyF) {
      setState(() {
        _keyboard = true;
        _cursor = cursor;
      });
      _open(cursor);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _setMode(ReviewMode m) {
    setState(() => _mode = m);
    SharedPreferences.getInstance().then((p) => p.setString('reviewMode', m.name));
  }

  void _say(String text, {SnackBarAction? action}) {
    final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final wide = MediaQuery.sizeOf(context).width > 600;
    m.showSnackBar(SnackBar(content: Text(text), action: action, width: wide ? 400 : null));
  }

  Future<void> _save() async {
    try {
      await _reviewer.save();
    } catch (e) {
      if (mounted) _say('Could not save progress: $e');
    }
  }

  /// Records the current group as keeping [keep], the rest marked for the
  /// trash, and moves on.
  Future<void> _commit(Set<String> keep) async {
    final i = s.index;
    if (_busy || i == null) return;
    final marked = s.current.photos.where((p) => !keep.contains(p.id)).length;
    _reviewer.decide(i, keep);
    _flushTried = false;
    setState(() {
      _forward = true;
      _resetSelection();
    });
    unawaited(_save());
    if (keep.isEmpty && marked > 0 && s.index != null) {
      // On the done screen its own undo button would sit under the snackbar.
      _say(
        '${formatCount(marked, 'photo')} marked for the ${widget.source.trashName}.',
        action: SnackBarAction(label: 'Undo', onPressed: _undo),
      );
    }
    _maybeFinish();
  }

  /// Moves every marked photo to the trash in one request.  True when none
  /// is left marked.
  Future<bool> _flush() async {
    if (s.pending.isEmpty) return true;
    setState(() => _busy = true);
    await _offerSkipPrompts();
    final r = await _reviewer.flush();
    await _save();
    if (!mounted) return s.pending.isEmpty;
    setState(() => _busy = false);
    final trash = widget.source.trashName;
    if (r.failed) {
      _say(
        r.error == null
            ? 'Nothing was moved to the $trash. The photos stay marked.'
            : 'Could not move photos to the $trash: ${r.error}',
      );
    } else if (r.gone.length < r.asked) {
      _say('${formatCount(r.asked - r.gone.length, 'photo')} could not be moved to the $trash.');
    }
    return s.pending.isEmpty;
  }

  /// Once every group is reviewed and the scan is over, empties the marked
  /// photos, once: a refusal is not asked again until something changes.
  void _maybeFinish() {
    if (s.index != null || !s.complete || _busy || _flushTried || s.pending.isEmpty) return;
    _flushTried = true;
    _flush();
  }

  /// Android asks before every trip to the trash unless TwinKO may manage
  /// media.  Before the first one, offer to turn that on, once; if the user
  /// goes to Settings, wait for them to come back before trashing.
  Future<void> _offerSkipPrompts() async {
    if (!Platform.isAndroid || widget.source is! GallerySource) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('offeredSkipPrompts') ?? false) return;
    if (!await GallerySource.canOfferSkipPrompts() || await GallerySource.canSkipPrompts()) return;
    await prefs.setBool('offeredSkipPrompts', true);
    if (!mounted) return;
    final allow = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) {
        final theme = Theme.of(c);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Trash without a prompt each time?', style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                Text(
                  'Android asks before an app moves photos to the trash. '
                  'Turn on "Allow media management" for TwinKO and it stops asking. '
                  'Trashed photos still stay in the trash for 30 days.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => Navigator.of(c).pop(true),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  child: const Text('Open settings'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(c).pop(false),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: const Text('Not now'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (allow != true) return;
    final back = Completer<void>();
    final listener = AppLifecycleListener(onResume: () => back.isCompleted ? null : back.complete());
    try {
      if (await GallerySource.askToSkipPrompts()) {
        await back.future.timeout(const Duration(minutes: 5), onTimeout: () {});
      }
    } finally {
      listener.dispose();
    }
  }

  void _keepAll() => _commit({for (final p in s.current.photos) p.id});

  void _deleteAll() => _commit({});

  /// Reopens the previous group, bringing its photos back from the trash.
  Future<void> _undo() async {
    if (_busy || !s.canUndo) return;
    setState(() => _busy = true);
    final r = await _reviewer.undo();
    if (!mounted) return;
    if (r == null) {
      setState(() => _busy = false);
      _say('Could not bring the photos back. They are still in the ${widget.source.trashName}.');
      return;
    }
    final d = r.decision;
    _flushTried = false;
    await _save();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _forward = false;
      _resetSelection();
      final kept = {
        for (final p in s.current.photos)
          if (d.keep.contains(p.id)) p.id,
      };
      if (kept.isNotEmpty) _keep = kept;
    });
    if (r.missing > 0) {
      _say('${formatCount(r.missing, 'photo')} stayed in the ${widget.source.trashName}.');
    }
  }

  /// Acts on the first tap at once; a second tap on the same photo within the
  /// double-tap window takes the first back and opens the viewer instead.
  void _tap(Photo p) {
    _cursor = s.current.photos.indexOf(p);
    final again = _lastTap == p.id;
    _tapWindow?.cancel();
    _lastTap = again ? null : p.id;
    if (!again) {
      _tapWindow = Timer(kDoubleTapTimeout, () => _lastTap = null);
      return _select(p, hold: kDoubleTapTimeout);
    }
    if (_busy) return;
    setState(() {
      if (_shownMode == ReviewMode.one) {
        _picked = null; // cancels the pending commit
      } else if (!_keep.remove(p.id)) {
        _keep.add(p.id);
      }
    });
    _open(s.current.photos.indexOf(p));
  }

  /// [hold] keeps a "Keep one" pick on screen before it is applied.
  void _select(Photo p, {Duration? hold}) {
    if (_busy || _picked != null) return;
    if (_shownMode == ReviewMode.one) {
      HapticFeedback.selectionClick();
      setState(() => _picked = p.id);
      final delay =
          hold ?? (MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 180));
      Timer(delay, () {
        if (mounted && _picked == p.id) _commit({p.id});
      });
    } else {
      HapticFeedback.selectionClick();
      setState(() {
        if (!_keep.remove(p.id)) _keep.add(p.id);
      });
    }
  }

  void _unselect(Photo p) {
    if (_busy || _shownMode != ReviewMode.several || !_keep.contains(p.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _keep.remove(p.id));
  }

  /// Saves the photos turned in full screen.  Refused, they show as before.
  Future<void> _saveTurns(Map<String, int> turns) async {
    final photos = {
      for (final p in s.current.photos)
        if (turns.containsKey(p.id)) p: turns[p.id]!,
    };
    setState(() => _busy = true);
    var saved = <String>{};
    try {
      saved = await widget.source.rotate(photos);
      for (final MapEntry(key: p, value: n) in photos.entries) {
        if (!saved.contains(p.id)) continue;
        if (n.isEven) continue;
        final w = p.width;
        p.width = p.height;
        p.height = w;
      }
    } catch (_) {
      // Said below, like a refusal.
    }
    // Pictures already decoded still show the old way up.
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    // Their new sizes; a scan still running writes the groups itself.
    if (saved.isNotEmpty && s.complete) {
      try {
        await widget.store.saveGroups(s);
      } catch (_) {
        // Only the sizes shown next time are behind.
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _edits++;
    });
    if (saved.length < photos.length) _say('${formatCount(photos.length - saved.length, 'rotation')} not saved.');
  }

  /// Full screen from photo [index].  Moving to another group from there
  /// (keep, Enter, Ctrl+Z) reopens it on that group, so full screen stays on.
  Future<void> _open(int index) async {
    var at = index;
    var first = true;
    while (mounted && !_busy && s.index != null && s.current.photos.isNotEmpty) {
      if (!mounted) return;
      final result = await Navigator.of(context).push<ViewerResult>(
        PageRouteBuilder(
          opaque: true,
          transitionDuration: first ? const Duration(milliseconds: 220) : Duration.zero,
          pageBuilder: (_, _, _) => PhotoViewer(
            group: s.current,
            source: widget.source,
            initial: at.clamp(0, s.current.photos.length - 1),
            keepOne: _shownMode == ReviewMode.one,
            kept: _keep,
            canSwitchMode: !s.isReviewed(s.index!),
            canUndo: s.canUndo,
          ),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        ),
      );
      first = false;
      if (result == null || !mounted) return;
      if (result.turns.isNotEmpty) await _saveTurns(result.turns);
      if (!mounted) return;
      if (result.keepOnly != null) {
        await _commit({result.keepOnly!});
      } else {
        final mode = result.keepOne == null ? null : (result.keepOne! ? ReviewMode.one : ReviewMode.several);
        if (mode != null && mode != _mode && s.index != null && !s.isReviewed(s.index!)) _setMode(mode);
        setState(() {
          if (result.kept != null) _keep = result.kept!;
          if (result.index != null) _cursor = result.index!;
        });
        if (result.next) {
          await _commit(_keep);
        } else if (result.undo) {
          await _undo();
        } else {
          return; // closed: back to the grid
        }
      }
      at = _cursor;
    }
  }

  /// Shows every group; the one picked is reviewed next.
  Future<void> _browse() async {
    if (_busy) return;
    final before = s.index;
    final i = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => GroupsView(session: s, source: widget.source, store: widget.store, scan: widget.scan),
      ),
    );
    if (!mounted) return;
    _flushTried = false;
    // Groups may have been decided there, the current one included.
    if (i == null && s.index == before) {
      setState(() {});
    } else {
      setState(() {
        if (i != null) s.index = i;
        _forward = before == null || s.index == null || s.index! > before;
        _resetSelection();
      });
      await _save();
    }
    _maybeFinish();
  }

  /// Back home, for later: what is marked goes to the trash first.  If the
  /// system prompt is refused, it stays marked and the home screen says so.
  Future<void> _leave() async {
    if (_busy) return;
    await _flush();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving by the back gesture or button goes by [_leave] too.
    return PopScope(
      canPop: !_busy && s.pending.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: _content(context),
    );
  }

  Widget _content(BuildContext context) {
    final i = s.index;
    final scan = widget.scan;
    if (i == null && !s.complete) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(LogicalKeyboardKey.keyG): _browse,
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: Focus(
          autofocus: true,
          child: _WaitingView(
            reviewed: s.reviewed,
            progress: scan?.progress,
            busy: _busy,
            onBrowse: _browse,
            onLeave: _leave,
            onUndo: s.canUndo ? _undo : null,
          ),
        ),
      );
    }
    if (i == null) {
      return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo},
        child: Focus(
          autofocus: true,
          child: DoneView(
            session: s,
            source: widget.source,
            busy: _busy,
            onUndo: s.canUndo ? _undo : null,
            onBrowse: _browse,
            onFlush: _flush,
            onDone: _leave,
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final g = s.current;
    final reviewed = s.isReviewed(i);
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final n = math.min(9, g.photos.length);

    final progress = scan?.progress;
    return CallbackShortcuts(
      bindings: {
        for (var i = 0; i < n; i++) ...{
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i)): () => _select(g.photos[i]),
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), shift: true): () =>
              _unselect(g.photos[i]),
        },
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (_shownMode == ReviewMode.several && _keep.isNotEmpty) _commit(_keep);
        },
        const SingleActivator(LogicalKeyboardKey.keyA): _keepAll,
        const SingleActivator(LogicalKeyboardKey.delete): _deleteAll,
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            _setMode(_mode == ReviewMode.one ? ReviewMode.several : ReviewMode.one),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(LogicalKeyboardKey.backspace): _undo,
        const SingleActivator(LogicalKeyboardKey.keyG): _browse,
        const SingleActivator(LogicalKeyboardKey.escape): _leave,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: Listener(
          // Any mouse or touch press hands control back to the pointer.
          onPointerDown: (_) {
            _shift.cancel();
            if (_keyboard) setState(() => _keyboard = false);
          },
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: false,
              title: Tooltip(
                message: 'All groups',
                child: Material(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: _busy ? null : _browse,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 16, 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.grid_view_rounded, size: 22, color: theme.colorScheme.onSecondaryContainer),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                // More are coming while the scan runs.
                                '${i + 1} of ${s.groups.length}${s.complete ? '' : '+'}',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                              if (progress != null || s.bytesDropped > 0)
                                Text(
                                  progress != null
                                      ? 'Still scanning${progress.fraction == null ? '' : ' · ${(progress.fraction! * 100).floor()}%'}'
                                      : s.pending.isEmpty
                                      ? '${formatBytes(s.bytesDropped)} freed'
                                      : '${formatBytes(s.bytesDropped)} to free',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSecondaryContainer.withValues(alpha: 0.75),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              titleSpacing: 8,
              actions: [
                IconButton(
                  icon: const Icon(Icons.undo),
                  tooltip: 'Undo',
                  onPressed: s.canUndo && !_busy ? _undo : null,
                ),
                TextButton(onPressed: _busy ? null : _leave, child: const Text('Continue later')),
                const SizedBox(width: 8),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: _busy
                    ? const LinearProgressIndicator(minHeight: 2)
                    // The scan, quietly, while it runs.
                    : progress != null
                    ? LinearProgressIndicator(
                        minHeight: 2,
                        value: progress.fraction,
                        color: Tones.edge,
                        backgroundColor: Colors.transparent,
                      )
                    : const SizedBox(height: 2),
              ),
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<ReviewMode>(
                      segments: const [
                        ButtonSegment(
                          value: ReviewMode.one,
                          icon: Icon(Icons.touch_app_outlined),
                          label: Text('Keep one'),
                        ),
                        ButtonSegment(
                          value: ReviewMode.several,
                          icon: Icon(Icons.done_all),
                          label: Text('Keep several'),
                        ),
                      ],
                      showSelectedIcon: false,
                      selected: {_shownMode},
                      onSelectionChanged: reviewed ? null : (v) => _setMode(v.single),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        PlaceText(
                          group: s.groups[i],
                          source: widget.source,
                          leading: groupTime(s.groups[i]),
                          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                          textAlign: TextAlign.center,
                        ),
                        Text(
                          reviewed
                              ? 'Reviewed · ${s.droppedIn(i)} for the ${widget.source.trashName}'
                              : 'Double-tap a photo to see it full screen',
                          style: theme.textTheme.bodySmall?.copyWith(color: muted),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: _busy,
                      child: AnimatedSwitcher(
                        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 280),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) {
                          final incoming = child.key == ValueKey(s.index);
                          final dx = (incoming == _forward) ? 0.08 : -0.08;
                          return FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(anim),
                              child: child,
                            ),
                          );
                        },
                        child: g.photos.isEmpty
                            ? Center(
                                key: ValueKey(s.index),
                                child: Text(
                                  'Every photo of this group is in the ${widget.source.trashName}.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyLarge?.copyWith(color: muted),
                                ),
                              )
                            : _GroupGrid(
                                key: ValueKey(s.index),
                                group: g,
                                source: widget.source,
                                edits: _edits,
                                mode: _shownMode,
                                keep: _keep,
                                picked: _picked,
                                onSelect: _tap,
                                onUnselect: _unselect,
                                onOpen: _open,
                                cursor: _keyboard ? _cursor : null,
                                onColumns: (c) => _cols = c,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Here rather than in the body, so snackbars float above the buttons.
            bottomNavigationBar: SafeArea(
              top: false,
              child: _BottomBar(
                mode: _shownMode,
                keepCount: _keep.length,
                total: g.photos.length,
                busy: _busy || g.photos.isEmpty,
                onKeepAll: _keepAll,
                onDeleteAll: _deleteAll,
                onNext: _keep.isEmpty ? null : () => _commit(_keep),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Delete all beside the keep button.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.mode,
    required this.keepCount,
    required this.total,
    required this.busy,
    required this.onKeepAll,
    required this.onDeleteAll,
    required this.onNext,
  });

  final ReviewMode mode;
  final int keepCount, total;
  final bool busy;
  final VoidCallback onKeepAll, onDeleteAll;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return KeepBar(
      keepOne: mode == ReviewMode.one,
      keepCount: keepCount,
      total: total,
      busy: busy,
      onKeepAll: onKeepAll,
      onNext: onNext,
      leading: OutlinedButton.icon(
        onPressed: busy ? null : onDeleteAll,
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.error,
          side: BorderSide(color: scheme.error.withValues(alpha: busy ? 0.3 : 0.6)),
          minimumSize: const Size.fromHeight(KeepBar.height),
          shape: KeepBar.shape,
        ),
        icon: const Icon(Icons.delete_outline),
        label: const Text('Delete all', maxLines: 1),
      ),
    );
  }
}

/// Lays out a group's photos as large as the space allows.
class _GroupGrid extends StatelessWidget {
  const _GroupGrid({
    super.key,
    required this.group,
    required this.source,
    required this.edits,
    required this.mode,
    required this.keep,
    required this.picked,
    required this.onSelect,
    required this.onUnselect,
    required this.onOpen,
    required this.cursor,
    required this.onColumns,
  });

  final PhotoGroup group;
  final PhotoSource source;

  /// Tiles load their photo again when this changes.
  final int edits;
  final ReviewMode mode;
  final Set<String> keep;
  final String? picked;
  final void Function(Photo) onSelect, onUnselect;
  final void Function(int) onOpen;

  /// The photo with the keyboard ring, if the keyboard is in use.
  final int? cursor;
  final ValueChanged<int> onColumns;

  static const _gap = 8.0, _pad = 16.0, _minTile = 120.0;

  @override
  Widget build(BuildContext context) {
    final photos = group.photos;
    final aspects = [
      for (final p in photos)
        if (p.width > 0 && p.height > 0) p.width / p.height,
    ]..sort();
    final aspect = (aspects.isEmpty ? 0.75 : aspects[aspects.length ~/ 2]).clamp(0.5, 2.0);
    final dpr = MediaQuery.of(context).devicePixelRatio;

    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth - 2 * _pad, h = c.maxHeight - _gap;
        // Pick the column count that gives the biggest tiles while fitting.
        var best = (cols: 1, tw: 0.0, th: 0.0);
        for (var cols = 1; cols <= photos.length; cols++) {
          final rows = (photos.length / cols).ceil();
          var tw = (w - _gap * (cols - 1)) / cols;
          var th = tw / aspect;
          final maxTh = (h - _gap * (rows - 1)) / rows;
          if (th > maxTh) {
            th = maxTh;
            tw = th * aspect;
          }
          if (tw * th > best.tw * best.th) best = (cols: cols, tw: tw, th: th);
        }
        final scrolls = best.tw < _minTile;
        final cols = scrolls ? math.max(2, (w / (_minTile + _gap)).floor()) : best.cols;
        final tw = scrolls ? (w - _gap * (cols - 1)) / cols : best.tw;
        final th = scrolls ? tw / aspect : best.th;
        final cache = (math.max(tw, th) * dpr).round();
        onColumns(cols);

        final tiles = [
          for (var i = 0; i < photos.length; i++)
            SizedBox(
              width: tw,
              height: th,
              child: _PhotoTile(
                key: ValueKey(edits),
                photo: photos[i],
                index: i,
                count: photos.length,
                image: source.image(photos[i], size: cache),
                suggested: i == group.suggested,
                state: _stateOf(photos[i]),
                focused: cursor == i,
                showKeyHint: MediaQuery.of(context).size.width > 700 && i < 9,
                onTap: () => onSelect(photos[i]),
                onUnselect: mode == ReviewMode.several ? () => onUnselect(photos[i]) : null,
                onOpen: () => onOpen(i),
              ),
            ),
        ];
        final wrap = Wrap(spacing: _gap, runSpacing: _gap, alignment: WrapAlignment.center, children: tiles);
        return scrolls
            ? SingleChildScrollView(padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, _gap), child: wrap)
            : Padding(
                padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, _gap),
                child: Center(child: wrap),
              );
      },
    );
  }

  _TileState _stateOf(Photo p) {
    if (picked != null) return p.id == picked ? _TileState.kept : _TileState.dropped;
    if (mode == ReviewMode.one) return _TileState.neutral;
    return keep.contains(p.id) ? _TileState.kept : _TileState.dropped;
  }
}

enum _TileState { neutral, kept, dropped }

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({
    super.key,
    required this.photo,
    required this.index,
    required this.count,
    required this.image,
    required this.suggested,
    required this.state,
    required this.focused,
    required this.showKeyHint,
    required this.onTap,
    required this.onUnselect,
    required this.onOpen,
  });

  final Photo photo;
  final int index, count;
  final ImageProvider image;
  final bool suggested;
  final _TileState state;
  final bool focused;
  final bool showKeyHint;
  final VoidCallback onTap, onOpen;
  final VoidCallback? onUnselect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final dur = reduceMotion ? Duration.zero : const Duration(milliseconds: 200);
    final dropped = state == _TileState.dropped, kept = state == _TileState.kept;
    final status = switch (state) {
      _TileState.kept => 'kept',
      _TileState.dropped => 'will be deleted',
      _TileState.neutral => suggested ? 'suggested' : '',
    };

    return Semantics(
      button: true,
      label: 'Photo ${index + 1} of $count, ${formatBytes(photo.bytes)}${status.isEmpty ? '' : ', $status'}',
      onTapHint: state == _TileState.kept && onUnselect != null ? 'do not keep' : 'keep',
      onLongPressHint: onUnselect == null ? null : 'do not keep',
      child: AnimatedScale(
        scale: dropped ? 0.94 : 1,
        duration: dur,
        curve: Curves.easeOutCubic,
        // No opacity or filter on the photo itself: every candidate stays
        // fully visible so they can be compared; size and outline show state.
        child: _FocusRing(
          on: focused,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: scheme.surfaceContainerHighest),
                Image(
                  image: image,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  frameBuilder: (_, child, frame, sync) =>
                      sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: dur, child: child),
                  errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onTap,
                    onLongPress: onUnselect,
                    onSecondaryTap: onUnselect,
                    // A short, faint ripple: the outline already shows the change.
                    splashFactory: InkRipple.splashFactory,
                    splashColor: Colors.white.withValues(alpha: 0.06),
                    highlightColor: Colors.transparent,
                    hoverColor: Colors.white.withValues(alpha: 0.04),
                  ),
                ),
                // A decoration absorbs hits, which would make kept tiles deaf.
                if (kept)
                  IgnorePointer(
                    child: AnimatedContainer(
                      duration: dur,
                      decoration: BoxDecoration(
                        border: Border.all(color: scheme.primary, width: 3),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: IgnorePointer(
                    child: _Mark(state: state, selecting: onUnselect != null),
                  ),
                ),
                if (suggested && state == _TileState.neutral)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: IgnorePointer(
                      child: _Pill(icon: Icons.star_rounded, text: 'Best'),
                    ),
                  ),
                if (showKeyHint && state == _TileState.neutral)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: IgnorePointer(child: _Pill(text: '${index + 1}')),
                  ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: IconButton(
                    onPressed: onOpen,
                    tooltip: 'View larger',
                    icon: const Icon(
                      Icons.open_in_full,
                      size: 18,
                      color: Colors.white,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 1))],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The keyboard cursor: a ring just outside the photo.
class _FocusRing extends StatelessWidget {
  const _FocusRing({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    fit: StackFit.expand,
    children: [
      child,
      if (on)
        Positioned(
          left: -5,
          top: -5,
          right: -5,
          bottom: -5,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Tones.edge, width: 2.5),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Kept: a check.  Not kept: an empty ring while choosing several (a photo
/// left out is not deleted yet), a trash can while a "Keep one" tap applies.
class _Mark extends StatelessWidget {
  const _Mark({required this.state, required this.selecting});
  final _TileState state;
  final bool selecting;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSwitcher(
      duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 160),
      transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
      child: switch (state) {
        _TileState.kept => Container(
          key: const ValueKey('kept'),
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
          child: Icon(Icons.check_rounded, size: 22, color: scheme.onPrimary),
        ),
        _TileState.dropped when selecting => Container(
          key: const ValueKey('unselected'),
          width: 28,
          height: 28,
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: Colors.black26,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
        _TileState.dropped => Container(
          key: const ValueKey('dropped'),
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.black45,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white70, width: 1.5),
          ),
          child: const Icon(Icons.delete_outline, size: 18, color: Colors.white),
        ),
        _TileState.neutral => const SizedBox(key: ValueKey('none'), width: 32, height: 32),
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({this.icon, required this.text});
  final IconData? icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: Colors.white), const SizedBox(width: 3)],
          Text(
            text,
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

/// Every group found so far is reviewed, and the scan is still looking.
/// The next group it finds takes this screen's place.
class _WaitingView extends StatelessWidget {
  const _WaitingView({
    required this.reviewed,
    required this.progress,
    required this.busy,
    required this.onBrowse,
    required this.onLeave,
    required this.onUndo,
  });

  final int reviewed;
  final ScanProgress? progress;
  final bool busy;
  final VoidCallback onBrowse, onLeave;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('All caught up'),
        actions: [
          IconButton(icon: const Icon(Icons.undo), tooltip: 'Undo', onPressed: busy ? null : onUndo),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: busy ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Still looking', style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  Text(
                    'You have reviewed all ${formatCount(reviewed, 'group')} found so far. '
                    'The next one opens here as soon as the scan finds it.',
                    style: muted,
                  ),
                  const SizedBox(height: 24),
                  _DevelopingStrip(progress: progress),
                  const Spacer(),
                  OutlinedButton.icon(
                    onPressed: busy ? null : onBrowse,
                    icon: const Icon(Icons.grid_view_rounded),
                    label: const Text('All groups'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: busy ? null : onLeave,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    child: const Text('Continue later'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The scan at work, drawn as the home screen's contact strip before any
/// photo is on it: four unexposed frames that a loupe's light passes over in
/// turn, numbered with the photos being read, with the stage and how far it
/// got printed on the edge.  Still under reduced motion.
class _DevelopingStrip extends StatefulWidget {
  const _DevelopingStrip({required this.progress});

  final ScanProgress? progress;

  @override
  State<_DevelopingStrip> createState() => _DevelopingStripState();
}

class _DevelopingStripState extends State<_DevelopingStrip> with SingleTickerProviderStateMixin {
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  static const _frames = 4;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _light.stop();
      _light.value = 0;
    } else if (!_light.isAnimating) {
      _light.repeat();
    }
  }

  @override
  void dispose() {
    _light.dispose();
    super.dispose();
  }

  /// How lit frame [i] is at time [t]: the light reaches each frame in turn,
  /// then rests off the strip before the next pass.
  static double _lit(double t, int i) {
    final d = ((t - 0.12 - 0.18 * i) / 0.2).abs();
    return d >= 1 ? 0 : Curves.easeInOut.transform(1 - d);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.progress;
    final edge = mono(11, color: Tones.edge);
    final counting = p != null && p.total > 0;
    final stage = p == null ? 'Finishing' : p.stage;
    final percent = p?.fraction == null ? '' : '${(p!.fraction! * 100).floor()}%';

    return Semantics(
      liveRegion: true,
      label: counting ? '$stage, ${formatNumber(p.done)} of ${formatCount(p.total, 'photo')}' : stage,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          decoration: BoxDecoration(color: Tones.strip, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (var i = 0; i < _frames; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      // The photos under the loupe: frame numbers follow the count.
                      child: Text(
                        counting && p.done + i < p.total ? (p.done + i + 1).toString().padLeft(4, '0') : '',
                        style: edge,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < _frames; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: AspectRatio(
                        aspectRatio: 3 / 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Tones.blankFrame, borderRadius: BorderRadius.circular(4)),
                          child: AnimatedBuilder(
                            animation: _light,
                            builder: (_, _) => Opacity(
                              opacity: 0.14 * _lit(_light.value, i),
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: Tones.paper, borderRadius: BorderRadius.circular(4)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      counting ? '$stage · ${formatNumber(p.done)} of ${formatNumber(p.total)}' : stage,
                      style: edge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(percent, style: edge),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
