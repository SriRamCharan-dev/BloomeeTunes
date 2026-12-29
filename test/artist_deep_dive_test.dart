import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/artist_deep_dive_sheet.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/widgets/listening_dna_card.dart';
import 'package:Bloomee/services/recommendations/artist_deep_dive.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(
  String id,
  String title,
  List<String> artists, {
  String art = '',
}) =>
    Track(
      id: id,
      title: title,
      artists: [
        for (final name in artists)
          ArtistSummary(id: 'art::$name', name: name),
      ],
      thumbnail: Artwork(url: art, layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  group('buildArtistDeepDive', () {
    test('matches multi-artist credits case-insensitively, ranks, streaks, and unlocks milestones', () {
      final now = DateTime(2026, 12, 29, 22, 0);
      final day0 = DateTime(2026, 12, 20, 22, 0);

      final t1 = _track('p::1', 'First Light', ['Lunar Static']);
      final t2 = _track('p::2', 'Night Collab', ['Other Band', 'lunar static']);
      final t3 = _track('p::3', 'Track Three', ['Lunar Static']);
      final t4 = _track('p::4', 'Track Four', ['Lunar Static']);
      final t5 = _track('p::5', 'Track Five', ['Lunar Static']);
      final t6 = _track('p::6', 'Track Six', ['Lunar Static']);
      final other = _track('p::9', 'Solo', ['Glass Harbor']);

      // 11 plays for Lunar Static across 7 consecutive days + 2 extra plays,
      // 6 distinct tracks (so topTracks must cap at 5), 2 plays for Glass Harbor.
      final plays = <(Track, DateTime)>[
        (t1, day0), // day 1 (Dec 20)
        (t1, day0.add(const Duration(minutes: 10))),
        (t1, DateTime(2026, 12, 21, 22, 0)), // day 2
        (t2, DateTime(2026, 12, 22, 22, 0)), // day 3 (multi-artist collab)
        (t3, DateTime(2026, 12, 23, 22, 0)), // day 4
        (t4, DateTime(2026, 12, 24, 22, 0)), // day 5
        (t5, DateTime(2026, 12, 25, 22, 0)), // day 6
        (t6, DateTime(2026, 12, 26, 22, 0)), // day 7
        (t2, DateTime(2026, 12, 26, 23, 0)),
        (t1, DateTime(2026, 12, 28, 22, 0)),
        (t3, DateTime(2026, 12, 28, 23, 0)),
        (other, DateTime(2026, 12, 27, 14, 0)),
        (other, DateTime(2026, 12, 27, 15, 0)),
      ];

      const stats = ListenStatsSnapshot(
        allTimeArtistMs: {'lunar static': 65 * 60000},
        allTimeTrackMs: {'lunar static|first light': 15 * 60000},
      );

      final report = buildArtistDeepDive(
        artistName: 'Lunar Static',
        allPlays: plays,
        stats: stats,
        now: now,
      );

      expect(report.rank, 1);
      expect(report.totalPlays, 11);
      expect(report.loyaltySharePercent, ((11 / 13) * 100).round());
      expect(report.firstHeardAt, day0);
      expect(report.lastHeardAt, DateTime(2026, 12, 28, 23, 0));
      expect(report.longestStreakDays, 7);
      expect(report.trackedMinutes, 65);
      expect(report.topTracks.length, 5);
      expect(report.topTracks.first.track.id, 'p::1');
      expect(report.topTracks.first.plays, 4);
      expect(report.topTracks.first.trackedMinutes, 15);

      final kinds = report.milestones.map((m) => m.kind).toSet();
      expect(
        kinds,
        containsAll([
          ArtistMilestoneKind.plays10,
          ArtistMilestoneKind.tracked1Hour,
          ArtistMilestoneKind.streak7Days,
          ArtistMilestoneKind.loyaltyTop1,
        ]),
      );
      expect(report.playsToNextMilestone, 14);
      expect(report.nextMilestoneLabel, '25 Plays');
    });

    test('computes next milestone hint below 10 plays and caps play badge tiers', () {
      final now = DateTime(2026, 12, 29, 12, 0);
      final hit = _track('p::1', 'Hit', ['Soft Signal']);
      final other = _track('p::2', 'Other', ['Alpha']);

      final few = buildArtistDeepDive(
        artistName: 'Soft Signal',
        allPlays: [
          for (var i = 0; i < 4; i++) (hit, now.subtract(Duration(hours: i))),
          for (var i = 0; i < 5; i++)
            (other, now.subtract(Duration(hours: i))),
        ],
        now: now,
      );
      expect(few.rank, 2);
      expect(few.milestones, isEmpty);
      expect(few.playsToNextMilestone, 6);
      expect(few.nextMilestoneLabel, '10 Plays');

      final century = buildArtistDeepDive(
        artistName: 'Soft Signal',
        allPlays: [
          for (var i = 0; i < 100; i++)
            (hit, now.subtract(Duration(minutes: i))),
        ],
        now: now,
      );
      expect(
        century.milestones.where(
          (m) =>
              m.kind == ArtistMilestoneKind.plays10 ||
              m.kind == ArtistMilestoneKind.plays25 ||
              m.kind == ArtistMilestoneKind.plays50 ||
              m.kind == ArtistMilestoneKind.plays100,
        ).map((m) => m.kind),
        [ArtistMilestoneKind.plays100],
      );
      expect(century.playsToNextMilestone, isNull);
      expect(century.nextMilestoneLabel, isNull);
    });
  });

  for (final size in const [Size(390, 844), Size(320, 700)]) {
    testWidgets(
      'ArtistDeepDiveSheet renders milestones and tracks cleanly at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final now = DateTime(2026, 12, 29, 22, 0);
        final stats = ArtistDeepDiveStats(
          artistName: 'Lunar Static',
          rank: 1,
          totalPlays: 14,
          loyaltySharePercent: 48,
          trackedMs: 72 * 60000,
          firstHeardAt: DateTime(2026, 10, 4),
          lastHeardAt: now,
          longestStreakDays: 7,
          topMood: DnaMoodWindow.night,
          topTracks: [
            ListeningDnaTrack(
              track: _track('p::1', 'Neon Echo with a Very Long Title', ['Lunar Static']),
              plays: 6,
              trackedMs: 24 * 60000,
              lastPlayedAt: now,
            ),
          ],
          milestones: const [
            ArtistMilestone(
              kind: ArtistMilestoneKind.plays10,
              label: '10 Plays',
              subtitle: 'Rising favorite',
            ),
            ArtistMilestone(
              kind: ArtistMilestoneKind.tracked1Hour,
              label: '1h+ Tracked',
              subtitle: 'Over an hour listened',
            ),
            ArtistMilestone(
              kind: ArtistMilestoneKind.streak7Days,
              label: '7-Day Streak',
              subtitle: 'Played 7 days in a row',
            ),
            ArtistMilestone(
              kind: ArtistMilestoneKind.loyaltyTop1,
              label: 'Loyalty #1',
              subtitle: 'Your most-played artist',
            ),
          ],
          playsToNextMilestone: 11,
          nextMilestoneLabel: '25 Plays',
          isDemo: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme().defaultThemeData,
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(size: size, disableAnimations: true),
                child: ArtistDeepDiveSheet(
                  artist: ListeningDnaArtist(
                    name: 'Lunar Static',
                    plays: 14,
                    artworkUrl: '',
                    fallbackArtworkUrl: '',
                    lastPlayedAt: now,
                  ),
                  isDemo: true,
                  initialPalette: WrappedPalette.eclipse,
                  statsFuture: Future.value(stats),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ALL-TIME ARTIST'), findsOneWidget);
        expect(find.text('Demo preview'), findsOneWidget);
        expect(find.text('Lunar Static'), findsOneWidget);
        expect(find.text('#1 all time'), findsOneWidget);
        expect(find.text('First heard Oct 4, 2026'), findsOneWidget);
        expect(find.text('10 Plays'), findsOneWidget);
        expect(find.text('1h+ Tracked'), findsOneWidget);
        expect(find.text('7-Day Streak'), findsOneWidget);
        expect(find.text('Loyalty #1'), findsOneWidget);
        expect(find.text('11 more plays to unlock 25 Plays'), findsOneWidget);
        expect(find.text('Start Radio'), findsOneWidget);
        expect(find.text('Neon Echo with a Very Long Title'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'tapping artist row in ListeningDnaCard opens ArtistDeepDiveSheet without triggering onOpenWrapped',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var openedWrapped = 0;
      final demoDna = ListeningDna.demo();
      final firstArtist = demoDna.topArtists.first.name;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme().defaultThemeData,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                disableAnimations: true,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ListeningDnaCard(
                  future: Future.value(demoDna),
                  onOpenWrapped: () => openedWrapped++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(firstArtist));
      await tester.pumpAndSettle();

      expect(openedWrapped, 0);
      expect(find.text('ALL-TIME ARTIST'), findsOneWidget);
      expect(find.text('Demo preview'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
