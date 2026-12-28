import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';

/// Unlimited cross-app music discovery engine powering endless cover swiping.
///
/// Aggregates fresh candidates from across the entire Bloomee ecosystem:
/// 1. Radio tracks from the active track and rotating context-aware taste seeds
/// 2. Top Charts across ALL loaded chart-provider plugins
/// 3. Home sections (albums, playlists, tracks) across loaded content resolvers
///
/// Deduplicates across the session and ranks candidates with the upgraded
/// context-aware [Taste] model (time-of-day, weekend/weekday, skip penalty,
/// artist cooldown, and exploration bonus) so swiping endlessly keeps serving
/// fresh music beyond `My Mix` or any single queue.
class DiscoveryQueueService {
  DiscoveryQueueService(this._pluginService);

  final PluginService _pluginService;
  final Set<String> _servedIds = <String>{};
  int _chartCursor = 0;
  int _sectionCursor = 0;
  List<(String pluginId, String chartId)> _chartIndex = [];
  List<(String pluginId, String id, bool isAlbum)> _collectionIndex = [];
  bool _indexed = false;
  bool _isFetching = false;

  void resetSession() {
    _servedIds.clear();
    _chartCursor = 0;
    _sectionCursor = 0;
    _indexed = false;
  }

  /// Marks tracks already present in the user's active queue so discovery
  /// prioritizes genuinely new songs across charts and plugins.
  void markSeen(Iterable<String> trackIds) {
    _servedIds.addAll(trackIds);
  }

  Future<List<Track>> fetchNextBatch({
    required Track? seedTrack,
    required Iterable<String> excludeIds,
    int desired = 14,
  }) async {
    if (_isFetching) return const [];
    _isFetching = true;
    try {
      _servedIds.addAll(excludeIds);
      final taste = await loadTaste();
      final now = DateTime.now();

      final loadedIds = _pluginService
          .getLoadedPlugins()
          .where((id) => id.isNotEmpty && id != kLocalPluginId)
          .toList();

      if (!_indexed && loadedIds.isNotEmpty) {
        await _buildCatalogIndex(loadedIds);
        _indexed = true;
      }

      final pool = <Track>[];
      final radioIds = <String>{};
      final chartIds = <String>{};
      final freshIds = <String>{};
      final futures = <Future<void>>[];

      // 1. Seed radio tracks (from current track + rotating taste seed)
      if (seedTrack != null) {
        final parts = tryParseMediaId(seedTrack.id);
        if (parts != null && parts.pluginId != kLocalPluginId) {
          futures.add(
            _fetchRadio(parts.pluginId, parts.localId).then((tracks) {
              radioIds.addAll(tracks.map((t) => t.id));
              pool.addAll(tracks);
            }),
          );
        }
      }
      if (loadedIds.isNotEmpty) {
        final day = now.millisecondsSinceEpoch ~/ 86400000;
        final seedPlugin = loadedIds[_sectionCursor % loadedIds.length];
        for (final s in taste.seeds(seedPlugin, day, count: 1)) {
          final local = localIdOf(s.id);
          if (local != null && s.id != seedTrack?.id) {
            futures.add(
              _fetchRadio(seedPlugin, local).then((tracks) {
                radioIds.addAll(tracks.map((t) => t.id));
                pool.addAll(tracks);
              }),
            );
          }
        }
      }

      // 2. Pull the next chart from any chart-provider plugin (rotating forever)
      if (_chartIndex.isNotEmpty) {
        final (pid, cid) = _chartIndex[_chartCursor % _chartIndex.length];
        _chartCursor++;
        futures.add(
          _fetchChartTracks(pid, cid).then((tracks) {
            chartIds.addAll(tracks.map((t) => t.id));
            pool.addAll(tracks);
          }),
        );
      }

      // 3. Pull the next album or playlist from home sections (rotating forever)
      if (_collectionIndex.isNotEmpty) {
        final (pid, id, isAlbum) =
            _collectionIndex[_sectionCursor % _collectionIndex.length];
        _sectionCursor++;
        futures.add(
          _fetchCollectionTracks(pid, id, isAlbum: isAlbum).then((tracks) {
            freshIds.addAll(tracks.map((t) => t.id));
            pool.addAll(tracks);
          }),
        );
      }

      await Future.wait(futures);

      final unseen = pool
          .where((t) => t.id.isNotEmpty && !_servedIds.contains(t.id))
          .toList();

      // If every track in this page was seen before, rotate to another source
      // or fall back to an unexcluded track so unlimited swiping never dead-ends.
      final candidates = unseen.isNotEmpty
          ? unseen
          : pool.where((t) => t.id != seedTrack?.id).toList();

      if (candidates.isEmpty) return const [];

      final ranked = taste.rank(
        candidates,
        now: now,
        radio: radioIds,
        charts: chartIds,
        fresh: freshIds,
        seed: seedTrack,
        limit: desired,
        explore: true,
      );

      for (final t in ranked) {
        _servedIds.add(t.id);
      }
      log(
        'Discovery batch ready: ${ranked.length} tracks (${taste.dayPart.label})',
        name: 'DiscoveryQueueService',
      );
      return ranked;
    } catch (e) {
      log('Discovery batch failed: $e', name: 'DiscoveryQueueService');
      return const [];
    } finally {
      _isFetching = false;
    }
  }

