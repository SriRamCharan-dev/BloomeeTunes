import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/library_views/smart_playlist_rule_sheet.dart';
import 'package:Bloomee/screens/screen/library_views/smart_playlists_section.dart';
import 'package:Bloomee/services/recommendations/smart_playlists.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(
  String id,
  String title,
  String artist, {
  String art = '',
}) =>
    Track(
      id: id,
      title: title,
      artists: [ArtistSummary(id: 'a::$artist', name: artist)],
      thumbnail: Artwork(url: art, layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  group('AmbientPalette.deriveSpill', () {
    test('shifts warm red hues toward ruby/plum instead of olive-yellow', () {
      const warmRed = Color(0xFF88241C); // hue ~4°
      final spill = AmbientPalette.deriveSpill(warmRed);
      final hue = HSLColor.fromColor(spill).hue;
      expect(hue > 290 || hue < 15, isTrue,
          reason: 'Expected ruby/plum hue, got $hue°');
    });
  });

  group('SmartPlaylistRule serialization', () {
    test('round-trips JSON and ignores corrupt entries', () {
      const rules = [
        SmartPlaylistRule(
          id: 'r1',
          name: 'Late Night Synth',
          daysBack: 30,
          minPlays: 2,
          genre: 'Synthwave',
          language: 'English',
          likedOnly: true,
          offlineOnly: false,
          sort: SmartPlaylistSort.recentlyPlayed,
          limit: 50,
        ),
        SmartPlaylistRule(
          id: 'r2',
          name: 'All-Time Offline',
          daysBack: null,
          minPlays: 0,
          offlineOnly: true,
          sort: SmartPlaylistSort.title,
        ),
      ];
      final encoded = encodeSmartRules(rules);
      final decoded = decodeSmartRules(encoded);
      expect(decoded.length, 2);
      expect(decoded[0].name, 'Late Night Synth');
      expect(decoded[0].daysBack, 30);
      expect(decoded[0].minPlays, 2);
      expect(decoded[0].likedOnly, isTrue);
      expect(decoded[0].sort, SmartPlaylistSort.recentlyPlayed);
      expect(decoded[0].limit, 50);
      expect(decoded[1].daysBack, isNull);
      expect(decoded[1].offlineOnly, isTrue);
      expect(decoded[1].sort, SmartPlaylistSort.title);

      expect(decodeSmartRules('not-json'), isEmpty);
      expect(decodeSmartRules('[{"bad": 1}, {"id":"x","name":"Ok"}]').length, 1);
    });
  });

  group('evaluateSmartPlaylists', () {
    test('builds built-in presets and evaluates custom rules accurately', () {
      final now = DateTime(2026, 12, 29, 20, 0);
      final t1 = _track('p::1', 'Neon Echo', 'Lunar Static');
      final t2 = _track('p::2', 'Quiet Orbit', 'Soft Signal');
      final t3 = _track('p::3', 'Coastal Drift', 'Glass Harbor');

      final plays = [
        (t1, now.subtract(const Duration(days: 2))),
        (t1, now.subtract(const Duration(days: 3))),
        (t1, now.subtract(const Duration(days: 12))),
        (t2, now.subtract(const Duration(days: 1))),
        (t2, now.subtract(const Duration(days: 45))), // outside 30d window
        (t3, now.subtract(const Duration(days: 60))), // outside 30d window
      ];
      final liked = [
        (t3, now.subtract(const Duration(hours: 2))),
        (t1, now.subtract(const Duration(days: 5))),
      ];
      final offline = [
        (t2, now.subtract(const Duration(days: 1))),
        (t1, now.subtract(const Duration(days: 3))),
      ];
      final tags = {
        'p::1': (genre: 'synthwave, electronic', language: 'english'),
        'p::2': (genre: 'synthwave', language: 'english'),
        'p::3': (genre: 'ambient', language: 'instrumental'),
      };

      const rule = SmartPlaylistRule(
        id: 'fav_offline',
        name: 'Offline Heavy Rotation',
        daysBack: 30,
        minPlays: 2,
        genre: 'synthwave',
        likedOnly: true,
        offlineOnly: true,
      );

      final snap = evaluateSmartPlaylists(
        plays: plays,
        liked: liked,
        offline: offline,
        tagsByTrackId: tags,
        customRules: const [rule],
        now: now,
      );

      expect(
        snap.builtIn.map((p) => p.kind).toList(),
        [
          SmartPlaylistKind.mostPlayedMonth,
          SmartPlaylistKind.recentlyLiked,
          SmartPlaylistKind.offlineReady,
          SmartPlaylistKind.topGenre,
          SmartPlaylistKind.topLanguage,
        ],
      );

      final month = snap.builtIn
          .firstWhere((p) => p.kind == SmartPlaylistKind.mostPlayedMonth);
      expect(month.tracks.map((t) => t.id), ['p::1', 'p::2']);

      final likedList = snap.builtIn
          .firstWhere((p) => p.kind == SmartPlaylistKind.recentlyLiked);
      expect(likedList.tracks.map((t) => t.id), ['p::3', 'p::1']);

      final offlineList = snap.builtIn
          .firstWhere((p) => p.kind == SmartPlaylistKind.offlineReady);
      expect(offlineList.tracks.map((t) => t.id), ['p::2', 'p::1']);

      final topGenre =
          snap.builtIn.firstWhere((p) => p.kind == SmartPlaylistKind.topGenre);
      expect(topGenre.title, 'Synthwave Essentials');

      expect(snap.custom.length, 1);
      expect(snap.custom.first.tracks.map((t) => t.id), ['p::1']);
      expect(snap.availableGenres, ['Ambient', 'Synthwave']);
      expect(snap.availableLanguages, ['English', 'Instrumental']);
    });
  });

  for (final size in const [Size(390, 844), Size(320, 700)]) {
    testWidgets(
      'SmartPlaylistsSection renders built-in & custom cards cleanly at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final snap = evaluateSmartPlaylists(
          plays: [(_track('p::1', 'Evergreen', 'Soft Signal'), DateTime(2026, 12, 28))],
          liked: [(_track('p::1', 'Evergreen', 'Soft Signal'), DateTime(2026, 12, 28))],
          offline: const [],
          tagsByTrackId: const {
            'p::1': (genre: 'dream pop', language: 'english'),
          },
          customRules: const [
            SmartPlaylistRule(
              id: 'r1',
              name: 'My Favorite Dream Pop Rotation',
              daysBack: 30,
              minPlays: 1,
              likedOnly: true,
            ),
          ],
          now: DateTime(2026, 12, 29),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme().defaultThemeData,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SmartPlaylistsSection(
                  watchDatabase: false,
                  loader: () async => snap,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('BUILT-IN'), findsOneWidget);
        expect(find.text('Most Played This Month'), findsOneWidget);
        expect(find.text('Recently Liked'), findsOneWidget);
        expect(find.text('Offline Ready'), findsOneWidget);
        expect(find.text('Dream Pop Essentials'), findsOneWidget);
        expect(find.text('My Favorite Dream Pop Rotation'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('SmartPlaylistRuleSheet saves a new rule cleanly', (tester) async {
    SmartPlaylistRule? saved;
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme().defaultThemeData,
        home: Scaffold(
          body: SmartPlaylistRuleSheet(
            availableGenres: const ['Synthwave', 'Ambient'],
            availableLanguages: const ['English'],
            onSave: (rule) async => saved = rule,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('smart_rule_name_field')),
      'Liked 7D Synth',
    );
    await tester.tap(find.byKey(const ValueKey('smart_rule_days_7')));
    await tester.tap(find.byKey(const ValueKey('smart_rule_min_2')));
    await tester.tap(find.byKey(const ValueKey('smart_rule_liked_toggle')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -320));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthwave'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('smart_rule_save_button')));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.name, 'Liked 7D Synth');
    expect(saved!.daysBack, 7);
    expect(saved!.minPlays, 2);
    expect(saved!.likedOnly, isTrue);
    expect(saved!.genre, 'Synthwave');
    expect(tester.takeException(), isNull);
  });
}
