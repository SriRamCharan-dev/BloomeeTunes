import 'package:Bloomee/screens/widgets/afterglow_launch_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('launch intro renders smoothly and unmounts after completion',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AfterglowLaunchIntro(
          child: Scaffold(body: Text('Listen Now Home')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Listen Now Home'), findsOneWidget);
    // Mid-animation frame renders cleanly with zero errors.
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('bloomee'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // After 1.5s intro completes and removes its overlay entirely.
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pump();
    expect(find.text('bloomee'), findsNothing);
    expect(find.text('Listen Now Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('boot splash updates stage label smoothly', (tester) async {
    final stage = ValueNotifier('Starting audio engine');
    addTearDown(stage.dispose);
    await tester.pumpWidget(
      MaterialApp(home: AfterglowBootSplash(stage: stage)),
    );
    expect(find.text('Starting audio engine'), findsOneWidget);
    stage.value = 'Opening music library';
    await tester.pump();
    expect(find.text('Opening music library'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
