import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/screens/screen/explore_screen.dart';
import 'package:Bloomee/screens/screen/home/my_mix_hero.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

PersonalMixResult _sampleMix() => PersonalMixResult(
      dayPart: DayPart.night,
      contextLine: 'Based on your Late Night plays',
      tracks: [
        for (var i = 0; i < 4; i++)
          Track(
            id: 'p1::t$i',
            title: 'Song $i',
            artists: const [ArtistSummary(id: 'a', name: 'Artist')],
            thumbnail: const Artwork(url: '', layout: ImageLayout.square),
            isExplicit: false,
          ),
      ],
    );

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
            body: Center(child: child),
          ),
        ),
      );

  testWidgets('MyMixHero Play and Shuffle fire independently from body tap',
      (tester) async {
    var plays = 0;
    var shuffles = 0;
    var opens = 0;

    await tester.pumpWidget(
      host(
        MyMixHero(
          mix: _sampleMix(),
          onPlay: () => plays++,
          onShuffle: () => shuffles++,
          onOpen: () => opens++,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('LATE NIGHT'), findsOneWidget);
    expect(find.text('My Mix'), findsOneWidget);
    expect(find.text('Based on your Late Night plays'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('my_mix_play_button')));
    await tester.pump();
    expect(plays, 1);
    expect(shuffles, 0);
    expect(opens, 0);

    await tester.tap(find.byKey(const ValueKey('my_mix_shuffle_button')));
    await tester.pump();
    expect(plays, 1);
    expect(shuffles, 1);
    expect(opens, 0);

    await tester.tap(find.text('My Mix'));
    await tester.pump();
    expect(opens, 1);
  });

  testWidgets('MyMixHeroSkeleton reserves at least hero minHeight',
      (tester) async {
    await tester.pumpWidget(host(const MyMixHeroSkeleton()));
    final skeletonSize = tester.getSize(find.byType(MyMixHeroSkeleton));
    expect(skeletonSize.height, greaterThanOrEqualTo(MyMixHero.minHeight));

    await tester.pumpWidget(
      host(
        MyMixHero(
          mix: _sampleMix(),
          onPlay: () {},
          onShuffle: () {},
          onOpen: () {},
        ),
      ),
    );
    final heroSize = tester.getSize(find.byType(MyMixHero));
    expect((heroSize.height - skeletonSize.height).abs(), lessThanOrEqualTo(16));
  });

  testWidgets('ListenNowColdStartCard triggers Explore CTA', (tester) async {
    var explored = 0;
    await tester.pumpWidget(
      host(ListenNowColdStartCard(onExploreTap: () => explored++)),
    );

    expect(find.text('Listen Now adapts as you play'), findsOneWidget);
    await tester.tap(find.text('Explore music'));
    await tester.pump();
    expect(explored, 1);
  });
}
