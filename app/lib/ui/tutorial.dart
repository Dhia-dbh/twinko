import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'brand.dart';
import 'companion.dart';

/// A short tour of TwinKO led by Ko: each step is a sentence and a looping
/// little demo of the screen it is about.
class Tutorial extends StatefulWidget {
  const Tutorial({super.key});

  static const _seenKey = 'tutorialSeen';

  /// Shows the tour, then remembers it was seen.
  static Future<void> show(BuildContext context) async {
    await Navigator.of(context).push<void>(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 350),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => const Tutorial(),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      ),
    );
    (await SharedPreferences.getInstance()).setBool(_seenKey, true);
  }

  /// On the very first launch only.
  static Future<void> showOnce(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_seenKey) ?? false) return;
    if (context.mounted) await show(context);
  }

  @override
  State<Tutorial> createState() => _TutorialState();
}

class _Step {
  const _Step(this.text, this.x, this.demo);
  final String text;

  /// Where Ko stands, 0 (left) to 1 (right).
  final double x;
  final Widget Function(double t) demo;
}

final _steps = <_Step>[
  _Step("Hi, I'm Ko! I spot photos that look alike, so you keep the best and let the twins go.", 0.5, _hello),
  _Step('Tap the photos you want to keep, then press Keep. One group done!', 0.12, _keepSeveral),
  _Step('In a hurry? Switch to Keep one: a single tap keeps that photo and moves on.', 0.88, _keepOne),
  _Step('Double-tap any photo to see it full screen.', 0.2, _fullScreen),
  _Step('Swipe to compare. Tap the photo to keep it, or let it go.', 0.8, _swipe),
  _Step('Tap the counter up top to see every group. Skip ahead, or go back to one.', 0.15, _allGroups),
  _Step('Nothing is deleted until you finish, and Undo brings a group back. Ready?', 0.5, _undo),
];

class _TutorialState extends State<Tutorial> {
  int _step = 0;
  int _bounce = 0;
  bool _talking = false;

  /// The sentence waits for Ko to land.
  bool _landed = true;

  bool get _last => _step == _steps.length - 1;

  void _go(int to) {
    if (to < 0) return;
    if (to >= _steps.length) return _finish();
    setState(() {
      if (_steps[to].x == _steps[_step].x) {
        _bounce++;
      }
      _step = to;
      _landed = false;
      _talking = false;
    });
  }

  void _finish() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final step = _steps[_step];
    final reduce = MediaQuery.of(context).disableAnimations;
    final mood = _last && !_talking ? KoMood.happy : (_step == 0 && !_talking ? KoMood.happy : KoMood.calm);
    const koSize = 84.0;

