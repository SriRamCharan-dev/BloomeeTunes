import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, {String artist = 'Artist', String? feat}) => Track(
      id: id,
      title: 'Song $id',
      artists: [
        ArtistSummary(id: artist, name: artist),
        if (feat != null) ArtistSummary(id: feat, name: feat),
      ],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  final storage = <String, String>{};

  setUp(() {
    storage.clear();
    ListenStatsStore.configureForTest(
      readPref: (k) async => storage[k],
      writePref: (k, v) async => storage[k] = v,
    );
  });

  test('computeListenDeltaMs accepts normal ticks and rejects seeks or pauses',
      () {
    expect(
      computeListenDeltaMs(
        prevPosMs: 1000,
        currPosMs: 1500,
        prevWallMs: 10000,
        currWallMs: 10500,
      ),
      500,
    );
    // Backward seek
    expect(
      computeListenDeltaMs(
        prevPosMs: 5000,
        currPosMs: 2000,
        prevWallMs: 10000,
        currWallMs: 10500,
      ),
      0,
    );
    // Forward seek jump
    expect(
      computeListenDeltaMs(
        prevPosMs: 1000,
        currPosMs: 45000,
        prevWallMs: 10000,
        currWallMs: 10500,
      ),
      0,
    );
    // Clamped upper bound
    expect(
      computeListenDeltaMs(
        prevPosMs: 0,
        currPosMs: 2800,
        prevWallMs: 0,
        currWallMs: 2500,
      ),
      2000,
    );
  });

  test('accumulates daily & allTime listen ms, completions, multi-artist ms, and persists JSON',
      () async {
    final t = _track('p1::1', artist: 'Alpha', feat: 'Beta');
    final day1 = DateTime(2026, 12, 20, 22, 0);
    final day2 = DateTime(2026, 12, 28, 22, 0);

    await ListenStatsStore.recordDelta(
      track: t,
      deltaMs: 60000,
      at: day1,
    );
    await ListenStatsStore.recordDelta(
      track: t,
      deltaMs: 120000,
      completed: true,
      at: day2,
    );

    expect(ListenStatsStore.revision.value, 2);
    expect(storage[ListenStatsStore.prefKey], isNotNull);

    // Reload from persisted JSON.
    ListenStatsStore.configureForTest(
      readPref: (k) async => storage[k],
      writePref: (k, v) async => storage[k] = v,
    );

    final snap = await ListenStatsStore.load();
    expect(snap.allTimeMs, 180000);
    expect(snap.allTimeCompleted, 1);
    expect(snap.totalListenedMsSince(DateTime(2026, 12, 25)), 120000);
    expect(snap.completedPlaysSince(DateTime(2026, 12, 25)), 1);
    expect(snap.dayListenedMs(day1), 60000);
    expect(snap.artistMsSince('alpha', null), 180000);
    expect(snap.artistMsSince('beta', null), 180000);
    expect(snap.trackMsSince(ListenStatsStore.trackKeyOf(t), null), 180000);
  });

  test('corrupt JSON degrades gracefully to empty snapshot', () async {
    storage[ListenStatsStore.prefKey] = '{broken';
    final snap = await ListenStatsStore.load();
    expect(snap.allTimeMs, 0);
    expect(snap.trackedSince, isNull);
  });
}
