import 'package:Bloomee/blocs/explore/cubit/explore_cubits.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/chart/chart_view.dart';
import 'package:Bloomee/screens/screen/common_views/album_view.dart';
import 'package:Bloomee/screens/screen/common_views/playlist_view.dart';
import 'package:Bloomee/screens/screen/home/collection_quick_play.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/screens/screen/library_views/playlist_screen.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/recommendations/recent_collections_store.dart';
import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Fixed-height skeleton for `Jump Back In` preventing layout shift while
/// recent collections and local playlists resolve.
class JumpBackInSkeleton extends StatelessWidget {
  final int tileCount;
  const JumpBackInSkeleton({super.key, this.tileCount = 6});

  @override
  Widget build(BuildContext context) {
    final rows = (tileCount / 2).ceil();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HomeSkeleton(width: 132, height: 20, radius: 6),
          const SizedBox(height: 12),
          for (var r = 0; r < rows; r++) ...[
            if (r > 0) const SizedBox(height: 8),
            const Row(
              children: [
                Expanded(
                  child: HomeSkeleton(
                    width: double.infinity,
                    height: JumpBackInGridView.tileHeight,
                    radius: 14,
                  ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: HomeSkeleton(
                    width: double.infinity,
                    height: JumpBackInGridView.tileHeight,
                    radius: 14,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Stateful loader that merges [RecentCollectionsStore], `Liked Songs`,
/// pinned/recent local playlists, and [RecentlyCubit] fallback tracks.
class JumpBackInGrid extends StatefulWidget {
  final int maxItems;

  const JumpBackInGrid({super.key, this.maxItems = 6});

  @override
  State<JumpBackInGrid> createState() => _JumpBackInGridState();
}

class _JumpBackInGridState extends State<JumpBackInGrid> {
  List<RecentCollectionEntry> _collections = const [];
  List<FallbackPlaylistSummary> _localPlaylists = const [];
  int _likedCount = 0;
  String _likedArt = '';
  bool _ready = false;
  String? _busyKey;

  @override
  void initState() {
    super.initState();
    RecentCollectionsStore.revision.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    RecentCollectionsStore.revision.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final collections = await RecentCollectionsStore.load();
      final trackDao = TrackDAO(DBProvider.db);
      final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
      final likedDb = await playlistDao.getPlaylistByName(DBProvider.likedPlaylist);
      int likedCount = 0;
      String likedArt = '';
      if (likedDb != null) {
        final likedTracks =
            await playlistDao.loadTracksPage(likedDb.id, offset: 0, limit: 200);
        likedCount = likedTracks.length;
        likedArt = likedDb.thumbnail?.urlHigh ??
            likedDb.thumbnail?.url ??
            (likedTracks.isNotEmpty ? likedTracks.first.thumbnail.url : '');
      }
      final allPlaylists = await playlistDao.getAllPlaylists();
      final sorted = [...allPlaylists]..sort((a, b) {
          if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
          return b.updatedAt.compareTo(a.updatedAt);
        });
      final summaries = [
        for (final p in sorted.take(8))
          FallbackPlaylistSummary(
            name: p.name,
            imageUrl: p.thumbnail?.urlHigh ?? p.thumbnail?.url ?? '',
            fallbackUrl: p.thumbnail?.urlLow,
            isPinned: p.isPinned,
          ),
      ];
      if (!mounted) return;
      setState(() {
        _collections = collections;
        _localPlaylists = summaries;
        _likedCount = likedCount;
        _likedArt = likedArt;
        _ready = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _ready = true);
    }
  }

  Future<void> _playItem(JumpBackInItem item) async {
    if (_busyKey != null) return;
    if (item.kind == JumpBackInKind.track && item.track != null) {
      final recent = context.read<RecentlyCubit>().state.tracks;
      final idx = recent.indexWhere((t) => t.id == item.track!.id);
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(
              tracks: idx >= 0 ? recent : [item.track!],
              title: 'Recently',
            ),
            idx: idx >= 0 ? idx : 0,
            doPlay: true,
          );
      return;
    }

    setState(() => _busyKey = item.uniqueKey);
    try {
      switch (item.kind) {
        case JumpBackInKind.album:
          await CollectionQuickPlay.playAlbum(
            context,
            pluginId: item.pluginId,
            id: item.id,
            title: item.title,
            subtitle: item.subtitle,
            imageUrl: item.imageUrl,
            fallbackUrl: item.fallbackUrl,
          );
        case JumpBackInKind.playlist:
          await CollectionQuickPlay.playPlaylist(
            context,
            pluginId: item.pluginId,
            id: item.id,
            title: item.title,
            subtitle: item.subtitle,
            imageUrl: item.imageUrl,
            fallbackUrl: item.fallbackUrl,
          );
        case JumpBackInKind.chart:
          await CollectionQuickPlay.playChart(
            context,
            pluginId: item.pluginId,
            chartId: item.id,
            title: item.title,
            imageUrl: item.imageUrl,
            fallbackUrl: item.fallbackUrl,
          );
        case JumpBackInKind.liked:
          await CollectionQuickPlay.playLocalPlaylist(
            context,
            playlistName: DBProvider.likedPlaylist,
            isLiked: true,
          );
        case JumpBackInKind.localPlaylist:
          await CollectionQuickPlay.playLocalPlaylist(
            context,
            playlistName: item.id,
          );
        case JumpBackInKind.track:
          break;
      }
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  void _openDetails(JumpBackInItem item) {
    switch (item.kind) {
      case JumpBackInKind.album:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AlbumView(
              album: AlbumSummary(
                id: item.id,
                title: item.title,
                artists: const [],
                thumbnail: item.imageUrl.isNotEmpty
                    ? Artwork(
                        url: item.imageUrl,
                        urlLow: item.fallbackUrl,
                        layout: ImageLayout.square,
                      )
                    : null,
              ),
              pluginId: item.pluginId,
            ),
          ),
        );
      case JumpBackInKind.playlist:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OnlPlaylistView(
              playlist: PlaylistSummary(
                id: item.id,
                title: item.title,
                thumbnail: Artwork(
                  url: item.imageUrl,
                  urlLow: item.fallbackUrl,
                  layout: ImageLayout.square,
                ),
              ),
              pluginId: item.pluginId,
            ),
          ),
        );
      case JumpBackInKind.chart:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChartScreen(
              pluginId: item.pluginId,
              chartId: item.id,
              chartTitle: item.title,
            ),
          ),
        );
      case JumpBackInKind.liked:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const PlaylistView(
              initialPlaylistName: DBProvider.likedPlaylist,
            ),
          ),
        );
      case JumpBackInKind.localPlaylist:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlaylistView(initialPlaylistName: item.id),
          ),
        );
      case JumpBackInKind.track:
        if (item.track != null) {
          showMoreBottomSheet(context, item.track!, showSinglePlay: true);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return JumpBackInSkeleton(tileCount: widget.maxItems);
    }
    return BlocBuilder<RecentlyCubit, RecentlyCubitState>(
      builder: (context, recentState) {
        final items = buildJumpBackInItems(
          collections: _collections,
          likedCount: _likedCount,
          likedImageUrl: _likedArt,
          localPlaylists: _localPlaylists,
          recentTracks: recentState.tracks,
          maxItems: widget.maxItems,
        );
        if (items.isEmpty) return const SizedBox.shrink();

        final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
        return StreamBuilder<audio.MediaItem?>(
          stream: player.mediaItem,
          initialData: player.mediaItem.valueOrNull,
          builder: (context, snap) {
            final currentMediaId = snap.data?.id;
            final currentQueueTitle = snap.data?.album;
            return JumpBackInGridView(
              items: items,
              busyKey: _busyKey,
              activeTrackId: currentMediaId,
              activeQueueTitle: currentQueueTitle,
              onTap: _playItem,
              onLongPress: _openDetails,
            );
          },
        );
      },
    );
  }
}

