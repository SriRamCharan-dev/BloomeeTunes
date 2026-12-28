import 'package:Bloomee/screens/widgets/wave_seek_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final seeks = <Duration>[];
  setUp(seeks.clear);
  Widget bar({int seconds = 100}) => MaterialApp(
      home: Scaffold(
          body: Center(
              child: SizedBox(
                  width: 300,
                  child: WaveSeekBar(
                      elapsed: const Duration(seconds: 65),
                      total: Duration(seconds: seconds),
                      onSeek: seeks.add)))));
  testWidgets('tap seeks by position, drag clamps and commits once on release',
      (tester) async {
    await tester.pumpWidget(bar());
    expect(find.text('1:05'), findsOneWidget);
    final origin =
        tester.getTopLeft(find.byType(WaveSeekBar)) + const Offset(0, 25);
    await tester.tapAt(origin + const Offset(75, 0));
    expect(seeks, [const Duration(seconds: 25)]);
    final drag = await tester.startGesture(origin + const Offset(80, 0));
    await drag.moveBy(const Offset(45, 0));
    await drag.moveTo(origin + const Offset(330, 0));
    await tester.pump();
    expect(find.text('1:40'), findsOneWidget);
    expect(seeks, hasLength(1));
    await drag.up();
    expect(seeks.last, const Duration(seconds: 100));
    expect(seeks, hasLength(2));
  });
  testWidgets('live stream shows time and ignores seeking', (tester) async {
    await tester.pumpWidget(bar(seconds: 0));
    expect(find.text('1:05'), findsOneWidget);
    await tester.tap(find.byType(WaveSeekBar));
    await tester.drag(find.byType(WaveSeekBar), const Offset(100, 0));
    expect(seeks, isEmpty);
  });
}
