import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:twinko/ui/companion.dart';
import 'package:twinko/ui/tutorial.dart';

void main() {
  testWidgets('Ko walks through every step, and the tour shows only once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(onPressed: () => Tutorial.showOnce(c), child: const Text('home')),
        ),
      ),
    );
    await tester.tap(find.text('home'));
    // Ko never stops breathing, so pump by time rather than settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Ko), findsOneWidget);
    expect(find.bySemanticsLabel('Step 1 of 7'), findsOneWidget);

    for (var i = 1; i < 7; i++) {
      await tester.tap(find.text('Next'));
      for (var k = 0; k < 30; k++) {
        await tester.pump(const Duration(milliseconds: 100)); // hop, land, talk
      }
      expect(find.bySemanticsLabel('Step ${i + 1} of 7'), findsOneWidget);
    }
    await tester.tap(find.text("Let's go"));
    for (var k = 0; k < 5; k++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(Ko), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool('tutorialSeen'), isTrue);

    await tester.tap(find.text('home'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Ko), findsNothing); // seen: not again
  });
}
