import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/photo.dart';
import '../core/review_session.dart';
import '../engine/session_store.dart';
import '../sources/photo_source.dart';
import 'format.dart';
import 'photo_viewer.dart';
import 'done_view.dart';

enum ReviewMode { one, several }

/// One group at a time: pick what to keep.  Each choice sends the rest to
/// the trash at once and is saved, so leaving (or a crash) loses nothing.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.session, required this.source, required this.store});

  final ReviewSession session;
  final PhotoSource source;
  final SessionStore store;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  ReviewSession get s => widget.session;

  ReviewMode _mode = ReviewMode.one;
  Set<String> _keep = {};

  /// Photo just tapped in "Keep one" mode, shown kept until it is applied.
  String? _picked;
  bool _forward = true;

  /// Moving photos to or from the trash; input is ignored meanwhile.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _resetSelection();
    SharedPreferences.getInstance().then((p) {
      final m = ReviewMode.values.asNameMap()[p.getString('reviewMode')];
      if (m != null && mounted) setState(() => _mode = m);
    });
  }

  void _resetSelection() {
    _picked = null;
    _keep = s.isDone ? {} : {s.current.photos[s.current.suggested].id};
  }

  void _setMode(ReviewMode m) {
    setState(() => _mode = m);
    SharedPreferences.getInstance().then((p) => p.setString('reviewMode', m.name));
  }

  void _say(String text, {SnackBarAction? action}) {
    final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _save() async {
    try {
      await widget.store.saveProgress(s);
    } catch (e) {
      if (mounted) _say('Could not save progress: $e');
    }
  }

  /// Trashes the current group's photos outside [keep], records it, moves on.
  Future<void> _commit(Set<String> keep) async {
    if (_busy || s.isDone) return;
    final drop = s.dropping(keep);
    setState(() => _busy = true);
    var gone = <String>{};
    Object? error;
    try {
      if (drop.isNotEmpty) gone = await widget.source.delete(drop);
    } catch (e) {
      error = e;
    }
    if (!mounted) return;
    if (drop.isNotEmpty && gone.isEmpty) {
      setState(() {
        _busy = false;
        _picked = null;
      });
      _say(error == null ? 'Nothing was moved to the ${widget.source.trashName}.' : 'Could not delete: $error');
      return;
    }
    s.record(keep, gone);
    await _save();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _forward = true;
      _resetSelection();
    });
    if (gone.length < drop.length) {
      _say('${formatCount(drop.length - gone.length, 'photo')} could not be moved to the ${widget.source.trashName}.');
    } else if (keep.isEmpty && !s.isDone) {
      // On the done screen its own undo button would sit under the snackbar.
      _say('${formatCount(gone.length, 'photo')} moved to the ${widget.source.trashName}.',
          action: SnackBarAction(label: 'Undo', onPressed: _undo));
    }
  }

  void _keepAll() => _commit({for (final p in s.current.photos) p.id});

  void _deleteAll() => _commit({});

  /// Reopens the previous group, bringing its photos back from the trash.
  Future<void> _undo() async {
    if (_busy || !s.canUndo) return;
    final d = s.decisions.last;
    final g = s.groups[s.index - 1];
    setState(() => _busy = true);
    var restored = <String>{};
    if (d.deleted.isNotEmpty) {
      try {
        restored = await widget.source.restore([for (final p in g.photos) if (d.deleted.contains(p.id)) p]);
      } catch (_) {}
      if (!mounted) return;
      if (restored.isEmpty) {
        setState(() => _busy = false);
        _say('Could not bring the photos back. They are still in the ${widget.source.trashName}.');
        return;
      }
    }
    s.undo();
    // Photos that did not come back can no longer be shown.
    final shown = (await widget.source.present(g.photos)).toSet();
    g.photos.retainWhere(shown.contains);
    await _save();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _forward = false;
      _resetSelection();
      final kept = {for (final p in g.photos) if (d.keep.contains(p.id)) p.id};
      if (kept.isNotEmpty) _keep = kept;
    });
    if (restored.length < d.deleted.length) {
      _say('${formatCount(d.deleted.length - restored.length, 'photo')} stayed in the ${widget.source.trashName}.');
    }
  }

  void _select(Photo p) {
    if (_busy || _picked != null) return;
    if (_mode == ReviewMode.one) {
      HapticFeedback.selectionClick();
      setState(() => _picked = p.id);
      final delay = MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 180);
      Timer(delay, () {
        if (mounted && _picked == p.id) _commit({p.id});
      });
    } else if (!_keep.contains(p.id)) {
      HapticFeedback.selectionClick();
      setState(() => _keep.add(p.id));
    }
  }

  void _unselect(Photo p) {
    if (_busy || _mode != ReviewMode.several || !_keep.contains(p.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _keep.remove(p.id));
  }

  Future<void> _open(int index) async {
    if (_busy) return;
    final result = await Navigator.of(context).push<ViewerResult>(PageRouteBuilder(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => PhotoViewer(
        group: s.current,
        source: widget.source,
        initial: index,
        keepOne: _mode == ReviewMode.one,
        kept: _keep,
      ),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
    if (result == null || !mounted) return;
    if (result.keepOnly != null) {
      _commit({result.keepOnly!});
    } else if (result.kept != null) {
      setState(() => _keep = result.kept!);
    }
  }

  void _leave() {
    if (!_busy) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    if (s.isDone) {
      return DoneView(session: s, source: widget.source, busy: _busy, onUndo: s.canUndo ? _undo : null);
    }
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final g = s.current;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final n = math.min(9, g.photos.length);

    return PopScope(
      canPop: !_busy,
      child: CallbackShortcuts(
        bindings: {
          for (var i = 0; i < n; i++) ...{
            SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i)): () => _select(g.photos[i]),
            SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), shift: true): () =>
                _unselect(g.photos[i]),
          },
          const SingleActivator(LogicalKeyboardKey.enter): () {
            if (_mode == ReviewMode.several && _keep.isNotEmpty) _commit(_keep);
          },
          const SingleActivator(LogicalKeyboardKey.keyA): _keepAll,
          const SingleActivator(LogicalKeyboardKey.delete): _deleteAll,
          const SingleActivator(LogicalKeyboardKey.keyM): () =>
              _setMode(_mode == ReviewMode.one ? ReviewMode.several : ReviewMode.one),
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(LogicalKeyboardKey.backspace): _undo,
          const SingleActivator(LogicalKeyboardKey.escape): _leave,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: false,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${s.index + 1} of ${s.groups.length}'),
                  Text(
                    s.bytesFreed > 0 ? '${formatBytes(s.bytesFreed)} freed' : 'Nothing deleted yet',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
              actions: [
                IconButton(icon: const Icon(Icons.undo), tooltip: 'Undo', onPressed: s.canUndo && !_busy ? _undo : null),
                TextButton(onPressed: _busy ? null : _leave, child: const Text('Continue later')),
                const SizedBox(width: 8),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: _busy ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
              ),
            ),
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<ReviewMode>(
                      segments: const [
                        ButtonSegment(value: ReviewMode.one, icon: Icon(Icons.touch_app_outlined), label: Text('Keep one')),
                        ButtonSegment(value: ReviewMode.several, icon: Icon(Icons.done_all), label: Text('Keep several')),
                      ],
                      showSelectedIcon: false,
                      selected: {_mode},
                      onSelectionChanged: (v) => _setMode(v.single),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      children: [
                        Text(describeGroup(g), style: theme.textTheme.bodyMedium?.copyWith(color: muted), textAlign: TextAlign.center),
                        Text(
                          _mode == ReviewMode.one
                              ? 'Tap the photo to keep · double-tap to view'
                              : 'Tap to keep · long-press to un-keep · double-tap to view',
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
                        child: _GroupGrid(
                          key: ValueKey(s.index),
                          group: g,
                          source: widget.source,
                          mode: _mode,
                          keep: _keep,
                          picked: _picked,
                          onSelect: _select,
                          onUnselect: _unselect,
                          onOpen: _open,
                        ),
                      ),
                    ),
                  ),
                  _BottomBar(
                    mode: _mode,
                    keepCount: _keep.length,
                    busy: _busy,
                    onKeepAll: _keepAll,
                    onDeleteAll: _deleteAll,
                    onNext: _keep.isEmpty ? null : () => _commit(_keep),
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

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.mode,
    required this.keepCount,
    required this.busy,
    required this.onKeepAll,
    required this.onDeleteAll,
    required this.onNext,
  });

  final ReviewMode mode;
  final int keepCount;
  final bool busy;
  final VoidCallback onKeepAll, onDeleteAll;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 12),
      child: Row(
        children: [
          TextButton(onPressed: busy ? null : onKeepAll, child: const Text('Keep all')),
          TextButton(
            onPressed: busy ? null : onDeleteAll,
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            child: const Text('Delete all'),
          ),
          const Spacer(),
          if (mode == ReviewMode.several)
            FilledButton(
              onPressed: busy ? null : onNext,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              child: Text(keepCount == 0 ? 'Keep at least one' : 'Keep $keepCount · Next'),
            ),
        ],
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
    required this.mode,
    required this.keep,
    required this.picked,
    required this.onSelect,
    required this.onUnselect,
    required this.onOpen,
  });

  final PhotoGroup group;
  final PhotoSource source;
  final ReviewMode mode;
  final Set<String> keep;
  final String? picked;
  final void Function(Photo) onSelect, onUnselect;
  final void Function(int) onOpen;

  static const _gap = 8.0, _pad = 16.0, _minTile = 120.0;

  @override
  Widget build(BuildContext context) {
    final photos = group.photos;
    final aspects = [for (final p in photos) if (p.width > 0 && p.height > 0) p.width / p.height]..sort();
    final aspect = (aspects.isEmpty ? 0.75 : aspects[aspects.length ~/ 2]).clamp(0.5, 2.0);
    final dpr = MediaQuery.of(context).devicePixelRatio;

    return LayoutBuilder(builder: (context, c) {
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

      final tiles = [
        for (var i = 0; i < photos.length; i++)
          SizedBox(
            width: tw,
            height: th,
            child: _PhotoTile(
              photo: photos[i],
              index: i,
              count: photos.length,
              image: source.image(photos[i], size: cache),
              suggested: i == group.suggested,
              state: _stateOf(photos[i]),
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
    });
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
    required this.photo,
    required this.index,
    required this.count,
    required this.image,
    required this.suggested,
    required this.state,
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
      onTapHint: 'keep',
      onLongPressHint: onUnselect == null ? null : 'do not keep',
      child: AnimatedScale(
        scale: dropped ? 0.94 : 1,
        duration: dur,
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: dropped ? 0.4 : 1,
          duration: dur,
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
                  frameBuilder: (_, child, frame, sync) => sync
                      ? child
                      : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: dur, child: child),
                  errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: onTap, onDoubleTap: onOpen, onLongPress: onUnselect, onSecondaryTap: onUnselect),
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
                  child: IgnorePointer(child: _Mark(state: state)),
                ),
                if (suggested && state == _TileState.neutral)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: IgnorePointer(child: _Pill(icon: Icons.star_rounded, text: 'Best')),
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
                    icon: const Icon(Icons.open_in_full, size: 18, color: Colors.white, shadows: [
                      Shadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 1)),
                    ]),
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

class _Mark extends StatelessWidget {
  const _Mark({required this.state});
  final _TileState state;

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
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
