import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/listening_dna_card.dart';
import 'package:Bloomee/services/player/buds_auto_switch.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Track _t(String title, String artist, {String artUrl = ''}) => Track(
      id: 'p::$artist::$title',
      title: title,
      artists: [ArtistSummary(id: artist, name: artist)],
      thumbnail: Artwork(url: artUrl, layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  test(
      'ListeningDna uses exact time windows, artist recency tie-break, streaks, and artist-first discovery',
      () {
    final now = DateTime(2026, 12, 28, 12, 0);
    // No play today, played yesterday + day before -> active current streak = 2.
    // Older run of 3 days -> best streak = 3.
    final plays = <(Track, DateTime)>[
      (_t('Track 1', 'Alpha', artUrl: 'https://a.test/1.jpg'),
          DateTime(2026, 12, 27, 23, 30)),
      (_t('Track 2', 'Alpha', artUrl: 'https://a.test/2.jpg'),
          DateTime(2026, 12, 26, 17, 30)), // 17:30 -> noon–6 PM window
      (_t('Track 3', 'Beta'), DateTime(2026, 12, 27, 22, 15)),
      (_t('Track 4', 'Beta'), DateTime(2026, 12, 22, 9, 0)),
      (_t('Track 5', 'Gamma'), DateTime(2026, 12, 21, 18, 30)),
      (_t('Track 6', 'Delta'), DateTime(2026, 12, 20, 14, 0)),
    ];
    final dna = ListeningDna.compute(plays: plays, favoriteCount: 99, now: now);

    // Mood windows: morning=1, afternoon=2 (17:30 + 14:00), evening=1, night=2.
    // Night (2026-12-27 23:30) is more recent than afternoon (2026-12-26 17:30).
    expect(dna.windowCounts, [1, 2, 1, 2]);
    expect(dna.topMood, DnaMoodWindow.night);
    expect(dna.moodHeadline, 'Late Night Listener');

    // Streaks: current=2 (active via yesterday), best=3 (Dec 20, 21, 22).
    expect(dna.streakDays, 2);
    expect(dna.bestStreakDays, 3);
    expect(dna.lastSevenDays.length, 7);
    expect(dna.lastSevenDays.last.isToday, isTrue);
    expect(dna.lastSevenDays.last.listened, isFalse);

    // Discovery: 4 distinct artists / 6 total plays = 67% (new track from Alpha
    // counts as returning play, NOT discovery).
    expect(dna.distinctArtistCount, 4);
    expect(dna.firstPlays, 4);
    expect(dna.returningPlays, 2);
    expect(dna.discoveryPercent, 67);

    // Top 3 artists ranked by plays, tie broken by recency:
    // Alpha (23:30) > Beta (22:15) > Gamma (Dec 21).
    expect(dna.topArtists.length, 3);
    expect(dna.topArtists[0].name, 'Alpha');
    expect(dna.topArtists[0].plays, 2);
    expect(dna.topArtists[0].artworkUrl, 'https://a.test/1.jpg');
    expect(dna.topArtists[1].name, 'Beta');
    expect(dna.topArtists[1].plays, 2);
    expect(dna.topArtists[2].name, 'Gamma');
    expect(dna.topArtists[2].plays, 1);
  });

  test('ListeningDna.demo matches 13 plays across 4 artists and 31% discovery',
      () {
    final dna = ListeningDna.demo(now: DateTime(2026, 12, 28, 21, 0));
    expect(dna.isDemo, isTrue);
    expect(dna.totalPlays, 13);
    expect(dna.distinctArtistCount, 4);
    expect(dna.firstPlays, 4);
    expect(dna.returningPlays, 9);
    expect(dna.discoveryPercent, 31);
    expect(dna.streakDays, 4);
    expect(dna.bestStreakDays, 5);
    expect(dna.topMood, DnaMoodWindow.night);
    expect(dna.topArtists.map((a) => (a.name, a.plays)).toList(), [
      ('Soft Signal', 5),
      ('Lunar Static', 4),
      ('Glass Harbor', 2), // tied with Velvet Echo (2), played more recently
    ]);
  });

  test('BudsAutoProfile parses ids safely with Balanced fallback', () {
    expect(BudsAutoProfile.fromId('bass'), BudsAutoProfile.bass);
    expect(BudsAutoProfile.fromId('device'), BudsAutoProfile.device);
    expect(BudsAutoProfile.fromId('unknown'), BudsAutoProfile.balanced);
  });

  for (final (label, width) in const [
    ('narrow phone', 320.0),
    ('phone', 430.0),
    ('desktop', 820.0),
  ]) {
    testWidgets('ListeningDnaCard renders cleanly on $label ($width px)',
        (tester) async {
      final demo = ListeningDna.demo(now: DateTime(2026, 12, 28, 21, 0));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme().defaultThemeData,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: SizedBox(
                  width: width,
                  child: ListeningDnaCard(future: Future.value(demo)),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('LISTENING DNA'), findsOneWidget);
      expect(find.text('Demo insights'), findsOneWidget);
      expect(find.text('Late Night Listener'), findsOneWidget);
      expect(find.text('Soft Signal'), findsOneWidget);
      expect(find.text('5 plays'), findsOneWidget);
      expect(find.text('31%'), findsOneWidget);
      expect(find.text('4 first plays'), findsOneWidget);
      expect(find.text('9 returning'), findsOneWidget);
      expect(find.text('Best: 5 days'), findsOneWidget);
      expect(find.byKey(const ValueKey('dna_discovery_ring')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ListeningDnaCard labels real history as Local history',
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
        theme: AppTheme().defaultThemeData,
        home: Scaffold(
          body: ListeningDnaCard(future: Future.value(dna)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Local history'), findsOneWidget);
    expect(find.text('Demo insights'), findsNothing);
    expect(find.text('Late Night Listener'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('2 first plays'), findsOneWidget);
    expect(find.text('0 returning'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
      'ListeningDna v2 computes ranges, true discovery, multi-artist, loyalty, obsession, biggest day, stick rate, and tags',
      () {
    final now = DateTime(2026, 12, 28, 22, 0);
    Track richTrack(
      String id,
      String title,
      List<String> artists, {
      String? album,
    }) =>
        Track(
          id: id,
          title: title,
          artists: [
            for (final name in artists) ArtistSummary(id: name, name: name),
          ],
          album: album == null
              ? null
              : AlbumSummary(id: album, title: album, artists: const []),
          thumbnail: const Artwork(url: '', layout: ImageLayout.square),
          isExplicit: false,
        );

    final hit = richTrack(
      'p::hit',
      'Midnight Drive',
      ['Alpha', 'Beta'],
      album: 'Night EP',
    );
    final other = richTrack('p::other', 'Solar', ['Gamma'], album: 'Day LP');
    final brandNew = richTrack('p::new', 'Horizon', ['Delta'], album: 'New LP');

    // Alpha & Beta were first heard 20 days ago (outside 7D window).
    final allPlays = <(Track, DateTime)>[
      (hit, DateTime(2026, 12, 8, 22, 0)),
      (hit, DateTime(2026, 12, 27, 22, 10)),
      (hit, DateTime(2026, 12, 27, 22, 30)),
      (other, DateTime(2026, 12, 27, 23, 0)),
      (brandNew, DateTime(2026, 12, 28, 22, 15)),
    ];

    final skips = <(Track, DateTime)>[
      (other, DateTime(2026, 12, 27, 21, 0)),
    ];

    final dna = ListeningDna.compute(
      plays: allPlays,
      allTimePlays: allPlays,
      favoriteCount: 3,
      range: DnaTimeRange.week,
      skips: skips,
      genreByTrackId: const {
        'p::hit': 'synthwave',
        'p::other': 'Unknown',
        'p::new': 'synthwave',
      },
      languageByTrackId: const {
        'p::hit': 'english',
        'p::other': 'english',
      },
      now: now,
    );

    // 7D window contains 4 plays: 3 on Dec 27, 1 on Dec 28.
    expect(dna.totalPlays, 4);
    expect(dna.distinctArtistCount, 4); // Alpha, Beta, Gamma, Delta
    // Only Gamma & Delta were truly first-seen inside the 7D window.
    expect(dna.firstPlays, 2);
    expect(dna.returningPlays, 2);
    expect(dna.discoveryPercent, 50);

    // #1 artist loyalty: Alpha (and Beta) appeared in 2 of 4 plays = 50%.
    expect(dna.topArtistSharePercent, 50);
    // Multi-artist credit counts Beta alongside Alpha.
    expect(
      dna.topArtistsRanked.map((a) => a.name),
      containsAll(['Alpha', 'Beta']),
    );

    // Single-track obsession: Midnight Drive played 2x inside 7D, peak 2x on Dec 27.
    expect(dna.obsessionTrack, isNotNull);
    expect(dna.obsessionTrack!.track.title, 'Midnight Drive');
    expect(dna.obsessionTrack!.plays, 2);
    expect(dna.obsessionTrack!.peakDayPlays, 2);

    // Biggest listening day: Dec 27 with 3 plays.
    expect(dna.biggestDay, isNotNull);
    expect(dna.biggestDay!.date, DateTime(2026, 12, 27));
    expect(dna.biggestDay!.plays, 3);

    // Stick vs skip: 4 plays / (4 plays + 1 fast skip) = 80%.
    expect(dna.fastSkipCount, 1);
    expect(dna.stickRatePercent, 80);

    // Tags: Synthwave (3) and English (3) kept; Unknown dropped.
    expect(dna.topGenres.map((g) => g.label).toList(), ['Synthwave']);
    expect(dna.topLanguages.map((l) => l.label).toList(), ['English']);
    expect(dna.peakHour, 22);
    expect(dna.topAlbums.first.title, 'Night EP');
    expect(dna.personaTitle, isNotEmpty);
  });
}