/// Pure 2-column quick-play grid using lightweight [AppTheme.panel] surfaces
/// (no [LiquidSurface] shader on repeating tiles).
class JumpBackInGridView extends StatelessWidget {
  static const double tileHeight = 60;

  final List<JumpBackInItem> items;
  final String? busyKey;
  final String? activeTrackId;
  final String? activeQueueTitle;
  final ValueChanged<JumpBackInItem> onTap;
  final ValueChanged<JumpBackInItem> onLongPress;

  const JumpBackInGridView({
    super.key,
    required this.items,
    this.busyKey,
    this.activeTrackId,
    this.activeQueueTitle,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final rows = (items.length / 2).ceil();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 10),
            child: Text(
              'Jump Back In',
              style: HomeSectionTitle.style,
            ),
          ),
          for (var r = 0; r < rows; r++) ...[
            if (r > 0) const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _tile(items[r * 2])),
                const SizedBox(width: 8),
                Expanded(
                  child: (r * 2 + 1 < items.length)
                      ? _tile(items[r * 2 + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  bool _isActive(JumpBackInItem item) {
    if (item.kind == JumpBackInKind.track) {
      return activeTrackId != null && activeTrackId == item.id;
    }
    return activeQueueTitle != null &&
        activeQueueTitle!.isNotEmpty &&
        activeQueueTitle == item.title;
  }

  Widget _tile(JumpBackInItem item) {
    final busy = busyKey == item.uniqueKey;
    final active = _isActive(item);
    return GestureDetector(
      onLongPress: () => onLongPress(item),
      child: AfterglowPressSurface(
        borderRadius: BorderRadius.circular(14),
        pressScale: 0.96,
        onTap: () => onTap(item),
        child: Container(
          height: tileHeight,
          decoration: AppTheme.panel(14).copyWith(
            border: Border.all(
              color: active
                  ? AppTheme.accentColor1.withValues(alpha: 0.45)
                  : Colors.white.withValues(alpha: 0.09),
              width: active ? 1.0 : 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              SizedBox(
                width: 56,
                height: tileHeight,
                child: _artwork(item),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: active
                            ? AppTheme.accentColor1
                            : AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: AppTheme.accentColor1,
                    ),
                  ),
                )
              else if (active)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 16,
                    color: AppTheme.accentColor1,
                  ),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _artwork(JumpBackInItem item) {
    if (item.kind == JumpBackInKind.liked && item.imageUrl.isEmpty) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFB84D6E), Color(0xFF462F78)],
          ),
        ),
        child: const Center(
          child: Icon(
            Icons.favorite_rounded,
            size: 22,
            color: Colors.white,
          ),
        ),
      );
    }
    return AfterglowArtworkBox(
      imageUrl: item.imageUrl,
      fallbackUrl: item.fallbackUrl,
      width: 56,
      height: tileHeight,
      radius: 0,
      borderColor: Colors.transparent,
    );
  }
}
