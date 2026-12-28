import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/screens/widgets/listening_dna_card.dart';
import 'package:Bloomee/services/player/buds_auto_switch.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Track _t(String title, String artist) => Track(
      id: 'p::$title',
      title: title,
      artists: [ArtistSummary(id: artist, name: artist)],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  test('ListeningDna computes mood, streak, discovery ratio, and top artists',
      () {
    final now = DateTime(2026, 12, 28, 23, 0);
    final plays = <(Track, DateTime)>[
      (_t('Song A', 'Alpha'), DateTime(2026, 12, 28, 22, 15)),
      (_t('Song B', 'Alpha'), DateTime(2026, 12, 27, 23, 30)),
      (_t('Song A', 'Alpha'), DateTime(2026, 12, 26, 23, 0)),
      (_t('Song C', 'Beta'), DateTime(2026, 12, 26, 9, 0)),
    ];
    final dna = ListeningDna.compute(plays: plays, favoriteCount: 7, now: now);
    expect(dna.topMood, DayPart.night);
    expect(dna.moodHeadline, 'Late Night Listener');
    expect(dna.streakDays, 3);
    expect(dna.totalPlays, 4);
    expect(dna.favoriteCount, 7);
    expect(dna.discoveryPercent, 75); // 3 unique / 4 total
    expect(dna.topArtists.first.$1, 'Alpha');
    expect(dna.topArtists.first.$2, 3);
  });

  test('BudsAutoProfile parses ids safely with Balanced fallback', () {
    expect(BudsAutoProfile.fromId('bass'), BudsAutoProfile.bass);
    expect(BudsAutoProfile.fromId('device'), BudsAutoProfile.device);
    expect(BudsAutoProfile.fromId('unknown'), BudsAutoProfile.balanced);
  });

  testWidgets('ListeningDnaCard renders mood headline, streak, and top artists',
      (tester) async {
    final dna = ListeningDna.compute(
      plays: [
        (_t('Evergreen', 'Soft Signal'), DateTime(2026, 12, 28, 23, 0)),
        (_t('Eclipse', 'Lunar Static'), DateTime(2026, 12, 27, 22, 0)),
      ],
      favoriteCount: 5,
      now: DateTime(2026, 12, 28, 23, 30),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningDnaCard(future: Future.value(dna)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('LISTENING DNA'), findsOneWidget);
    expect(find.text('Late Night Listener'), findsOneWidget);
    expect(find.text('2d streak'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Soft Signal'), findsOneWidget);
  });
}
