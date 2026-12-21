import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

enum KoMood { calm, happy, surprised }

/// Ko, the TwinKO mark come to life: the paper tile is its body, the round
/// eye the one it keeps, the X the twin it knocked out.  It breathes,
/// blinks, glances where it is told to [look], gets a mouth when [talking],
/// and wobbles like jelly when tapped.  Under reduced motion it holds still
/// but for its expressions.
class Ko extends StatefulWidget {
  const Ko({
    super.key,
    this.size = 88,
    this.talking = false,
    this.mood = KoMood.calm,
    this.look = Offset.zero,
    this.onTap,
  });

  final double size;
  final bool talking;
  final KoMood mood;

  /// Where it looks, each axis from -1 to 1.
  final Offset look;
  final VoidCallback? onTap;

  @override
  State<Ko> createState() => _KoState();
}

class _KoState extends State<Ko> with TickerProviderStateMixin {
  late final Ticker _ticker;
  final _clock = ValueNotifier<double>(0);
  final _rand = math.Random();
  double _nextBlink = 1.2;
  double _blinkAt = -10;

  /// Eyes follow [Ko.look] with a little lag, as eyes do.
  Offset _eyes = Offset.zero;

  late final _jiggle = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));
  bool _giggling = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  void _tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1e6;
    if (t >= _nextBlink) {
      _blinkAt = t;
      // Now and then a double blink.
      _nextBlink = t + (_rand.nextDouble() < 0.2 ? 0.28 : 2 + _rand.nextDouble() * 3.5);
    }
    _eyes = Offset.lerp(_eyes, widget.look, 0.12)!;
    _clock.value = t;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _jiggle.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _poke() {
    if (!MediaQuery.of(context).disableAnimations) _jiggle.forward(from: 0);
    setState(() => _giggling = true);
    Future.delayed(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _giggling = false);
    });
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return Semantics(
      label: 'Ko, your guide',
      button: widget.onTap != null,
      child: GestureDetector(
        onTap: _poke,
        behavior: HitTestBehavior.opaque,
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _KoPainter(
            repaint: Listenable.merge([_clock, _jiggle]),
            time: () => still ? 0 : _clock.value,
            blinkAt: () => _blinkAt,
            eyes: () => _eyes,
            jiggle: _jiggle,
            talking: widget.talking,
            mood: _giggling ? KoMood.happy : widget.mood,
            still: still,
          ),
        ),
      ),
    );
  }
}

class _KoPainter extends CustomPainter {
  _KoPainter({
    required Listenable repaint,
    required this.time,
    required this.blinkAt,
    required this.eyes,
    required this.jiggle,
    required this.talking,
    required this.mood,
    required this.still,
  }) : super(repaint: repaint);

  final double Function() time, blinkAt;
  final Offset Function() eyes;
  final Animation<double> jiggle;
  final bool talking, still;
  final KoMood mood;

  static final _ink = Paint()..color = Tones.ink;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time();
    // The mark's 256 grid; the body stands on y = 232.
    canvas.scale(size.width / 256);
    const foot = Offset(128, 232);

    // Breathing, a bounce in the voice, and the jelly wobble of a poke.
    final breath = still ? 0.0 : math.sin(t * 2 * math.pi / 2.6) * 0.018;
    final voice = talking && !still ? math.sin(t * 17) * 0.018 : 0.0;
    final j = jiggle.value;
    final wobble = j == 0 || j == 1 ? 0.0 : math.sin(j * math.pi * 5) * (1 - j) * 0.16;
    final sy = 1 + breath + voice - wobble;
    final sx = 1 - breath * 0.6 - voice * 0.6 + wobble;
    final look = eyes();

