import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';
import '../engine/places.dart';
import '../sources/photo_source.dart';
import 'brand.dart';
import 'format.dart';
import 'keep_bar.dart';
import 'keys.dart';

class ViewerResult {
  ViewerResult({
    this.keepOnly,
    this.kept,
    this.keepOne,
    this.index,
    this.next = false,
    this.undo = false,
    this.turns = const {},
  });

  /// "Keep one" mode: the photo to keep.
  final String? keepOnly;

  /// "Keep several" mode: the updated selection.
  final Set<String>? kept;

  /// The mode the viewer was left in (Shift switches it).
  final bool? keepOne;

  /// The photo shown last.
  final int? index;

  /// Enter: apply [kept] and go on to the next group, staying full screen.
  final bool next;

  /// Ctrl+Z: take back the previous group and show it, staying full screen.
  final bool undo;

  /// Quarter turns to the left still to be saved, by photo id.
  final Map<String, int> turns;
}

/// Full-screen, zoomable view of one group's photos.  Swipe between them on
/// phones; arrow buttons (and arrow keys) on desktop.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.group,
    required this.source,
    required this.initial,
    required this.keepOne,
    required this.kept,
    this.canSwitchMode = true,
    this.canUndo = false,
  });

  final PhotoGroup group;
  final PhotoSource source;
  final int initial;
  final bool keepOne;
  final Set<String> kept;

  /// False on a reviewed group, which is always edited as "Keep several".
  final bool canSwitchMode;

  /// Whether Ctrl+Z has a previous group to go back to.
  final bool canUndo;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> with SingleTickerProviderStateMixin {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  late final Set<String> _kept = Set.of(widget.kept);
  late bool _keepOne = widget.keepOne;
  final _zoom = TransformationController();
  final _shift = LoneShift();

  /// While zoomed in, a drag pans the photo instead of changing page.
  bool _zoomed = false;

  /// Choosing is off while zoomed in, so a pinch or a pan never toggles a
  /// photo by accident.  The margin ignores a zoom too small to notice.
  bool _choiceLocked = false;
  static const _lockScale = 1.15;

  /// Double-tap: zoom in on the spot tapped, or back out when zoomed in.
  static const _doubleTapScale = 2.5;
  late final _zoomAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? _zoomTween;
  Offset _doubleTapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final locked = _zoom.value.getMaxScaleOnAxis() > _lockScale;
      if (locked != _choiceLocked) setState(() => _choiceLocked = locked);
    });
    _zoomAnim.addListener(() {
      final t = _zoomTween;
      if (t != null) _zoom.value = t.value;
    });
  }

  void _toggleZoom() {
    final zoomedIn = _zoom.value.getMaxScaleOnAxis() > 1.01;
    final p = _doubleTapAt;
    final to = zoomedIn
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(-p.dx * (_doubleTapScale - 1), -p.dy * (_doubleTapScale - 1), 0, 1)
            ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1));
    setState(() => _zoomed = !zoomedIn);
    if (MediaQuery.of(context).disableAnimations) {
      _zoom.value = to;
      return;
    }
    _zoomTween = Matrix4Tween(
      begin: _zoom.value.clone(),
      end: to,
    ).animate(CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic));
    _zoomAnim.forward(from: 0);
  }

  static final _arrows = !(Platform.isAndroid || Platform.isIOS);

  @override
  void dispose() {
    _press?.cancel();
    _tapWindow?.cancel();
    _pages.dispose();
    _zoomAnim.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// Page being animated to, so quick repeated presses add up.
  int? _target;

  void _go(int delta) => _goTo((_target ?? _index) + delta);

  /// Shows photo [to].  A neighbour slides in; anything further is jumped
  /// to, so the photos in between are never built, decoded or shown.
  void _goTo(int to) {
    if (to < 0 || to >= widget.group.photos.length || to == (_target ?? _index)) return;
    if (MediaQuery.of(context).disableAnimations || (to - _index).abs() > 1) {
      _target = null;
      _pages.jumpToPage(to);
      return;
    }
    _target = to;
    _pages.animateToPage(to, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic).whenComplete(() {
      if (_target == to) _target = null;
    });
  }

  /// Quarter turns to the left made here, by photo id.  Shown at once; the
  /// caller saves them when full screen closes, all in one go.
  final _turns = <String, int>{};

  Map<String, int> get _unsaved => {
    for (final e in _turns.entries)
      if (e.value % 4 != 0) e.key: e.value % 4,
  };

  void _rotate() {
    final p = widget.group.photos[_index];
    if (!widget.source.canRotate(p)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Only JPEG photos can be rotated for now.')));
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _turns[p.id] = (_turns[p.id] ?? 0) + 1;
      _zoomAnim.stop();
      _zoom.value = Matrix4.identity();
      _zoomed = false;
    });
  }

  void _close() => Navigator.of(context).maybePop();

  ViewerResult get _result => ViewerResult(kept: _kept, keepOne: _keepOne, index: _index, turns: _unsaved);

  /// Space: keeps only the photo shown ("Keep one") or toggles it ("Keep
  /// several").
  void _choose() {
    if (_choiceLocked) return;
    final p = widget.group.photos[_index];
    if (_keepOne) {
      Navigator.of(context).pop(ViewerResult(keepOnly: p.id, turns: _unsaved));
    } else {
      _toggle(p.id);
    }
  }

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() => _kept.contains(id) ? _kept.remove(id) : _kept.add(id));
  }

  // Taps on the photo are read from raw pointer events rather than a gesture
  // detector: a page still settling after a swipe swallows gestures, and a
  // detector that also listens for double taps holds every single tap back
  // until the double-tap window closes.  Here a tap acts at once; a second
  // tap in the window takes it back and zooms instead.

  int _pointers = 0;

  /// The current press moved, lasted too long, or had a second finger.
  bool _notATap = false;
  Offset? _downAt;
  Timer? _press;

  /// The last tap, while a second one would make it a double tap.
  Offset? _lastTap;
  Timer? _tapWindow;

  /// Undoes what the last tap did, for when it turns out to be a double tap.
  VoidCallback? _undoTap;

  /// "Keep one": the photo tapped, kept once the double-tap window closes.
  String? _picked;

  void _pointerDown(PointerDownEvent e) {
    _shift.cancel();
    _pointers++;
    if (_pointers > 1 || e.buttons != kPrimaryButton) {
      _notATap = true;
      return;
    }
    _notATap = false;
    _downAt = e.localPosition;
    _press?.cancel();
    _press = Timer(kLongPressTimeout, () => _notATap = true);
  }

  void _pointerMove(PointerMoveEvent e) {
    final at = _downAt;
    if (at != null && (e.localPosition - at).distance > kTouchSlop) _notATap = true;
  }

  void _pointerUp(PointerEvent e) {
    _pointers = _pointers > 0 ? _pointers - 1 : 0;
    _press?.cancel();
    if (e is! PointerUpEvent || _pointers > 0 || _notATap || _downAt == null) return;
    _downAt = null;
    _tap(e.localPosition);
  }

  void _tap(Offset at) {
    final last = _lastTap;
    _tapWindow?.cancel();
    if (last != null && (at - last).distance < kDoubleTapSlop) {
      _lastTap = null;
      _undoTap?.call();
      _undoTap = null;
      _doubleTapAt = at;
      _toggleZoom();
      return;
    }
    _lastTap = at;
    _tapWindow = Timer(kDoubleTapTimeout, () {
      _lastTap = null;
      _undoTap = null;
    });
    _undoTap = _tapChoose();
  }

  /// Acts on a single tap; returns how to take it back.
  VoidCallback? _tapChoose() {
    if (_choiceLocked) return null;
    final id = widget.group.photos[_index].id;
    if (!_keepOne) {
      _toggle(id);
      return () => setState(() => _kept.contains(id) ? _kept.remove(id) : _kept.add(id));
    }
    // Shown kept at once, applied once it cannot be a double tap any more.
    HapticFeedback.selectionClick();
    setState(() => _picked = id);
    final apply = Timer(kDoubleTapTimeout, () {
      if (mounted && _picked == id) Navigator.of(context).pop(ViewerResult(keepOnly: id, turns: _unsaved));
    });
    return () {
      apply.cancel();
      setState(() => _picked = null);
    };
  }

  /// Enter: the photo shown in "Keep one", the selection in "Keep several".
  void _next() {
    if (_choiceLocked) return;
    if (_keepOne) return _choose();
    _apply();
  }

  /// The keep button: applies the selection (when it keeps at least one)
  /// and goes on to the next group.
  void _apply() {
    if (_kept.isEmpty) return;
    Navigator.of(context).pop(ViewerResult(kept: _kept, keepOne: false, index: _index, next: true, turns: _unsaved));
  }

  void _keepAll() => Navigator.of(context).pop(
    ViewerResult(
      kept: {for (final p in widget.group.photos) p.id},
      keepOne: _keepOne,
      index: _index,
      next: true,
      turns: _unsaved,
    ),
  );

  /// Each photo's folder and place, asked once.
  final _details = <String, Future<List<String?>>>{};

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (_shift.complete(e)) {
      if (widget.canSwitchMode) setState(() => _keepOne = !_keepOne);
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (e is KeyDownEvent && k == LogicalKeyboardKey.keyZ && HardwareKeyboard.instance.isControlPressed) {
      if (widget.canUndo) Navigator.of(context).pop(ViewerResult(keepOne: _keepOne, undo: true, turns: _unsaved));
      return KeyEventResult.handled;
    }
    if (e is KeyDownEvent && (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter)) {
      _next();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowUp) {
      _go(-1);
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowDown) {
      _go(1);
    } else if (e is KeyDownEvent && k == LogicalKeyboardKey.space) {
      _choose();
    } else if (e is KeyDownEvent && k == LogicalKeyboardKey.keyR && widget.source.canEdit) {
      _rotate();
    } else if (e is KeyDownEvent && (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.escape)) {
      _close();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.group.photos;
    final p = photos[_index];
    final size = (MediaQuery.of(context).size.longestSide * MediaQuery.of(context).devicePixelRatio).round();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_result);
      },
      child: Listener(
        onPointerDown: (_) => _shift.cancel(),
        child: Focus(
          autofocus: true,
          onKeyEvent: _key,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${_index + 1} of ${photos.length}'),
                  Text(
                    _choiceLocked
                        ? 'Zoom out to choose'
                        : _keepOne
                        ? 'Tap the photo to keep only it'
                        : 'Tap the photo to keep or drop it',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
              // Light edits, one icon each.
              actions: [
                if (widget.source.canEdit)
                  IconButton(
                    onPressed: _rotate,
                    tooltip: _arrows ? 'Rotate left (R)' : 'Rotate left',
                    icon: const Icon(Icons.rotate_90_degrees_ccw_rounded),
                  ),
                const SizedBox(width: 8),
              ],
            ),
            body: Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      NotificationListener<ScrollStartNotification>(
                        // A swipe takes over from a pending arrow or filmstrip move.
                        onNotification: (n) {
                          if (n.dragDetails != null) _target = null;
                          return false;
                        },
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: _pointerDown,
                          onPointerMove: _pointerMove,
                          onPointerUp: _pointerUp,
                          onPointerCancel: _pointerUp,
                          child: PageView.builder(
                            controller: _pages,
                            itemCount: photos.length,
                            physics: _zoomed ? const NeverScrollableScrollPhysics() : const _SnappyPagePhysics(),
                            onPageChanged: (i) => setState(() {
                              _index = i;
                              _zoomAnim.stop();
                              _zoom.value = Matrix4.identity();
                              _zoomed = false;
                            }),
                            itemBuilder: (_, i) => InteractiveViewer(
                              transformationController: i == _index ? _zoom : null,
                              maxScale: 6,
                              onInteractionStart: (_) => _zoomAnim.stop(),
                              onInteractionEnd: (_) {
                                final z = _zoom.value.getMaxScaleOnAxis() > 1.01;
                                if (z != _zoomed) setState(() => _zoomed = z);
                              },
                              child: Center(
                                // Sized to the photo itself, so the marks sit on it.
                                child: _Status(
                                  kept: _keepOne ? _picked == photos[i].id : _kept.contains(photos[i].id),
                                  // "Keep one" has nothing to undo; zoomed in, a tap does nothing.
                                  hint: !_keepOne && !(i == _index && _choiceLocked),
                                  child: _Turned(
                                    turns: _turns[photos[i].id] ?? 0,
                                    child: Image(
                                      image: widget.source.image(photos[i], size: size),
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_arrows && _index > 0)
                        Positioned(
                          left: 16,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _Arrow(
                              icon: Icons.chevron_left_rounded,
                              tooltip: 'Previous (←)',
                              onPressed: () => _go(-1),
                            ),
                          ),
                        ),
                      if (_arrows && _index < photos.length - 1)
                        Positioned(
                          right: 16,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _Arrow(
                              icon: Icons.chevron_right_rounded,
                              tooltip: 'Next (→)',
                              onPressed: () => _go(1),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                _Filmstrip(
                  photos: photos,
                  source: widget.source,
                  current: _index,
                  kept: _keepOne ? null : _kept,
                  turns: _turns,
                  onTap: _goTo,
                ),
                SafeArea(
                  top: false,
                  // The dark theme's paper-on-ink button, whatever the app's theme.
                  child: Theme(
                    data: twinkoTheme(Brightness.dark),
                    child: KeepBar(
                      keepOne: _keepOne,
                      keepCount: _kept.length,
                      total: photos.length,
                      busy: false,
                      onKeepAll: _keepAll,
                      onNext: _kept.isEmpty ? null : _apply,
                      leading: _Details(
                        key: ValueKey(p.id),
                        photo: p,
                        sideways: (_turns[p.id] ?? 0).isOdd,
                        more: _details[p.id] ??= Future.wait([
                          widget.source.folder(p),
                          Places.ofPhoto(p, widget.source),
                        ]),
                      ),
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

/// [child] after [turns] quarter turns to the left, fitted anew each time;
/// a new turn swings into place.
class _Turned extends StatelessWidget {
  const _Turned({required this.turns, required this.child});
  final int turns;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: turns.toDouble()),
    duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    // How far the turn still has to go, back to the right.
    builder: (_, done, child) => Transform.rotate(angle: (turns - done) * math.pi / 2, child: child),
    child: RotatedBox(quarterTurns: -turns, child: child),
  );
}

/// Marks on the photo itself.  Kept: a white outline and a check in its
/// top-right corner.  Not kept: the photo as it is, with a quiet "Tap to
/// keep" in that corner when [hint] is on.
class _Status extends StatelessWidget {
  const _Status({required this.kept, required this.hint, required this.child});
  final bool kept, hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: kept ? 'Kept' : (hint ? 'Will be deleted' : null),
      child: Stack(
        children: [
          AnimatedContainer(
            duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 120),
            foregroundDecoration: BoxDecoration(
              border: Border.all(
                color: kept ? Colors.white : Colors.transparent,
                width: 3,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            ),
            child: child,
          ),
          if (kept)
            const Positioned(top: 12, right: 12, child: ExcludeSemantics(child: _KeptMark(kept: true, size: 36)))
          else if (hint)
            Positioned(
              top: 12,
              right: 12,
              child: ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white38),
                  ),
                  child: const Text(
                    'Tap to keep',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Page snapping that settles quickly, so the next tap after a swipe lands
/// on a still photo sooner.
class _SnappyPagePhysics extends PageScrollPhysics {
  const _SnappyPagePhysics({super.parent});

  @override
  _SnappyPagePhysics applyTo(ScrollPhysics? ancestor) => _SnappyPagePhysics(parent: buildParent(ancestor));

  // Critically damped and stiffer than the default.
  @override
  SpringDescription get spring => const SpringDescription(mass: 1, stiffness: 500, damping: 2 * 22.37);
}

/// The photo's time, folder, place, size and file size, beside the keep
/// button.
class _Details extends StatelessWidget {
  const _Details({super.key, required this.photo, required this.sideways, required this.more});

  final Photo photo;

  /// Turned here by a quarter, so its width and height trade places.
  final bool sideways;

  /// Its folder and place.
  final Future<List<String?>> more;

  @override
  Widget build(BuildContext context) {
    const strong = TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500);
    const soft = TextStyle(color: Colors.white70, fontSize: 12);
    Text line(String s, TextStyle style) => Text(s, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
    final p = photo;
    return FutureBuilder<List<String?>>(
      future: more,
      builder: (_, snap) {
        final folder = snap.data?[0], place = snap.data?[1];
        final head = [if (p.timeReliable && p.takenAt != null) formatTime(p.takenAt!), ?folder].join(' · ');
        final size = [
          if (p.width > 0) sideways ? '${p.height}×${p.width}' : '${p.width}×${p.height}',
          if (p.bytes > 0) formatBytes(p.bytes),
        ].join(' · ');
        return Semantics(
          container: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (head.isNotEmpty) line(head, strong),
              if (place != null) line(place, soft),
              if (size.isNotEmpty) line(size, soft),
            ],
          ),
        );
      },
    );
  }
}

/// Kept: a check on white.  Dropped: a trash can on black.
class _KeptMark extends StatelessWidget {
  const _KeptMark({required this.kept, required this.size});
  final bool kept;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: kept ? Colors.white : Colors.black54,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: size > 24 ? 2 : 1.5),
    ),
    child: Icon(
      kept ? Icons.check_rounded : Icons.delete_outline,
      size: size * 0.65,
      color: kept ? Colors.black : Colors.white,
      semanticLabel: kept ? 'Kept' : 'Will be deleted',
    ),
  );
}

/// The group's photos in a row under the viewer: the one shown is outlined
/// and kept in view, and in "Keep several" each carries whether it is kept.
class _Filmstrip extends StatefulWidget {
  const _Filmstrip({
    required this.photos,
    required this.source,
    required this.current,
    required this.kept,
    required this.turns,
    required this.onTap,
  });

  final List<Photo> photos;
  final PhotoSource source;
  final int current;
  final Set<String>? kept;
  final Map<String, int> turns;
  final ValueChanged<int> onTap;

  @override
  State<_Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends State<_Filmstrip> {
  static const h = 64.0, w = 48.0, gap = 8.0, pad = 16.0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(_Filmstrip old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _reveal(animate: !MediaQuery.of(context).disableAnimations);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Centres the photo shown in the strip, as far as the strip scrolls.
  void _reveal({required bool animate}) {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    final to = (pad + widget.current * (w + gap) + w / 2 - pos.viewportDimension / 2).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if (animate) {
      _scroll.animateTo(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(to);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos, source = widget.source, current = widget.current, kept = widget.kept;
    final onTap = widget.onTap;
    return SizedBox(
      height: h + 16,
      child: Center(
        child: ListView.separated(
          controller: _scroll,
          shrinkWrap: true,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: pad, vertical: 8),
          itemCount: photos.length,
          separatorBuilder: (_, _) => const SizedBox(width: gap),
          itemBuilder: (_, i) {
            final p = photos[i];
            final on = i == current;
            final k = kept?.contains(p.id);
            return Semantics(
              button: true,
              selected: on,
              label:
                  'Photo ${i + 1}${k == null
                      ? ''
                      : k
                      ? ', kept'
                      : ', will be deleted'}',
              child: GestureDetector(
                onTap: () => onTap(i),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: w,
                      height: h,
                      foregroundDecoration: BoxDecoration(
                        border: Border.all(color: on ? Colors.white : Colors.transparent, width: 2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: _Turned(
                          turns: widget.turns[p.id] ?? 0,
                          child: Image(image: source.image(p, size: 160), fit: BoxFit.cover),
                        ),
                      ),
                    ),
                    if (k != null)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: ExcludeSemantics(child: _KeptMark(kept: k, size: 20)),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 32,
      style: IconButton.styleFrom(
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        hoverColor: Colors.white24,
        minimumSize: const Size(56, 56),
      ),
      icon: Icon(icon),
    );
  }
}
