import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/recommendations/radio_shelves.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, {String artist = 'Artist', String? title}) => Track(
      id: id,
      title: title ?? 'Song $id',
      artists: [ArtistSummary(id: artist, name: artist)],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  setUp(() {
    RadioShelvesService.clearCache();
  });

  test('selectRadioSeeds excludes recently skipped tracks and diversifies artists',
      () {
    final now = DateTime(2026, 12, 28, 20, 0);
    final a1 = _track('p1::a1', artist: 'Alpha');
    final a2 = _track('p1::a2', artist: 'Alpha');
    final b1 = _track('p1::b1', artist: 'Beta');
    final c1 = _track('p1::c1', artist: 'Gamma');

    final taste = Taste(
      [
        (a1, now.subtract(const Duration(hours: 2))),
        (a1, now.subtract(const Duration(hours: 4))),
        (a2, now.subtract(const Duration(hours: 6))),
        (b1, now.subtract(const Duration(hours: 3))),
        (c1, now.subtract(const Duration(hours: 5))),
      ],
      const [],
      now,
    );

    final seeds = selectRadioSeeds(
      taste: taste,
      pluginId: 'p1',
      day: 10,
      skips: [(a1, now.subtract(const Duration(days: 1)))],
      now: now,
      maxSeeds: 2,
    );

    expect(seeds.map((t) => t.id), isNot(contains('p1::a1')));
    expect(seeds.length, 2);
    expect(
      seeds.map((t) => t.artists.first.name).toSet().length,
      2,
    );
  });

  test('filterRadioShelfTracks removes seed, excluded, skipped, cross-plugin, and spaces artists',
      () {
    final seed = _track('p1::seed', artist: 'Seed');
    final candidates = [
      seed,
      _track('p1::dup', artist: 'X'),
      _track('p1::dup', artist: 'X'),
      _track('p1::mix', artist: 'M'),
      _track('p1::skip', artist: 'S'),
      _track('other::x1', artist: 'O'),
      _track('p1::aa1', artist: 'Same'),
      _track('p1::aa2', artist: 'Same'),
      _track('p1::bb1', artist: 'Diff'),
    ];

    final filtered = filterRadioShelfTracks(
      seed: seed,
      candidates: candidates,
      excludeIds: const {'p1::mix'},
      skippedIds: const {'p1::skip'},
      requiredPluginId: 'p1',
    );

    expect(
      filtered.map((t) => t.id).toList(),
      ['p1::dup', 'p1::aa1', 'p1::bb1', 'p1::aa2'],
    );
  });

  test('RadioShelvesService caches per session and deduplicates across shelves',
      () async {
    final now = DateTime(2026, 12, 28, 20, 0);
    final s1 = _track('p1::s1', artist: 'Artist1', title: 'Seed One');
    final s2 = _track('p1::s2', artist: 'Artist2', title: 'Seed Two');
    final taste = Taste(
      [
        (s1, now.subtract(const Duration(hours: 2))),
        (s2, now.subtract(const Duration(hours: 3))),
      ],
      const [],
      now,
    );

    var fetchCalls = 0;
    Future<List<Track>> fakeFetch(String pluginId, String localId) async {
      fetchCalls++;
      if (localId == 's1') {
        return [
          _track('p1::shared', artist: 'Shared'),
          _track('p1::r1', artist: 'A'),
          _track('p1::r2', artist: 'B'),
          _track('p1::r3', artist: 'C'),
          _track('p1::in_mix', artist: 'D'),
        ];
      }
      return [
        _track('p1::shared', artist: 'Shared'),
        _track('p1::r4', artist: 'E'),
        _track('p1::r5', artist: 'F'),
        _track('p1::r6', artist: 'G'),
        _track('p1::r7', artist: 'H'),
      ];
    }

    final first = await RadioShelvesService.load(
      pluginService: PluginService(),
      pluginId: 'p1',
      excludeIds: const {'p1::in_mix'},
      profile: () async => taste,
      loadSkips: () async => const [],
      fetchRadio: fakeFetch,
      now: now,
    );

    expect(first.length, 2);
    expect(fetchCalls, 2);
    expect(first[0].eyebrow, 'BECAUSE YOU LISTENED TO');
    expect(first[0].tracks.map((t) => t.id), isNot(contains('p1::in_mix')));
    expect(first[1].tracks.map((t) => t.id), isNot(contains('p1::shared')));

    // Cached call must not invoke fetchRadio again.
    final second = await RadioShelvesService.load(
      pluginService: PluginService(),
      pluginId: 'p1',
      profile: () async => taste,
      loadSkips: () async => const [],
      fetchRadio: fakeFetch,
      now: now,
    );
    expect(second.length, 2);
    expect(fetchCalls, 2);

    // forceRefresh bypasses session cache.
    await RadioShelvesService.load(
      pluginService: PluginService(),
      pluginId: 'p1',
      forceRefresh: true,
      profile: () async => taste,
      loadSkips: () async => const [],
      fetchRadio: fakeFetch,
      now: now,
    );
    expect(fetchCalls, 4);
  });
}