    canvas.save();
    canvas.translate(foot.dx, foot.dy);
    canvas.rotate(look.dx * 0.035);
    canvas.scale(sx, sy);
    canvas.translate(-foot.dx, -foot.dy);

    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(24, 24, 208, 208), const Radius.circular(56));
    // A film-dark rim: unseen on the dark ground, it keeps Ko apart from the
    // paper speech bubble it leaps in front of.
    canvas.drawRRect(
      body.inflate(5),
      Paint()
        ..color = Tones.film
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10,
    );
    canvas.drawRRect(body, Paint()..color = Tones.paper);

    // The face turns towards where it looks.
    final face = Offset(look.dx * 9, look.dy * 7);
    final dt = t - blinkAt();
    final shut = still || dt < 0 || dt > 0.16 ? 0.0 : math.sin(dt / 0.16 * math.pi);

    if (mood == KoMood.happy) {
      _cheeks(canvas, face);
    }
    _roundEye(canvas, const Offset(90, 122) + face, shut, look);
    _xEye(canvas, const Offset(166, 122) + face, shut, t);
    _mouth(canvas, const Offset(128, 182) + face, t);
    canvas.restore();
  }

  void _cheeks(Canvas canvas, Offset face) {
    final blush = Paint()..color = Tones.pencil.withValues(alpha: 0.28);
    canvas.drawOval(Rect.fromCenter(center: const Offset(66, 168) + face, width: 34, height: 18), blush);
    canvas.drawOval(Rect.fromCenter(center: const Offset(190, 168) + face, width: 34, height: 18), blush);
  }

  void _roundEye(Canvas canvas, Offset c, double shut, Offset look) {
    if (mood == KoMood.happy) {
      // ^ : a smiling squint.
      final arc = Path()
        ..moveTo(c.dx - 22, c.dy + 8)
        ..quadraticBezierTo(c.dx, c.dy - 22, c.dx + 22, c.dy + 8);
      canvas.drawPath(
        arc,
        Paint()
          ..color = Tones.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 13
          ..strokeCap = StrokeCap.round,
      );
      return;
    }
    final r = mood == KoMood.surprised ? 31.0 : 27.0;
    final ry = math.max(3.0, r * (1 - shut * 0.92));
    canvas.drawOval(Rect.fromCenter(center: c, width: r * 2, height: ry * 2), _ink);
    if (shut < 0.5) {
      // A glint that drifts with the gaze.
      canvas.drawCircle(c + Offset(-9 + look.dx * 5, -10 + look.dy * 4), 6.5, Paint()..color = Tones.paper);
    }
  }

  void _xEye(Canvas canvas, Offset c, double shut, double t) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    // A twitch while talking, a slow sway otherwise.
    canvas.rotate(still ? 0 : (talking ? math.sin(t * 9) * 0.12 : math.sin(t * 0.9) * 0.04));
    final grow = mood == KoMood.surprised ? 1.12 : 1.0;
    canvas.scale(grow, grow * (1 - shut * 0.7));
    final pen = Paint()
      ..color = Tones.ink
      ..strokeWidth = 22
      ..strokeCap = StrokeCap.round;
    const h = 21.0;
    canvas.drawLine(const Offset(-h, -h), const Offset(h, h), pen);
    canvas.drawLine(const Offset(h, -h), const Offset(-h, h), pen);
    canvas.restore();
  }

  void _mouth(Canvas canvas, Offset c, double t) {
    if (talking) {
      // Syllables: two rhythms beating against each other.
      final open = still ? 0.5 : 0.3 + 0.7 * (math.sin(t * 11) * math.sin(t * 3.7 + 1)).abs();
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: 30 - open * 6, height: 6 + 20 * open),
          const Radius.circular(14),
        ),
        _ink,
      );
    } else if (mood == KoMood.happy) {
      final smile = Path()
        ..moveTo(c.dx - 20, c.dy - 6)
        ..quadraticBezierTo(c.dx, c.dy + 16, c.dx + 20, c.dy - 6);
      canvas.drawPath(
        smile,
        Paint()
          ..color = Tones.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..strokeCap = StrokeCap.round,
      );
    } else if (mood == KoMood.surprised) {
      canvas.drawOval(Rect.fromCenter(center: c, width: 18, height: 22), _ink);
    }
  }

  @override
  bool shouldRepaint(_KoPainter old) => old.talking != talking || old.mood != mood || old.still != still;
}

