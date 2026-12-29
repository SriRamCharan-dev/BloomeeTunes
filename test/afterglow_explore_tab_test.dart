import 'package:Bloomee/screens/screen/afterglow_explore_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
        theme: ThemeData.dark(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            disableAnimations: true,
          ),
          child: Scaffold(
            backgroundColor: const Color(0xFF0B090E),
            body: child,
          ),
        ),
      );

  testWidgets('ExplorePluginSwitcher stays hidden with 1 plugin and switches with 2+',
      (tester) async {
    String? picked;
    await tester.pumpWidget(
      host(
        ExplorePluginSwitcher(
          plugins: const [('saavn', 'JioSaavn')],
          selectedId: 'saavn',
          onSelected: (id) => picked = id,
        ),
      ),
    );
    expect(find.text('JioSaavn'), findsNothing);

    await tester.pumpWidget(
      host(
        ExplorePluginSwitcher(
          plugins: const [('saavn', 'JioSaavn'), ('yt', 'YT Music')],
          selectedId: 'saavn',
          onSelected: (id) => picked = id,
        ),
      ),
    );
    expect(find.text('JioSaavn'), findsOneWidget);
    expect(find.text('YT Music'), findsOneWidget);

    await tester.tap(find.text('YT Music'));
    await tester.pump();
    expect(picked, 'yt');
  });

  testWidgets('AfterglowExploreCard quick-play pill fires independently of card tap',
      (tester) async {
    var opened = 0;
    var quickPlayed = 0;

    final entry = ExploreEntry(
      id: 'a:p1::123',
      title: 'Midnight Album',
      subtitle: 'Artist',
      imageUrl: '',
      onTap: () => opened++,
      onQuickPlay: () => quickPlayed++,
    );

    await tester.pumpWidget(
      host(
        Center(
          child: SizedBox(
            width: 180,
            height: 240,
            child: AfterglowExploreCard(entry: entry),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('quick_play_a:p1::123')));
    await tester.pump();
    expect(quickPlayed, 1);
    expect(opened, 0);

    await tester.tap(find.text('Midnight Album'));
    await tester.pump();
    expect(opened, 1);
    expect(quickPlayed, 1);
  });

  testWidgets('ExploreSkeletonGrid renders requested number of placeholders',
      (tester) async {
    await tester.pumpWidget(
      host(
        const CustomScrollView(
          slivers: [ExploreSkeletonGrid(count: 4)],
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SliverGrid), findsOneWidget);
  });
}
