import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 5, 20);
Track song(String title, String artist, {String? id}) => Track(
    id: id ?? 'p::$title',
    title: title,
    artists: [ArtistSummary(id: artist, name: artist)],
    thumbnail: const Artwork(url: '', layout: ImageLayout.square),
    isExplicit: false);

class Source extends Fake implements PluginService {
  int calls = 0;
  bool fail = false;
  @override
  Future<PluginResponse> execute(
      {required String pluginId, required PluginRequest request}) async {
    calls++;
    if (fail) throw StateError('offline');
    final cmd = (request as PluginRequest_ContentResolver).field0;
    if (cmd is ContentResolverCommand_GetAlbumDetails) {
      return PluginResponse.albumDetails(AlbumDetails(
          summary:
              const AlbumSummary(id: 'p::album', title: 'New', artists: []),
          tracks: PagedTracks(items: [song('release', 'B')])));
    }
    return PluginResponse.moreTracks(PagedTracks(
        items: [song('radio', 'A'), song('wrong', 'Z', id: 'other::x')]));
  }
}

void main() {
  final a = song('one', 'A'), b = song('two', 'B'), c = song('three', 'C');
  test('qualified repeats strengthen taste but the last song cools down', () {
    final t = Taste(List.filled(6, (a, now)), [], now);
    expect(t.seeds('p', 0).single.id, a.id);
    expect(
        t.rank([a, b, song('another', 'A')], now: now).first.title, 'another');
    expect(t.affinity(a.artists),
        greaterThan(Taste([(a, now)], [], now).affinity(a.artists)));
    expect(
        t.affinity(a.artists),
        greaterThan(Taste(
                List.filled(6, (a, now.subtract(const Duration(days: 90)))),
                [],
                now)
            .affinity(a.artists)));
  });
  test('likes, repeat suppression, artist spacing and queue seed exclusion',
      () {
    final t = Taste([], [a], now);
    final mix = t.rank(
        [b, a, song('one', 'a', id: 'p::alias'), song('x', 'A'), c],
        now: now);
    expect(mix.first, a);
    expect(mix.length, 4);
    expect(mix[1].artists.first.name, isNot('A'));
    expect(t.rank([a, b], now: now, seed: a), [b]);
  });
  test('new release breaks into first three even with familiar choices', () {
    final t = Taste([], [a, b, c], now);
    final fresh = song('brand new', 'Z');
    expect(t.rank([a, b, c, fresh], now: now, fresh: {fresh.id}, limit: 3),
        contains(fresh));
  });
  test(
      'home merges a release album and radio, filters foreign IDs and tolerates provider failure',
      () async {
    final source = Source();
    final sections = [
      Section(
          id: 'new',
          title: 'New Releases',
          cardType: CardType.carousel,
          items: [
            const MediaItem.album(
                AlbumSummary(id: 'p::album', title: 'New', artists: [])),
            MediaItem.track(c)
          ])
    ];
    Future<Taste> profile() async =>
        Taste([], [a, song('foreign', 'Z', id: 'other::y')], now);
    final tracks = await personalMix(source, 'p', sections, profile: profile);
    expect(source.calls, 2);
    expect(tracks.map((t) => t.title),
        unorderedEquals(['one', 'three', 'release', 'radio']));
    source.fail = true;
    expect(await personalMix(source, 'p', sections, profile: profile),
        contains(c));
  });
  test('cold start, empty provider, and local-only context need no radio',
      () async {
    final source = Source();
    Future<Taste> empty() async => Taste([], [], now);
    expect(await personalMix(source, 'p', [], profile: empty), isEmpty);
    expect(await personalMix(source, 'local', [], profile: empty), isEmpty);
    expect(source.calls, 0);
  });

  test('time-of-day cosine affinity boosts tracks matching current hour', () {
    final nightNow = DateTime(2026, 5, 20, 23, 30);
    final morningArtist = song('sunrise', 'Dawn');
    final nightArtist = song('midnight', 'Nocturne');
    final t = Taste(
      [
        (morningArtist, DateTime(2026, 5, 19, 8, 0)),
        (morningArtist, DateTime(2026, 5, 18, 8, 30)),
        (nightArtist, DateTime(2026, 5, 19, 23, 0)),
        (nightArtist, DateTime(2026, 5, 18, 23, 45)),
      ],
      [],
      nightNow,
    );
    expect(t.dayPart, DayPart.night);
    expect(t.timeContextScore(nightArtist),
        greaterThan(t.timeContextScore(morningArtist)));
    expect(
        t.rank([morningArtist, nightArtist], now: nightNow).first.id,
        nightArtist.id);
  });

  test('fast skip feedback penalizes skipped tracks without banning forever',
      () {
    final freshNow = DateTime(2026, 5, 20, 18, 0);
    final skippedSong = song('annoying', 'ArtistX');
    final neutralSong = song('fresh', 'ArtistY');
    final t = Taste(
      [(skippedSong, freshNow.subtract(const Duration(days: 5)))],
      [],
      freshNow,
      skips: [
        (skippedSong, freshNow.subtract(const Duration(hours: 2))),
        (skippedSong, freshNow.subtract(const Duration(hours: 4))),
      ],
    );
    expect(
        t.rank([skippedSong, neutralSong], now: freshNow, explore: true).first.id,
        neutralSong.id);
  });
}