    return Theme(
      data: twinkoTheme(Brightness.dark),
      child: Scaffold(
        backgroundColor: Tones.film,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                    child: Row(
                      children: [
                        _Dots(count: _steps.length, at: _step),
                        const Spacer(),
                        TextButton(
                          onPressed: _finish,
                          style: TextButton.styleFrom(foregroundColor: Tones.filmMuted),
                          child: const Text('Skip'),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                      child: AnimatedSwitcher(
                        duration: reduce ? Duration.zero : const Duration(milliseconds: 380),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(a), child: child),
                        ),
                        child: _DemoFrame(key: ValueKey(_step), demo: step.demo),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _Bubble(
                      key: ValueKey('bubble$_step'),
                      text: step.text,
                      x: step.x,
                      koSize: koSize,
                      start: _landed,
                      onTalking: (on) {
                        if (mounted && on != _talking) setState(() => _talking = on);
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: KoLane(
                      x: step.x,
                      bounce: _bounce,
                      size: koSize,
                      onLanded: () {
                        if (mounted) setState(() => _landed = true);
                      },
                      ko: Ko(
                        size: koSize,
                        talking: _talking,
                        mood: mood,
                        // Up at the demo while quiet, at you while talking.
                        look: _talking ? const Offset(0, 0.3) : Offset((0.5 - step.x) * 1.4, -0.9),
                        onTap: () => setState(() => _bounce++),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextButton(
                            onPressed: _step == 0 ? null : () => _go(_step - 1),
                            style: TextButton.styleFrom(
                              foregroundColor: Tones.paper,
                              minimumSize: const Size.fromHeight(52),
                            ),
                            child: const Text('Back'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 3,
                          child: FilledButton(
                            onPressed: () => _go(_step + 1),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                            child: Text(_last ? "Let's go" : 'Next'),
                          ),
                        ),
                      ],
                    ),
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

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.at});
  final int count, at;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${at + 1} of $count',
    child: Row(
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.only(right: 6),
            width: i == at ? 20 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == at ? Tones.edge : (i < at ? Tones.filmMuted : Tones.blankFrame),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    ),
  );
}

/// What Ko says, typed out once it has landed, with a tail that points at it.
class _Bubble extends StatefulWidget {
  const _Bubble({
    super.key,
    required this.text,
    required this.x,
    required this.koSize,
    required this.start,
    required this.onTalking,
  });

  final String text;
  final double x, koSize;
  final bool start;
  final ValueChanged<bool> onTalking;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> with SingleTickerProviderStateMixin {
  late final _type =
      AnimationController(
        vsync: this,
        duration: Duration(milliseconds: 24 * widget.text.length),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed) widget.onTalking(false);
      });

  @override
  void initState() {
    super.initState();
    if (widget.start) WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  @override
  void didUpdateWidget(_Bubble old) {
    super.didUpdateWidget(old);
    // Not during this build: starting tells the tour Ko is talking.
    if (widget.start && !old.start) WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  void _begin() {
    if (!mounted || _type.isAnimating || _type.isCompleted) return;
    if (MediaQuery.of(context).disableAnimations) {
      _type.value = 1;
      return;
    }
    widget.onTalking(true);
    _type.forward();
  }

  @override
  void dispose() {
    _type.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Tones.ink, fontSize: 16, height: 1.35, fontWeight: FontWeight.w500);
    return GestureDetector(
      // Tap to hear the rest at once.
      onTap: () {
        if (_type.isAnimating) _type.value = 1;
      },
      child: Semantics(
        liveRegion: true,
        label: widget.text,
        child: ExcludeSemantics(
          child: LayoutBuilder(
            builder: (_, c) {
              final tail = (c.maxWidth - widget.koSize) * widget.x + widget.koSize / 2;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                    decoration: BoxDecoration(color: Tones.paper, borderRadius: BorderRadius.circular(20)),
                    child: AnimatedBuilder(
                      animation: _type,
                      builder: (_, _) {
                        final n = (widget.text.length * _type.value).round();
                        // The whole sentence is laid out from the start, so the
                        // bubble does not grow as it is typed.
                        return Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: widget.text.substring(0, n)),
                              TextSpan(
                                text: widget.text.substring(n),
                                style: const TextStyle(color: Colors.transparent),
                              ),
                            ],
                          ),
                          style: style,
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    height: 12,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: tail - 10,
                          top: -1,
                          child: CustomPaint(size: const Size(20, 12), painter: _TailPainter()),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..quadraticBezierTo(size.width * 0.55, size.height * 0.5, size.width * 0.45, size.height)
      ..quadraticBezierTo(size.width * 0.35, size.height * 0.4, 0, 0);
    canvas.drawPath(p, Paint()..color = Tones.paper);
  }

  @override
  bool shouldRepaint(_TailPainter old) => false;
}

/// A phone-sized frame looping a demo, drawn at 200×370 and scaled to fit.
class _DemoFrame extends StatefulWidget {
  const _DemoFrame({super.key, required this.demo});
  final Widget Function(double t) demo;

  @override
  State<_DemoFrame> createState() => _DemoFrameState();
}

class _DemoFrameState extends State<_DemoFrame> with SingleTickerProviderStateMixin {
  late final _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 4200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _loop.stop();
      _loop.value = 0.7; // a telling moment, held still
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Center(
      child: FittedBox(
        child: Container(
          width: _w + 8,
          height: _h + 8,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: Tones.blankFrame, borderRadius: BorderRadius.circular(26)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: SizedBox(
              width: _w,
              height: _h,
              child: AnimatedBuilder(animation: _loop, builder: (_, _) => widget.demo(_loop.value)),
            ),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Demo pieces, all on the 200×370 canvas.

const _w = 200.0, _h = 370.0;

double _seg(double t, double a, double b, [Curve curve = Curves.easeInOut]) =>
    curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

/// 0 → 1 → 0 over a quick press starting at [at].
double _press(double t, double at) {
  final u = (t - at) / 0.07;
  return u < 0 || u > 1 ? 0 : math.sin(u * math.pi);
}

/// A ring spreading from a press at [at]; null when none shows.
double? _ripple(double t, double at) {
  final u = (t - at) / 0.14;
  return u < 0 || u > 1 ? null : u;
}

/// Where a finger is along timed [keys], easing between them.
Offset _along(double t, List<(double, Offset)> keys) {
  if (t <= keys.first.$1) return keys.first.$2;
  for (var i = 1; i < keys.length; i++) {
    final (b, to) = keys[i];
    if (t <= b) {
      final (a, from) = keys[i - 1];
      return Offset.lerp(from, to, _seg(t, a, b))!;
    }
  }
  return keys.last.$2;
}

Widget _finger(Offset at, {double press = 0, double? ripple, double opacity = 1}) => Positioned.fill(
  child: IgnorePointer(child: CustomPaint(painter: _FingerPainter(at, press, ripple, opacity))),
);

class _FingerPainter extends CustomPainter {
  _FingerPainter(this.at, this.press, this.ripple, this.opacity);
  final Offset at;
  final double press, opacity;
  final double? ripple;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final r = ripple;
    if (r != null) {
      canvas.drawCircle(
        at,
        12 + 20 * r,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.7 * (1 - r) * opacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    canvas.drawCircle(
      at + const Offset(0, 2),
      13 * (1 - 0.15 * press),
      Paint()..color = Colors.black.withValues(alpha: 0.25 * opacity),
    );
    canvas.drawCircle(at, 13 * (1 - 0.15 * press), Paint()..color = Colors.white.withValues(alpha: 0.88 * opacity));
  }

  @override
  bool shouldRepaint(_FingerPainter old) => true;
}

/// A made-up photo: sky, sun and hills.  Twins share a [seed]; [variant]
/// nudges the scene so they look alike without being the same.
class _ShotPainter extends CustomPainter {
  _ShotPainter(this.seed, this.variant);
  final int seed, variant;

  static const _palettes = [
    (Color(0xFF9CC9E8), Color(0xFFF6D8A8), Color(0xFF5C8A5A), Color(0xFF3F6B46)),
    (Color(0xFFF2B48C), Color(0xFFF7E3B5), Color(0xFF7A5C8F), Color(0xFF4E3A66)),
    (Color(0xFFB7D3C9), Color(0xFFEDEBD5), Color(0xFF6E8C6B), Color(0xFF4B6650)),
    (Color(0xFF7FA6D8), Color(0xFFDDE7F2), Color(0xFF4F6E95), Color(0xFF2F4A6B)),
    (Color(0xFFE7A6A1), Color(0xFFF6DCCB), Color(0xFFB0705E), Color(0xFF7D4B42)),
    (Color(0xFFCFC08F), Color(0xFFF2EBCB), Color(0xFF8D8A4C), Color(0xFF5E5D33)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final (sky, glow, far, near) = _palettes[seed % _palettes.length];
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [sky, glow],
        ).createShader(rect),
    );
    final v = variant * 0.06;
    canvas.drawCircle(Offset(w * (0.68 + v), h * (0.32 - v / 2)), h * 0.12, Paint()..color = Colors.white70);
    final farHill = Path()
      ..moveTo(0, h * 0.7)
      ..quadraticBezierTo(w * (0.3 + v), h * 0.42, w * 0.65, h * 0.62)
      ..quadraticBezierTo(w * 0.85, h * 0.52, w, h * 0.6)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(farHill, Paint()..color = far);
    final nearHill = Path()
      ..moveTo(0, h * (0.86 - v))
      ..quadraticBezierTo(w * 0.45, h * 0.66, w, h * 0.84)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(nearHill, Paint()..color = near);
  }

  @override
  bool shouldRepaint(_ShotPainter old) => old.seed != seed || old.variant != variant;
}

enum _Mark { none, kept, ring, trash }

Widget _shot(int seed, int variant, {double radius = 8}) => ClipRRect(
  borderRadius: BorderRadius.circular(radius),
  child: CustomPaint(painter: _ShotPainter(seed, variant), size: Size.infinite),
);

/// A review tile at [r], marked the way the review screen marks it.
Widget _tile(Rect r, int seed, int variant, {_Mark mark = _Mark.none, double scale = 1, double opacity = 1}) =>
    Positioned.fromRect(
      rect: r,
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: scale,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _shot(seed, variant),
              if (mark == _Mark.kept)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: Tones.ink, width: 2.5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              Positioned(top: 5, right: 5, child: _markBadge(mark)),
            ],
          ),
        ),
      ),
    );

Widget _markBadge(_Mark mark, {double size = 14}) => switch (mark) {
  _Mark.none => SizedBox(width: size, height: size),
  _Mark.kept => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(color: Tones.ink, shape: BoxShape.circle),
    child: Icon(Icons.check_rounded, size: size * 0.75, color: Tones.paper),
  ),
  _Mark.ring => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.black26,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 1.4),
    ),
  ),
  _Mark.trash => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.black45,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white70),
    ),
    child: Icon(Icons.delete_outline, size: size * 0.7, color: Colors.white),
  ),
};

/// The three tiles of a group on the review screen, shifted by [dx].
List<Rect> _tiles(double dx) => [for (var i = 0; i < 3; i++) Rect.fromLTWH(40 + dx, 72 + i * 82.0, 120, 76)];

Widget _text(String s, double size, Color color, {FontWeight weight = FontWeight.w500}) => Text(
  s,
  style: TextStyle(fontSize: size, color: color, fontWeight: weight, height: 1.1),
  maxLines: 1,
  overflow: TextOverflow.clip,
);

/// The review screen around the tiles: counter chip, undo, mode switch and
/// the two buttons.
List<Widget> _reviewChrome({
  String count = '4 of 35',
  double chipGlow = 0,
  double undoGlow = 0,
  bool keepOne = false,
  double modeGlow = 0,
  required String keepLabel,
}) => [
  const Positioned.fill(child: ColoredBox(color: Tones.paper)),
  Positioned(
    left: 10,
    top: 12,
    child: Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 9, 4),
      decoration: BoxDecoration(
        color: const Color(0xFFE6E1D6),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [if (chipGlow > 0) BoxShadow(color: Tones.edge.withValues(alpha: chipGlow), spreadRadius: 3)],
      ),
      child: Row(
        children: [
          const Icon(Icons.grid_view_rounded, size: 11, color: Tones.ink),
          const SizedBox(width: 4),
          _text(count, 9, Tones.ink, weight: FontWeight.w600),
        ],
      ),
    ),
  ),
  Positioned(
    right: 12,
    top: 12,
    child: Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [if (undoGlow > 0) BoxShadow(color: Tones.edge.withValues(alpha: undoGlow), spreadRadius: 3)],
        color: undoGlow > 0 ? Tones.paper : null,
      ),
      child: const Icon(Icons.undo, size: 14, color: Tones.ink),
    ),
  ),
  Positioned(
    left: 40,
    right: 40,
    top: 42,
    height: 20,
    child: Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF8A867C)),
        borderRadius: BorderRadius.circular(10),
        boxShadow: [if (modeGlow > 0) BoxShadow(color: Tones.edge.withValues(alpha: modeGlow), spreadRadius: 3)],
      ),
      child: Row(
        children: [
          for (final (one, label) in [(true, 'Keep one'), (false, 'Keep several')])
            Expanded(
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: one == keepOne ? const Color(0xFFE6E1D6) : null,
                  borderRadius: BorderRadius.horizontal(
                    left: one ? const Radius.circular(10) : Radius.zero,
                    right: one ? Radius.zero : const Radius.circular(10),
                  ),
                ),
                child: _text(label, 7.5, Tones.ink, weight: FontWeight.w600),
              ),
            ),
        ],
      ),
    ),
  ),
  Positioned(
    left: 10,
    width: 68,
    top: 328,
    height: 30,
    child: Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: Tones.pencil.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(9),
      ),
      child: _text('Delete all', 8.5, Tones.pencil, weight: FontWeight.w600),
    ),
  ),
  Positioned(
    left: 86,
    right: 10,
    top: 328,
    height: 30,
    child: Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Tones.ink, borderRadius: BorderRadius.circular(9)),
      child: _text(keepLabel, 9, Tones.paper, weight: FontWeight.w600),
    ),
  ),
];

