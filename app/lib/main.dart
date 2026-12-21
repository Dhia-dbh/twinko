import 'package:material_ui/material_ui.dart';

import 'ui/brand.dart';
import 'ui/format.dart';
import 'ui/home_screen.dart';

/// On desktop, `twinko <folder>` opens with that folder chosen.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Clock.load();
  runApp(TwinkoApp(folder: args.isEmpty ? null : args.first));
}

class TwinkoApp extends StatelessWidget {
  const TwinkoApp({super.key, this.folder});

  final String? folder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TwinKO',
      debugShowCheckedModeBanner: false,
      theme: twinkoTheme(Brightness.light),
      darkTheme: twinkoTheme(Brightness.dark),
      home: HomeScreen(folder: folder),
    );
  }
}
