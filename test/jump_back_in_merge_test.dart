import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/recommendations/recent_collections_store.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, String title) => Track(
      id: id,
      title: title,
      artists: const [ArtistSummary(id: 'ar1', name: 'Artist')],
      thumbnail: const Artwork(url: 'https://example.com/t.jpg', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  test('merges recent collections, Liked Songs, user playlists, and tracks', () {
    final items = buildJumpBackInItems(
      collections: [
        RecentCollectionEntry(
          type: RecentCollectionType.album,
          id: 'alb1',
          pluginId: 'p1',
          title: 'Afterglow EP',
          subtitle: 'Artist',
          imageUrl: 'https://example.com/a.jpg',
          playedAt: DateTime(2026, 12, 28, 12),
        ),
      ],
      likedCount: 12,
      localPlaylists: const [
        FallbackPlaylistSummary(name: DBProvider.downloadPlaylist),
        FallbackPlaylistSummary(name: DBProvider.localMusicPlaylist),
        FallbackPlaylistSummary(name: DBProvider.recentlyPlayedPlaylist),
        FallbackPlaylistSummary(name: DBProvider.likedPlaylist),
        FallbackPlaylistSummary(name: 'Late Drives', isPinned: true),
      ],
      recentTracks: [
        _track('t1', 'Track 1'),
        _track('t2', 'Track 2'),
        _track('t3', 'Track 3'),
        _track('t4', 'Track 4'),
      ],
      maxItems: 6,
    );

    expect(items.length, 6);
    expect(items[0].kind, JumpBackInKind.album);
    expect(items[0].title, 'Afterglow EP');
    expect(items[1].kind, JumpBackInKind.liked);
    expect(items[1].subtitle, '12 songs');
    expect(items[2].kind, JumpBackInKind.localPlaylist);
    expect(items[2].title, 'Late Drives');
    expect(items[3].kind, JumpBackInKind.track);
    expect(items[4].kind, JumpBackInKind.track);
    expect(items[5].kind, JumpBackInKind.track);
  });

  test('does not duplicate Liked Songs if already in recent collections', () {
    final items = buildJumpBackInItems(
      collections: [
        RecentCollectionEntry(
          type: RecentCollectionType.liked,
          id: DBProvider.likedPlaylist,
          title: 'Liked Songs',
          subtitle: '5 songs',
          playedAt: DateTime(2026, 12, 28, 12),
        ),
      ],
      likedCount: 5,
      recentTracks: [_track('t1', 'Track 1')],
      maxItems: 6,
    );

    expect(items.where((i) => i.kind == JumpBackInKind.liked).length, 1);
    expect(items.length, 2);
  });

  test('deduplicates repeated recent collections and respects maxItems', () {
    final items = buildJumpBackInItems(
      collections: [
        RecentCollectionEntry(
          type: RecentCollectionType.album,
          id: 'alb1',
          pluginId: 'p1',
          title: 'First',
          playedAt: DateTime(2026, 12, 28, 12),
        ),
        RecentCollectionEntry(
          type: RecentCollectionType.album,
          id: 'alb1',
          pluginId: 'p1',
          title: 'Duplicate',
          playedAt: DateTime(2026, 12, 28, 11),
        ),
      ],
      likedCount: 0,
      recentTracks: [
        _track('t1', 'Track 1'),
        _track('t2', 'Track 2'),
      ],
      maxItems: 2,
    );

    expect(items.length, 2);
    expect(items[0].title, 'First');
    expect(items[1].id, 't1');
  });
}
