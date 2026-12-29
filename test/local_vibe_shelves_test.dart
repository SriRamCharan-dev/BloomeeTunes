import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter_test/flutter_test.dart';

TaggedTrack _tagged(
  String id, {
  String artist = 'Artist',
  String? genre,
  String? language,
}) =>
    TaggedTrack(
      track: Track(
        id: id,
        title: 'Title $id',
        artists: [ArtistSummary(id: artist, name: artist)],
        thumbnail: const Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      ),
      genre: genre,
      language: language,
    );

void main() {
  test('normalizeVibeTag drops junk values and picks primary tag', () {
    expect(normalizeVibeTag(null), isNull);
    expect(normalizeVibeTag('   '), isNull);
    expect(normalizeVibeTag('Unknown'), isNull);
    expect(normalizeVibeTag('N/A'), isNull);
    expect(normalizeVibeTag('various'), isNull);
    expect(normalizeVibeTag('synthwave, electronic'), 'synthwave');
    expect(normalizeVibeTag('indie / alt'), 'indie');
  });

  test('builds On Repeat and omits heavily skipped tracks', () {
    final now = DateTime(2026, 12, 28, 23, 0); // Late Night, Monday
    final t1 = _tagged('t1', artist: 'A');
    final t2 = _tagged('t2', artist: 'B');
    final t3 = _tagged('t3', artist: 'C');
    final t4 = _tagged('t4', artist: 'D');
    final skipped = _tagged('ts', artist: 'S');

    final shelves = buildLocalVibeShelves(
      plays: [
        for (final t in [t1, t2, t3, t4, skipped]) ...[
          (t, now.subtract(const Duration(days: 2))),
          (t, now.subtract(const Duration(days: 5))),
        ],
        (t1, now.subtract(const Duration(days: 1))),
      ],
      likes: const [],
      skips: [
        (skipped.track, now.subtract(const Duration(days: 1))),
        (skipped.track, now.subtract(const Duration(days: 3))),
      ],
      now: now,
    );

    final onRepeat = shelves.firstWhere((s) => s.kind == VibeShelfKind.onRepeat);
    expect(onRepeat.title, 'On Repeat');
    expect(onRepeat.tracks.first.id, 't1');
    expect(onRepeat.tracks.map((t) => t.id), isNot(contains('ts')));
  });

  test('builds Rediscover from favorites untouched for 30+ days', () {
    final now = DateTime(2026, 12, 28, 23, 0);
    final old1 = _tagged('o1', artist: 'A');
    final old2 = _tagged('o2', artist: 'B');
    final old3 = _tagged('o3', artist: 'C');
    final old4 = _tagged('o4', artist: 'D');
    final recent = _tagged('r1', artist: 'R');

    final shelves = buildLocalVibeShelves(
      plays: [
        (old1, now.subtract(const Duration(days: 45))),
        (old2, now.subtract(const Duration(days: 60))),
        (old3, now.subtract(const Duration(days: 35))),
        (old4, now.subtract(const Duration(days: 40))),
        (recent, now.subtract(const Duration(days: 3))),
      ],
      likes: [old1, old2, old3, old4, recent],
      now: now,
    );

    final rediscover =
        shelves.firstWhere((s) => s.kind == VibeShelfKind.rediscover);
    expect(rediscover.title, 'Rediscover');
    expect(rediscover.tracks.map((t) => t.id), containsAll(['o1', 'o2', 'o3', 'o4']));
    expect(rediscover.tracks.map((t) => t.id), isNot(contains('r1')));
  });

  test('builds genre and language clusters only when >= 5 distinct tracks exist',
      () {
    final now = DateTime(2026, 12, 28, 23, 0);
    final likes = [
      for (var i = 0; i < 5; i++)
        _tagged('g$i', artist: 'GA$i', genre: 'synthwave', language: 'english'),
      for (var i = 0; i < 4; i++)
        _tagged('s$i', artist: 'SA$i', genre: 'jazz', language: 'Unknown'),
    ];
    final playlistTracks = [
      for (var i = 0; i < 5; i++)
        _tagged('p$i', artist: 'PA$i', language: 'hindi'),
    ];

    final shelves = buildLocalVibeShelves(
      plays: const [],
      likes: likes,
      playlistTracks: playlistTracks,
      now: now,
      minClusterSize: 5,
    );

    final titles = shelves.map((s) => s.title).toList();
    expect(titles, contains('Synthwave Mix'));
    expect(titles, contains('English Mix'));
    expect(titles, contains('Hindi Mix'));
    expect(titles, isNot(contains('Jazz Mix')));
    expect(titles, isNot(contains('Unknown Mix')));

    final mix = shelves.firstWhere((s) => s.title == 'Synthwave Mix').toMixResult();
    expect(mix.title, 'Synthwave Mix');
    expect(mix.badgeLabel, 'GENRE');
    expect(mix.dayPart, DayPart.night);
    expect(mix.tracks.length, 5);
  });

  test('builds contextual DayPart shelf and suppresses near-duplicate rotations',
      () {
    final now = DateTime(2026, 12, 28, 23, 0); // Monday Late Night
    final nightTracks = [
      for (var i = 0; i < 4; i++) _tagged('n$i', artist: 'NA$i'),
    ];
    final morningTracks = [
      for (var i = 0; i < 4; i++) _tagged('m$i', artist: 'MA$i'),
    ];

    final shelves = buildLocalVibeShelves(
      plays: [
        for (final t in nightTracks) (t, DateTime(2026, 12, 27, 23, 30)),
        for (final t in morningTracks) (t, DateTime(2026, 12, 27, 8, 30)),
      ],
      likes: const [],
      now: now,
    );

    final dayPart = shelves.firstWhere((s) => s.kind == VibeShelfKind.dayPart);
    expect(dayPart.title, 'Late Night Favorites');
    expect(dayPart.tracks.map((t) => t.id), containsAll(['n0', 'n1', 'n2', 'n3']));
    expect(dayPart.tracks.map((t) => t.id), isNot(contains('m0')));
  });
}
