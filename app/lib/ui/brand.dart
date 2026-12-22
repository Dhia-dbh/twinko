import 'package:material_ui/material_ui.dart';

/// The contact-sheet world: film-black ground, paper text, amber edge print
/// and a red grease pencil for the keep circle and the crosses.
abstract final class Tones {
  static const film = Color(0xFF0F0F10);
  static const paper = Color(0xFFF4F1EA);
  static const ink = Color(0xFF161616);

  /// The strip itself stays film-black in both themes, like a print's rebate.
  static const strip = Color(0xFF1D1D1F);
  static const blankFrame = Color(0xFF2A2A2C);

  /// Muted text on film-black, whatever the theme.
  static const filmMuted = Color(0xFFA6A299);
  static const edge = Color(0xFFE8A33D);
  static const pencil = Color(0xFFE23B2E);
}

/// Edge print and measured figures.
TextStyle mono(double size, {Color? color}) => TextStyle(
  fontFamily: 'JetBrainsMono',
  fontSize: size,
  height: 1.3,
  color: color,
  fontVariations: const [FontVariation('wght', 500)],
  fontFeatures: const [FontFeature.tabularFigures()],
);

ThemeData twinkoTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF6E665A),
        brightness: b,
        dynamicSchemeVariant: DynamicSchemeVariant.neutral,
      ).copyWith(
        surface: dark ? Tones.film : Tones.paper,
        onSurface: dark ? Tones.paper : Tones.ink,
        onSurfaceVariant: dark ? Tones.filmMuted : const Color(0xFF5E5A52),
        surfaceContainerLowest: dark ? const Color(0xFF0B0B0C) : const Color(0xFFF8F6F1),
        surfaceContainerLow: dark ? const Color(0xFF161617) : const Color(0xFFEEEAE1),
        surfaceContainer: dark ? Tones.strip : const Color(0xFFE8E4DA),
        surfaceContainerHigh: dark ? const Color(0xFF262628) : const Color(0xFFE2DDD2),
        surfaceContainerHighest: dark ? const Color(0xFF2F2F31) : const Color(0xFFDBD6CA),
        primary: dark ? Tones.paper : Tones.ink,
        onPrimary: dark ? Tones.film : Tones.paper,
        secondaryContainer: dark ? const Color(0xFF2F2F31) : const Color(0xFFE2DDD2),
        onSecondaryContainer: dark ? Tones.paper : Tones.ink,
        outline: dark ? const Color(0xFF5A5850) : const Color(0xFF8A857A),
        outlineVariant: dark ? const Color(0xFF2E2E30) : const Color(0xFFD6D0C4),
        error: dark ? const Color(0xFFFF6B5E) : const Color(0xFFB3261E),
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0, centerTitle: false),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.padded),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// The TwinKO mark, Ko's face: one eye smiling, its twin knocked out.
class TwinkoMark extends StatelessWidget {
  const TwinkoMark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return CustomPaint(size: Size.square(size), painter: _MarkPainter(s.onSurface, s.surface));
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink, this.ground);
  final Color ink, ground;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on the 256 grid of brand/logo/ko-icon.svg.
    canvas.scale(size.width / 256);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(24, 24, 208, 208), const Radius.circular(56)),
      Paint()..color = ink,
    );
    final blush = Paint()..color = Tones.pencil.withValues(alpha: .34);
    canvas.drawOval(const Rect.fromLTWH(49, 159, 34, 18), blush);
    canvas.drawOval(const Rect.fromLTWH(173, 159, 34, 18), blush);
    Paint line(double width) => Paint()
      ..color = ground
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    canvas.drawPath(
      Path()
        ..moveTo(68, 130)
        ..quadraticBezierTo(90, 100, 112, 130),
      line(15),
    );
    canvas.drawLine(const Offset(145, 101), const Offset(187, 143), line(23));
    canvas.drawLine(const Offset(187, 101), const Offset(145, 143), line(23));
    canvas.drawPath(
      Path()
        ..moveTo(108, 176)
        ..quadraticBezierTo(128, 198, 148, 176),
      line(11),
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink || old.ground != ground;
}