// ---------------------------------------------------------------------------
// The demos.

/// Twins on a contact sheet: the best circled, the rest crossed out.
Widget _hello(double t) {
  const rows = 3;
  return Stack(
    children: [
      const Positioned.fill(child: ColoredBox(color: Tones.strip)),
      for (var r = 0; r < rows; r++)
        for (var c = 0; c < 2; c++)
          () {
            final rect = Rect.fromLTWH(18 + c * 86.0, 28 + r * 112.0, 78, 96);
            final at = 0.12 + r * 0.22;
            final mark = _seg(t, at, at + 0.14);
            final keep = c == (r % 2);
            final fade = t > 0.9 ? 1 - _seg(t, 0.9, 1) : 1.0;
            return Positioned.fromRect(
              rect: rect,
              child: Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  Opacity(opacity: keep ? 1 : 1 - 0.4 * mark * fade, child: _shot(r + 1, c, radius: 4)),
                  CustomPaint(
                    painter: _PencilPainter(keep: keep, progress: mark * fade),
                  ),
                ],
              ),
            );
          }(),
    ],
  );
}

class _PencilPainter extends CustomPainter {
  _PencilPainter({required this.keep, required this.progress});
  final bool keep;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final pen = Paint()
      ..color = Tones.pencil
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    if (keep) {
      final rect = Rect.fromLTWH(-5, -6, size.width + 10, size.height + 12);
      canvas.drawArc(rect, -1.9, (2 * math.pi + 0.5) * progress, false, pen);
    } else {
      final w = size.width, h = size.height;
      final a = (progress * 2).clamp(0.0, 1.0), b = (progress * 2 - 1).clamp(0.0, 1.0);
      canvas.drawLine(Offset(w * .2, h * .25), Offset.lerp(Offset(w * .2, h * .25), Offset(w * .8, h * .75), a)!, pen);
      if (b > 0) {
        canvas.drawLine(
          Offset(w * .8, h * .25),
          Offset.lerp(Offset(w * .8, h * .25), Offset(w * .2, h * .75), b)!,
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PencilPainter old) => old.progress != progress || old.keep != keep;
}

/// Keep several: tap a second keeper, press Keep, the next group slides in.
Widget _keepSeveral(double t) {
  final out = _seg(t, 0.64, 0.8, Curves.easeInCubic);
  final come = _seg(t, 0.68, 0.86, Curves.easeOutCubic);
  final first = t > 0.24;
  final a = _tiles(-220 * out), b = _tiles(220 * (1 - come));
  final finger = _along(t, [
    (0.0, const Offset(170, 380)),
    (0.18, a[0].center),
    (0.3, a[0].center),
    (0.48, const Offset(143, 343)),
    (0.62, const Offset(143, 343)),
    (0.8, const Offset(170, 390)),
  ]);
  return Stack(
    children: [
      ..._reviewChrome(keepLabel: t > 0.8 ? 'Keep 1 of 3' : (first ? 'Keep 2 of 3' : 'Keep 1 of 3')),
      if (out < 1)
        for (var i = 0; i < 3; i++)
          _tile(
            a[i],
            3,
            i,
            mark: i == 2 || (i == 0 && first) ? _Mark.kept : _Mark.ring,
            scale: i == 0 && first ? 1 : 0.96,
          ),
      if (come > 0)
        for (var i = 0; i < 3; i++) _tile(b[i], 5, i, mark: i == 1 ? _Mark.kept : _Mark.ring),
      _finger(
        finger,
        press: _press(t, 0.2) + _press(t, 0.55),
        ripple: _ripple(t, 0.2) ?? _ripple(t, 0.55),
        opacity: 1 - _seg(t, 0.7, 0.8),
      ),
    ],
  );
}

/// Keep one: a single tap keeps it, the rest go, and on to the next.
Widget _keepOne(double t) {
  Widget group(int seed, double dx, double? pickedAt, int pick) {
    final picked = pickedAt != null && t > pickedAt;
    final r = _tiles(dx);
    return Stack(
      children: [
        for (var i = 0; i < 3; i++)
          _tile(
            r[i],
            seed,
            i,
            mark: picked ? (i == pick ? _Mark.kept : _Mark.trash) : _Mark.none,
            scale: picked && i != pick ? 0.94 : 1,
          ),
      ],
    );
  }

  final out1 = _seg(t, 0.32, 0.44, Curves.easeInCubic), in2 = _seg(t, 0.36, 0.5, Curves.easeOutCubic);
  final out2 = _seg(t, 0.78, 0.9, Curves.easeInCubic), in3 = _seg(t, 0.82, 0.96, Curves.easeOutCubic);
  final finger = _along(t, [
    (0.0, const Offset(170, 390)),
    (0.2, _tiles(0)[1].center),
    (0.5, _tiles(0)[1].center),
    (0.66, _tiles(0)[0].center),
    (0.85, const Offset(170, 390)),
  ]);
  return Stack(
    children: [
      ..._reviewChrome(keepOne: true, modeGlow: math.max(0, 1 - t / 0.15) * 0.8, keepLabel: 'Keep all 3'),
      if (out1 < 1) group(2, -220 * out1, 0.23, 1),
      if (in2 > 0 && out2 < 1) group(4, 220 * (1 - in2) - 220 * out2, 0.69, 0),
      if (in3 > 0) group(6, 220 * (1 - in3), null, 0),
      _finger(
        finger,
        press: _press(t, 0.22) + _press(t, 0.68),
        ripple: _ripple(t, 0.22) ?? _ripple(t, 0.68),
        opacity: 1 - _seg(t, 0.8, 0.88),
      ),
    ],
  );
}

/// A double tap on a tile opens it full screen.
Widget _fullScreen(double t) {
  final open = _seg(t, 0.36, 0.52, Curves.easeOutCubic) * (1 - _seg(t, 0.86, 0.98, Curves.easeInCubic));
  final tiles = _tiles(0);
  final full = const Rect.fromLTWH(0, 70, _w, 230);
  final rect = Rect.lerp(tiles[1], full, open)!;
  final finger = _along(t, [(0.0, const Offset(170, 390)), (0.2, tiles[1].center), (0.4, tiles[1].center)]);
  return Stack(
    children: [
      ..._reviewChrome(keepLabel: 'Keep 1 of 3'),
      for (final i in [0, 2]) _tile(tiles[i], 1, i, mark: i == 2 ? _Mark.kept : _Mark.ring),
      Positioned.fill(
        child: ColoredBox(color: Colors.black.withValues(alpha: open)),
      ),
      if (open > 0.6)
        Positioned(
          left: 14,
          top: 22,
          child: Opacity(opacity: (open - 0.6) / 0.4, child: _text('2 of 3', 12, Colors.white)),
        ),
      Positioned.fromRect(
        rect: rect,
        child: _shot(1, 1, radius: 8 * (1 - open)),
      ),
      if (open < 0.05) Positioned(top: tiles[1].top + 5, left: tiles[1].right - 19, child: _markBadge(_Mark.ring)),
      _finger(
        finger,
        press: _press(t, 0.22) + _press(t, 0.31),
        ripple: _ripple(t, 0.22) ?? _ripple(t, 0.31),
        opacity: 1 - _seg(t, 0.4, 0.48),
      ),
    ],
  );
}

/// Full screen: swipe to the next photo, tap it to keep.
Widget _swipe(double t) {
  final page = _seg(t, 0.14, 0.32, Curves.easeOutCubic) * (1 - _seg(t, 0.9, 1));
  final kept1 = t > 0.56 && t < 0.9;
  final finger = _along(t, [
    (0.0, const Offset(160, 395)),
    (0.1, const Offset(160, 190)),
    (0.28, const Offset(50, 190)),
    (0.4, const Offset(110, 170)),
    (0.6, const Offset(110, 170)),
    (0.75, const Offset(170, 395)),
  ]);
  Widget photo(int i, bool kept) {
    final x = (i - page) * _w;
    return Positioned(
      left: x,
      top: 62,
      width: _w,
      height: 224,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _shot(2, i, radius: 0),
          if (kept)
            DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2.5)),
            ),
          Positioned(
            top: 8,
            right: 8,
            child: kept
                ? Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: const Icon(Icons.check_rounded, size: 15, color: Colors.black),
                  )
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: Colors.white38),
                    ),
                    child: _text('Tap to keep', 8, Colors.white),
                  ),
          ),
        ],
      ),
    );
  }

  final current = page > 0.5 ? 1 : 0;
  return Stack(
    children: [
      const Positioned.fill(child: ColoredBox(color: Colors.black)),
      Positioned(left: 14, top: 18, child: _text('${current + 1} of 3', 12, Colors.white)),
      Positioned(left: 14, top: 34, child: _text('Tap the photo to keep or drop it', 7.5, Colors.white70)),
      photo(0, true),
      photo(1, kept1),
      for (var i = 0; i < 3; i++)
        Positioned(
          left: 62 + i * 27.0,
          top: 296,
          width: 22,
          height: 28,
          child: Container(
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: i == current ? Colors.white : Colors.transparent, width: 1.5),
              borderRadius: BorderRadius.circular(4),
            ),
            child: _shot(2, i, radius: 4),
          ),
        ),
      Positioned(
        left: 86,
        right: 10,
        top: 332,
        height: 28,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Tones.paper, borderRadius: BorderRadius.circular(9)),
          child: _text(kept1 ? 'Keep 2 of 3' : 'Keep 1 of 3', 9, Tones.ink, weight: FontWeight.w600),
        ),
      ),
      Positioned(left: 12, top: 336, child: _text('12:50 · Camera', 8, Colors.white)),
      Positioned(left: 12, top: 348, child: _text('4000×3000', 7, Colors.white70)),
      _finger(
        finger,
        press: t > 0.1 && t < 0.28 ? 1 : _press(t, 0.48),
        ripple: _ripple(t, 0.48),
        opacity: 1 - _seg(t, 0.66, 0.74),
      ),
    ],
  );
}

