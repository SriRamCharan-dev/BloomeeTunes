import 'package:Bloomee/services/recommendations/recent_collections_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final storage = <String, String>{};

  setUp(() {
    storage.clear();
    RecentCollectionsStore.configureForTest(
      readPref: (key) async => storage[key],
      writePref: (key, value) async => storage[key] = value,
    );
  });

  RecentCollectionEntry entry(
    String id, {
    RecentCollectionType type = RecentCollectionType.album,
    String pluginId = 'p1',
    String title = '',
    DateTime? at,
  }) =>
      RecentCollectionEntry(
        type: type,
        id: id,
        pluginId: pluginId,
        title: title.isEmpty ? 'Title $id' : title,
        subtitle: 'Subtitle $id',
        imageUrl: 'https://example.com/$id.jpg',
        fallbackUrl: 'https://example.com/$id-low.jpg',
        playedAt: at ?? DateTime(2026, 12, 28, 12, 0),
      );

  test('records entries newest-first, deduplicates, and bumps revision',
      () async {
    expect(RecentCollectionsStore.revision.value, 0);

    await RecentCollectionsStore.record(entry('a'));
    await RecentCollectionsStore.record(entry('b'));
    await RecentCollectionsStore.record(entry('a', title: 'Updated A'));

    final loaded = await RecentCollectionsStore.load();
    expect(loaded.map((e) => e.id).toList(), ['a', 'b']);
    expect(loaded.first.title, 'Updated A');
    expect(RecentCollectionsStore.revision.value, 3);
  });

  test('persists round-trip JSON and reloads cleanly', () async {
    await RecentCollectionsStore.record(
      entry('pl1', type: RecentCollectionType.playlist, pluginId: 'saavn'),
    );
    await RecentCollectionsStore.record(
      entry('ch1', type: RecentCollectionType.chart, pluginId: 'yt'),
    );

    final raw = storage[RecentCollectionsStore.prefKey];
    expect(raw, isNotNull);

    // Reset memory cache only while keeping backing storage map.
    RecentCollectionsStore.configureForTest(
      readPref: (key) async => storage[key],
      writePref: (key, value) async => storage[key] = value,
    );

    final reloaded = await RecentCollectionsStore.load();
    expect(reloaded.length, 2);
    expect(reloaded[0].type, RecentCollectionType.chart);
    expect(reloaded[0].id, 'ch1');
    expect(reloaded[0].pluginId, 'yt');
    expect(reloaded[1].type, RecentCollectionType.playlist);
    expect(reloaded[1].id, 'pl1');
    expect(reloaded[1].fallbackUrl, 'https://example.com/pl1-low.jpg');
  });

  test('caps persisted LRU list at maxEntries (24)', () async {
    for (var i = 0; i < 30; i++) {
      await RecentCollectionsStore.record(entry('id_$i'));
    }

    final loaded = await RecentCollectionsStore.load();
    expect(loaded.length, RecentCollectionsStore.maxEntries);
    expect(loaded.first.id, 'id_29');
    expect(loaded.last.id, 'id_6');
  });

  test('corrupt JSON degrades gracefully to empty list', () async {
    storage[RecentCollectionsStore.prefKey] = '{not valid json';
    final loaded = await RecentCollectionsStore.load();
    expect(loaded, isEmpty);

    await RecentCollectionsStore.record(entry('ok'));
    final after = await RecentCollectionsStore.load();
    expect(after.map((e) => e.id).toList(), ['ok']);
  });
}
