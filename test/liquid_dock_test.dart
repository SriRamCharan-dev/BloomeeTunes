import 'package:Bloomee/screens/widgets/global_footer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
                      textScaler: TextScaler.linear(2)),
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