/// Ko on a floor it hops along: give it a new [x] (0 = left edge, 1 = right)
/// and it crouches, leaps in an arc stretched by speed, and lands with a
/// squash that springs back.  A new [bounce] makes it hop on the spot.
class KoLane extends StatefulWidget {
  const KoLane({super.key, required this.x, required this.ko, this.bounce = 0, this.size = 88, this.onLanded});

  final double x;
  final int bounce;
  final double size;
  final Widget ko;
  final VoidCallback? onLanded;

  /// How high it leaps, as a share of its size.
  static const leap = 0.55;

  @override
  State<KoLane> createState() => _KoLaneState();
}

class _KoLaneState extends State<KoLane> with SingleTickerProviderStateMixin {
  late final _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 720), value: 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onLanded?.call();
    });
  late double _from = widget.x, _to = widget.x;
  double _height = 1;

  @override
  void didUpdateWidget(KoLane old) {
    super.didUpdateWidget(old);
    if (old.x != widget.x || old.bounce != widget.bounce) {
      _from = _xAt(_hop.value);
      _to = widget.x;
      // A short trip is a small hop.
      _height = old.x == widget.x ? 0.5 : (0.6 + (_to - _from).abs()).clamp(0.6, 1.2);
      if (MediaQuery.of(context).disableAnimations) {
        _hop.value = 1;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onLanded?.call();
        });
      } else {
        _hop.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _hop.dispose();
    super.dispose();
  }

  static double _seg(double u, double a, double b) => ((u - a) / (b - a)).clamp(0.0, 1.0);

  double _xAt(double u) => _from + (_to - _from) * Curves.easeInOut.transform(_seg(u, 0.18, 0.82));

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final rise = s * KoLane.leap;
    // No room is kept for the leap: Ko jumps over what sits above it.
    return SizedBox(
      height: s + 10,
      child: LayoutBuilder(
        builder: (_, c) => AnimatedBuilder(
          animation: _hop,
          builder: (_, child) {
            final u = _hop.value;
            double sx = 1, sy = 1, lift = 0;
            if (u < 0.18) {
              // Crouch.
              final p = math.sin(_seg(u, 0, 0.18) * math.pi / 2);
              sx = 1 + 0.18 * p;
              sy = 1 - 0.22 * p;
            } else if (u < 0.82) {
              // Airborne: stretched while fast, round at the top.
              final q = _seg(u, 0.18, 0.82);
              lift = math.sin(q * math.pi) * rise * _height;
              final speed = (2 * q - 1).abs();
              sy = 1 + 0.16 * speed;
              sx = 1 - 0.11 * speed;
            } else {
              // Land: squash, then spring back past round and settle.
              final r = _seg(u, 0.82, 1);
              final squash = math.exp(-4 * r) * math.cos(2.5 * math.pi * r);
              sy = 1 - 0.24 * squash;
              sx = 1 + 0.2 * squash;
            }
            final left = (c.maxWidth - s) * _xAt(u);
            final air = lift / (rise * 1.2);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // Its shadow shrinks and fades as it rises.
                Positioned(
                  left: left + s * 0.15 + s * 0.15 * air,
                  width: s * 0.7 * (1 - 0.4 * air),
                  bottom: 2,
                  height: 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35 * (1 - 0.6 * air)),
                      borderRadius: const BorderRadius.all(Radius.elliptical(100, 10)),
                    ),
                  ),
                ),
                Positioned(
                  left: left,
                  bottom: 6 + lift,
                  width: s,
                  height: s,
                  child: Transform(
                    alignment: Alignment.bottomCenter,
                    transform: Matrix4.diagonal3Values(sx, sy, 1),
                    child: child,
                  ),
                ),
              ],
            );
          },
          child: widget.ko,
        ),
      ),
    );
  }
}
