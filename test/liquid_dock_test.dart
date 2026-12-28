import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Glass can switch to solid without replacing its controls',
      (tester) async {
    addTearDown(() => LiquidSurface.reduceTransparency.value = false);
    var pressed = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: LiquidSurface(
                child: IconButton(
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () => pressed = true)))));
    final button = find.byIcon(Icons.play_arrow);
    final original = tester.element(button);
    expect(tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isTrue);
    LiquidSurface.reduceTransparency.value = true;
    await tester.pump();
    expect(tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse);
    expect(tester.element(button), same(original));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(pressed, isTrue);
  });

  testWidgets('High contrast and reduced motion disable blur and flex',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(highContrast: true, disableAnimations: true),
            child: LiquidSurface(child: SizedBox(width: 240, height: 60)))));
    final finger =
        await tester.startGesture(tester.getCenter(find.byType(LiquidSurface)));
    await tester.pump();
    expect(tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    await finger.up();
    await tester.pumpAndSettle();
  });

  for (final rtl in [false, true]) {
    testWidgets('Compact dock tap, scrub and cancel rtl=$rtl', (tester) async {
      var index = 0;
      final history = <int>[];
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: MediaQuery(
                  data: MediaQueryData(
                      disableAnimations: rtl,
                      highContrast: rtl,
                      textScaler: const TextScaler.linear(2)),
                  child: Directionality(
                      textDirection:
                          rtl ? TextDirection.rtl : TextDirection.ltr,
                      child: SizedBox(
                          width: 300,
                          child: StatefulBuilder(
                              builder: (_, update) => LiquidDock(
                                      labels: const [
                                        'Home',
                                        'Library',
                                        'Search',
                                        'Local',
                                        'Downloaded music'
                                      ],
                                      selected: index,
                                      onSelect: (i) => update(() {
                                            history.add(i);
                                            index = i;
                                          })))))))));
      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(history, [2]);
      final start = tester.getCenter(find.text('Search'));
      final end = tester.getCenter(find.text('Downloaded music'));
      for (final cancel in [true, false]) {
        final finger = await tester.startGesture(start);
        await finger.moveTo((start + end) / 2);
        await tester.pump();
        await finger.moveTo(end);
        await tester.pump();
        expect(history, [2]);
        if (cancel) {
          await finger.cancel();
        } else {
          await finger.up();
        }
        await tester.pumpAndSettle();
        expect(history, cancel ? [2] : [2, 4]);
      }
    });
  }
}
