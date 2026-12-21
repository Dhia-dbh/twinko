import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../core/photo.dart';
import '../sources/photo_source.dart';
import 'brand.dart';

/// A strip of film frames marked like a photographer's contact sheet: the
/// kept photos circled in grease pencil, their twins crossed out.  Frames
/// keep the width of a four-frame strip, so a pair is not blown up.  It
/// draws no ground of its own: place it on [Tones.strip].
class ContactStrip extends StatefulWidget {
  const ContactStrip({
    super.key,
    required this.photos,
    required this.keep,
    required this.source,
    required this.legend,
    required this.trailing,
    this.trashedImage,
  });

  /// The photos shown, at most [slots].
  final List<Photo> photos;

  /// Indexes into [photos] that are kept.
  final Set<int> keep;
  final PhotoSource source;

  /// Edge print under the frames, left and right.
  final String legend, trailing;

  /// Where a trashed photo is shown from, since its file is gone.
  final ImageProvider Function(Photo)? trashedImage;

  static const slots = 4;

  @override
  State<ContactStrip> createState() => _ContactStripState();
}

class _ContactStripState extends State<ContactStrip> with SingleTickerProviderStateMixin {
  late final _marks = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _marks.value = 1;
    } else if (_marks.value == 0) {
      _marks.forward();
    }
  }

  @override
  void dispose() {
    _marks.dispose();
    super.dispose();
  }

  /// "2041" from IMG_2041.jpg; the frame position when a name has no number.
  static String _frameNumber(Photo p, int i) {
    final m = RegExp(r'(\d+)(?!.*\d)').firstMatch(p.name);
    if (m == null) return '${i + 1}A';
    final d = m.group(1)!;
    return d.length > 4 ? d.substring(d.length - 4) : d;
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos.take(ContactStrip.slots).toList();
    final edge = mono(11, color: Tones.edge);

    // Every slot is drawn, so twins share one scale whatever their number;
    // slots past the photos stay unexposed.
    Widget row(Widget Function(int i) cell, Widget blank) => Row(
      children: [
        for (var i = 0; i < ContactStrip.slots; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: i < photos.length ? cell(i) : blank),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: row(
            (i) => Text(_frameNumber(photos[i], i), style: edge, maxLines: 1, overflow: TextOverflow.clip),
            const SizedBox.shrink(),
          ),
        ),
        const SizedBox(height: 8),
        row(
          (i) => _frame(photos[i], i),
          AspectRatio(
            aspectRatio: 3 / 4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Tones.blankFrame, borderRadius: BorderRadius.circular(4)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(widget.legend, style: edge, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 12),
            Text(widget.trailing, style: edge),
          ],
        ),
      ],
    );
  }

  double _strike(int i) => _strikeAt(_marks.value, i);

  Widget _frame(Photo p, int i) {
    final kept = widget.keep.contains(i);
    return Semantics(
      label: '${p.name}, ${kept ? 'kept' : 'trashed'}',
      image: true,
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: AnimatedBuilder(
                animation: _marks,
                // a trashed twin fades back once it is struck through
                builder: (_, child) => Opacity(opacity: kept ? 1 : 1 - 0.4 * _strike(i), child: child),
                child: Image(
                  image: !kept && widget.trashedImage != null
                      ? widget.trashedImage!(p)
                      : widget.source.image(p, size: 400),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const ColoredBox(color: Tones.blankFrame),
                ),
              ),
            ),
            if (kept)
              Positioned(
                left: -3,
                right: -3,
                top: -4,
                bottom: -6,
                child: CustomPaint(painter: _CirclePainter(_marks, seed: i)),
              )
            else
              Positioned.fill(child: CustomPaint(painter: _CrossPainter(_marks, i))),
          ],
        ),
      ),
    );
  }
}

/// Progress of the cross on frame [i]: crosses follow the circle in turn.
double _strikeAt(double t, int i) => ((t - 0.45 - 0.12 * i) / 0.3).clamp(0.0, 1.0);

Paint _pencil(double width) => Paint()
  ..color = Tones.pencil
  ..style = PaintingStyle.stroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..strokeWidth = width;

/// A grease-pencil loop: one pass round the frame that overshoots its start.
class _CirclePainter extends CustomPainter {
  _CirclePainter(this.t, {required this.seed}) : super(repaint: t);
  final Animation<double> t;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Curves.easeOutCubic.transform((t.value / 0.5).clamp(0.0, 1.0));
    if (p == 0) return;
    final c = size.center(Offset.zero);
    final rx = size.width / 2, ry = size.height / 2;
    final path = Path();
    const start = -1.9, sweep = 2 * math.pi + 0.55;
    for (var k = 0; k <= 64; k++) {
      final a = start + sweep * k / 64;
      // a slightly lopsided hand: wider on one side, drifting outwards
      final wobble = 1 + 0.025 * math.sin(2 * a + seed) + 0.04 * k / 64;
      final pt = c + Offset(math.cos(a) * rx * wobble, math.sin(a) * ry * wobble);
      k == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    final PathMetric m = path.computeMetrics().first;
    canvas.drawPath(m.extractPath(0, m.length * p), _pencil(math.max(2.5, size.width * 0.025)));
  }

  @override
  bool shouldRepaint(_CirclePainter old) => false;
}

/// Two quick strokes across a frame.
class _CrossPainter extends CustomPainter {
  _CrossPainter(this.t, this.i) : super(repaint: t);
  final Animation<double> t;
  final int i;

  @override
  void paint(Canvas canvas, Size size) {
    final v = ((t.value - 0.45 - 0.12 * i) / 0.3).clamp(0.0, 1.0);
    if (v == 0) return;
    final w = size.width, h = size.height;
    final pen = _pencil(math.max(2.5, w * 0.025));
    final s1 = (v * 2).clamp(0.0, 1.0), s2 = (v * 2 - 1).clamp(0.0, 1.0);
    final a0 = Offset(w * 0.2, h * 0.3), a1 = Offset(w * 0.82, h * 0.72);
    final b0 = Offset(w * 0.8, h * 0.28), b1 = Offset(w * 0.22, h * 0.7);
    canvas.drawLine(a0, Offset.lerp(a0, a1, s1)!, pen);
    if (s2 > 0) canvas.drawLine(b0, Offset.lerp(b0, b1, s2)!, pen);
  }

  @override
  bool shouldRepaint(_CrossPainter old) => false;
}
