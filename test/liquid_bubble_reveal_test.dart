import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('LiquidBubbleReveal stays offstage when closed and blooms on open',
      (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 640),
      reverseDuration: const Duration(milliseconds: 520),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            height: 620,
            child: LiquidBubbleReveal(
              animation: controller,
              origin: Alignment.topRight,
              child: const Text('Up Next Queue'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Up Next Queue'), findsNothing);

    controller.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('Up Next Queue'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 520));
    expect(find.text('Up Next Queue'), findsOneWidget);
    // Settled open: no outer rectangular CustomPaint rim or ClipPath remains.
    expect(find.byType(ClipPath), findsNothing);
    expect(tester.takeException(), isNull);

    // Reverse cleanly retracts back into offstage droplet.
    controller.reverse();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 580));
    expect(find.text('Up Next Queue'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
