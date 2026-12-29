import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/events/global_event_bus.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/meta_resolver/chart_item_resolver.dart';
import 'package:Bloomee/services/recommendations/recent_collections_store.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Shared quick-play helpers reused by `JumpBackInGrid` and `AfterglowExploreTab`.
///
/// Always guards against unloaded plugins via [requirePlugin], logs launches
/// into [RecentCollectionsStore], and surfaces clear errors via [SnackbarService].
class CollectionQuickPlay {
  CollectionQuickPlay._();

  static Future<bool> playAlbum(
    BuildContext context, {
    required String pluginId,
    required String id,
    required String title,
    String subtitle = '',
    String imageUrl = '',
    String? fallbackUrl,
  }) async {
    final loaded = context.read<PluginBloc>().state.loadedPluginIds;
    if (!requirePlugin(pluginId, loaded)) return false;

    try {
      final localId = localIdOf(id) ?? id;
      final response = await ServiceLocator.pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.contentResolver(
              ContentResolverCommand.getAlbumDetails(id: localId),
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (response is! PluginResponse_AlbumDetails) {
        SnackbarService.showMessage('Could not load "$title"');
        return false;
      }
      final tracks = response.field0.tracks.items;
      if (tracks.isEmpty) {
        SnackbarService.showMessage('No playable tracks in "$title"');
        return false;
      }

      if (!context.mounted) return false;
      final art = response.field0.summary.thumbnail?.urlHigh ??
          response.field0.summary.thumbnail?.url ??
          imageUrl;
      await RecentCollectionsStore.record(RecentCollectionEntry(
        type: RecentCollectionType.album,
        id: id,
        pluginId: pluginId,
        title: title,
        subtitle: subtitle.isNotEmpty ? subtitle : 'Album',
        imageUrl: art,
        fallbackUrl: fallbackUrl ?? response.field0.summary.thumbnail?.url,
        playedAt: DateTime.now(),
      ));
      if (!context.mounted) return false;
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracks, title: title),
            idx: 0,
            doPlay: true,
          );
      return true;
    } catch (_) {
      SnackbarService.showMessage('Failed to play "$title"');
      return false;
    }
  }

  static Future<bool> playPlaylist(
    BuildContext context, {
    required String pluginId,
    required String id,
    required String title,
    String subtitle = '',
    String imageUrl = '',
    String? fallbackUrl,
  }) async {
    final loaded = context.read<PluginBloc>().state.loadedPluginIds;
    if (!requirePlugin(pluginId, loaded)) return false;

    try {
      final localId = localIdOf(id) ?? id;
      final response = await ServiceLocator.pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.contentResolver(
              ContentResolverCommand.getPlaylistDetails(id: localId),
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (response is! PluginResponse_PlaylistDetails) {
        SnackbarService.showMessage('Could not load "$title"');
        return false;
      }
      final tracks = response.field0.tracks.items;
      if (tracks.isEmpty) {
        SnackbarService.showMessage('No playable tracks in "$title"');
        return false;
      }

      if (!context.mounted) return false;
      final art = response.field0.summary.thumbnail.urlHigh ??
          response.field0.summary.thumbnail.url;
      await RecentCollectionsStore.record(RecentCollectionEntry(
        type: RecentCollectionType.playlist,
        id: id,
        pluginId: pluginId,
        title: title,
        subtitle: subtitle.isNotEmpty ? subtitle : 'Playlist',
        imageUrl: art.isNotEmpty ? art : imageUrl,
        fallbackUrl: fallbackUrl ?? response.field0.summary.thumbnail.url,
        playedAt: DateTime.now(),
      ));
      if (!context.mounted) return false;
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracks, title: title),
            idx: 0,
            doPlay: true,
          );
      return true;
    } catch (_) {
      SnackbarService.showMessage('Failed to play "$title"');
      return false;
    }
  }

  static Future<bool> playChart(
    BuildContext context, {
    required String pluginId,
    required String chartId,
    required String title,
    String imageUrl = '',
    String? fallbackUrl,
  }) async {
    final loaded = context.read<PluginBloc>().state.loadedPluginIds;
    if (!requirePlugin(pluginId, loaded)) return false;

    try {
      final localId = localIdOf(chartId) ?? chartId;
      final response = await ServiceLocator.pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.chartProvider(
              ChartProviderCommand.getChartDetails(id: localId),
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (response is! PluginResponse_ChartDetails ||
          response.field0.isEmpty) {
        SnackbarService.showMessage('Could not load "$title"');
        return false;
      }

      final items = response.field0;
      final directTracks = [
        for (final ci in items)
          if (ci.item is MediaItem_Track) (ci.item as MediaItem_Track).field0,
      ];

      if (!context.mounted) return false;
      List<Track> tracksToPlay = directTracks;
      if (tracksToPlay.isEmpty) {
        final plugins = context.read<PluginBloc>().state;
        final priority = context.read<SettingsCubit>().state.resolverPriority;
        final available =
            plugins.loadedContentResolvers.map((p) => p.manifest.id).toList();
        final resolverIds = [
          ...priority.where(available.contains),
          ...available.where((id) => !priority.contains(id)),
        ];
        final resolver = ChartItemResolver.create(ServiceLocator.pluginService);
        final resolved = await resolver.resolve(
          chartItem: items.first,
          resolverPluginIds: resolverIds,
        );
        if (resolved != null) {
          tracksToPlay = [resolved.resolvedTrack];
        }
      }

      if (tracksToPlay.isEmpty) {
        SnackbarService.showMessage('No playable tracks found in "$title"');
        return false;
      }

      if (!context.mounted) return false;
      await RecentCollectionsStore.record(RecentCollectionEntry(
        type: RecentCollectionType.chart,
        id: chartId,
        pluginId: pluginId,
        title: title,
        subtitle: 'Top Chart',
        imageUrl: imageUrl,
        fallbackUrl: fallbackUrl,
        playedAt: DateTime.now(),
      ));
      if (!context.mounted) return false;
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracksToPlay, title: title),
            idx: 0,
            doPlay: true,
          );
      return true;
    } catch (_) {
      SnackbarService.showMessage('Failed to play "$title"');
      return false;
    }
  }

  static Future<bool> playArtist(
    BuildContext context, {
    required String pluginId,
    required String id,
    required String name,
  }) async {
    final loaded = context.read<PluginBloc>().state.loadedPluginIds;
    if (!requirePlugin(pluginId, loaded)) return false;

    try {
      final localId = localIdOf(id) ?? id;
      final response = await ServiceLocator.pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.contentResolver(
              ContentResolverCommand.getArtistDetails(id: localId),
            ),
          )
          .timeout(const Duration(seconds: 10));

      if (response is! PluginResponse_ArtistDetails ||
          response.field0.topTracks.isEmpty) {
        return false;
      }
      if (!context.mounted) return false;
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: response.field0.topTracks, title: name),
            idx: 0,
            doPlay: true,
          );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> playLocalPlaylist(
    BuildContext context, {
    required String playlistName,
    bool isLiked = false,
  }) async {
    try {
      final trackDao = TrackDAO(DBProvider.db);
      final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
      final dbPlaylist = await playlistDao.getPlaylistByName(playlistName);
      if (dbPlaylist == null) {
        SnackbarService.showMessage('Playlist "$playlistName" not found');
        return false;
      }
      final tracks =
          await playlistDao.loadTracksPage(dbPlaylist.id, offset: 0, limit: 500);
      if (tracks.isEmpty) {
        SnackbarService.showMessage('"$playlistName" has no tracks yet');
        return false;
      }

      if (!context.mounted) return false;
      final imageUrl =
          dbPlaylist.thumbnail?.urlHigh ?? dbPlaylist.thumbnail?.url ?? tracks.first.thumbnail.url;
      await RecentCollectionsStore.record(RecentCollectionEntry(
        type: isLiked
            ? RecentCollectionType.liked
            : RecentCollectionType.localPlaylist,
        id: playlistName,
        title: isLiked ? 'Liked Songs' : playlistName,
        subtitle: isLiked ? '${tracks.length} songs' : 'Playlist',
        imageUrl: imageUrl,
        fallbackUrl: tracks.first.thumbnail.urlLow,
        playedAt: DateTime.now(),
      ));
      if (!context.mounted) return false;
      await context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(
              tracks: tracks,
              title: isLiked ? 'Liked Songs' : playlistName,
            ),
            idx: 0,
            doPlay: true,
          );
      return true;
    } catch (_) {
      SnackbarService.showMessage('Failed to play "$playlistName"');
      return false;
    }
  }
}