/// The counter opens every group; pick one to review it.
Widget _allGroups(double t) {
  final open = _seg(t, 0.36, 0.52, Curves.easeOutCubic) * (1 - _seg(t, 0.86, 0.97, Curves.easeInCubic));
  final picked = t > 0.74 && t < 0.86;
  final finger = _along(t, [
    (0.0, const Offset(170, 390)),
    (0.2, const Offset(42, 22)),
    (0.4, const Offset(42, 22)),
    (0.62, const Offset(148, 170)),
    (0.84, const Offset(170, 390)),
  ]);
  final glow = (0.5 + 0.5 * math.sin(t * math.pi * 10)) * (1 - _seg(t, 0.25, 0.32));
  return Stack(
    children: [
      ..._reviewChrome(chipGlow: glow * 0.8, keepLabel: 'Keep 1 of 3'),
      for (final (i, r) in _tiles(0).indexed) _tile(r, 4, i, mark: i == 0 ? _Mark.kept : _Mark.ring),
      Positioned(
        left: 0,
        right: 0,
        top: _h * (1 - open),
        height: _h,
        child: ColoredBox(
          color: Tones.paper,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _text('All groups', 13, Tones.ink, weight: FontWeight.w600),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    for (var g = 0; g < 9; g++)
                      Container(
                        width: 52,
                        height: 64,
                        foregroundDecoration: BoxDecoration(
                          border: Border.all(color: picked && g == 5 ? Tones.edge : Colors.transparent, width: 2.5),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: _shot(g + 1, 0, radius: 6),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      _finger(
        finger,
        press: _press(t, 0.3) + _press(t, 0.68),
        ripple: _ripple(t, 0.3) ?? _ripple(t, 0.68),
        opacity: 1 - _seg(t, 0.78, 0.86),
      ),
    ],
  );
}

/// Undo slides the previous group back, choices and all.
Widget _undo(double t) {
  final back = _seg(t, 0.48, 0.66, Curves.easeOutCubic) * (1 - _seg(t, 0.9, 1));
  final finger = _along(t, [
    (0.0, const Offset(170, 390)),
    (0.3, const Offset(184, 20)),
    (0.5, const Offset(184, 20)),
    (0.68, const Offset(170, 390)),
  ]);
  final glow = (0.5 + 0.5 * math.sin(t * math.pi * 10)) * (1 - _seg(t, 0.32, 0.4));
  return Stack(
    children: [
      ..._reviewChrome(count: back > 0.5 ? '3 of 35' : '4 of 35', undoGlow: glow * 0.8, keepLabel: 'Keep 1 of 3'),
      for (final (i, r) in _tiles(220 * back).indexed) _tile(r, 5, i, mark: i == 1 ? _Mark.kept : _Mark.ring),
      for (final (i, r) in _tiles(-220 * (1 - back)).indexed)
        _tile(r, 3, i, mark: i == 0 || i == 2 ? _Mark.kept : _Mark.ring),
      _finger(finger, press: _press(t, 0.42), ripple: _ripple(t, 0.42), opacity: 1 - _seg(t, 0.6, 0.68)),
    ],
  );
}
