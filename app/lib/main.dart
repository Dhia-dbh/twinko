import 'package:material_ui/material_ui.dart';

import 'ui/home_screen.dart';

/// On desktop, `twinko <folder>` opens with that folder chosen.
void main(List<String> args) {
  runApp(TwinkoApp(folder: args.isEmpty ? null : args.first));
}

/// The one brand colour: the "keep" accent.
const _seed = Color(0xFF1F6F66);

ThemeData _theme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: b);
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0, centerTitle: false),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(visualDensity: VisualDensity.standard, tapTargetSize: MaterialTapTargetSize.padded),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class TwinkoApp extends StatelessWidget {
  const TwinkoApp({super.key, this.folder});

  final String? folder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TwinKO',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: HomeScreen(folder: folder),
    );
  }
}