  Future<void> _buildCatalogIndex(List<String> pluginIds) async {
    final charts = <(String, String)>[];
    final collections = <(String, String, bool)>[];

    await Future.wait([
      for (final pid in pluginIds.take(4)) ...[
        () async {
          try {
            final res = await _pluginService
                .execute(
                  pluginId: pid,
                  request: const PluginRequest.chartProvider(
                    ChartProviderCommand.getCharts(),
                  ),
                )
                .timeout(const Duration(seconds: 4));
            if (res is PluginResponse_Charts) {
              for (final c in res.field0) {
                charts.add((pid, c.id));
              }
            }
          } catch (_) {}
        }(),
        () async {
          try {
            final res = await _pluginService
                .execute(
                  pluginId: pid,
                  request: const PluginRequest.contentResolver(
                    ContentResolverCommand.getHomeSections(),
                  ),
                )
                .timeout(const Duration(seconds: 4));
            if (res is PluginResponse_HomeSections) {
              for (final s in res.field0) {
                for (final item in s.items) {
                  if (item is MediaItem_Album) {
                    final local = localIdOf(item.field0.id);
                    if (local != null) collections.add((pid, local, true));
                  } else if (item is MediaItem_Playlist) {
                    final local = localIdOf(item.field0.id);
                    if (local != null) collections.add((pid, local, false));
                  }
                }
              }
            }
          } catch (_) {}
        }(),
      ],
    ]);

    _chartIndex = charts;
    _collectionIndex = collections;
  }

  Future<List<Track>> _fetchRadio(String pluginId, String localId) async {
    try {
      final res = await _pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.contentResolver(
              ContentResolverCommand.getRadioTracks(id: localId),
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (res is PluginResponse_MoreTracks) return res.field0.items;
    } catch (_) {}
    return const [];
  }

  Future<List<Track>> _fetchChartTracks(String pluginId, String chartId) async {
    try {
      final res = await _pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.chartProvider(
              ChartProviderCommand.getChartDetails(id: chartId),
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (res is PluginResponse_ChartDetails) {
        return res.field0
            .map((e) => e.item)
            .whereType<MediaItem_Track>()
            .map((e) => e.field0)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<List<Track>> _fetchCollectionTracks(
    String pluginId,
    String localId, {
    required bool isAlbum,
  }) async {
    try {
      final cmd = isAlbum
          ? ContentResolverCommand.getAlbumDetails(id: localId)
          : ContentResolverCommand.getPlaylistDetails(id: localId);
      final res = await _pluginService
          .execute(
            pluginId: pluginId,
            request: PluginRequest.contentResolver(cmd),
          )
          .timeout(const Duration(seconds: 5));
      if (res is PluginResponse_AlbumDetails) return res.field0.tracks.items;
      if (res is PluginResponse_PlaylistDetails) return res.field0.tracks.items;
    } catch (_) {}
    return const [];
  }
}
