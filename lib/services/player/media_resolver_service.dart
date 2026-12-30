import 'package:Bloomee/services/download/download_storage.dart';
import 'dart:developer';
import 'android_spatial.dart';
import 'spatial_audio.dart';
import 'dart:async';

import 'package:Bloomee/core/events/global_event_bus.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/errors/plugin_exceptions.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

class ResolvedMediaSource {
  final Uri uri;
  final bool isOffline;
  final bool atmos;
  final bool isLosslessOrHiRes;
  final bool isWifi;
  final BigInt? expiresAt;
  final int? sourceBits;
  final int? sourceRate;

  // Plugins report Unix seconds. Never activate an expired standby source.
  bool get safeToPreload =>
      expiresAt == null ||
      expiresAt! >
          BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 15);
  final Map<String, String>? headers;

  const ResolvedMediaSource({
    required this.uri,
    required this.isOffline,
    this.atmos = false,
    this.isLosslessOrHiRes = false,
    this.isWifi = false,
    this.expiresAt,
    this.headers,
    this.sourceBits,
    this.sourceRate,
  });
}

/// Resolves a [Track] into a playable [Uri].
///
/// Resolution order:
/// 1. Local downloaded file (offline).
/// 2. Plugin system — asks the owning plugin for stream URIs via [GetStreams].
class MediaResolverService {
  SpatialMode mode = SpatialMode.off;
  void invalidate() => _resolutions.clear();

  final Map<String, Future<ResolvedMediaSource>> _resolutions = {};
  final DownloadDAO _downloadDao;
  final SettingsDAO _settingsDao;
  final PluginService _pluginService;
  final Future<NetworkRouteType> Function()? _networkRouteProvider;

  MediaResolverService({
    required DownloadDAO downloadDao,
    required SettingsDAO settingsDao,
    required PluginService pluginService,
    Future<NetworkRouteType> Function()? networkRouteProvider,
  })  : _downloadDao = downloadDao,
        _settingsDao = settingsDao,
        _pluginService = pluginService,
        _networkRouteProvider = networkRouteProvider;

  Future<NetworkRouteType> _detectNetworkRoute() async {
    final override = _networkRouteProvider;
    if (override != null) return override();
    try {
      final routes = await Connectivity().checkConnectivity();
      if (routes.contains(ConnectivityResult.wifi) ||
          routes.contains(ConnectivityResult.ethernet)) {
        return NetworkRouteType.wifi;
      }
      if (routes.contains(ConnectivityResult.mobile)) {
        return NetworkRouteType.mobile;
      }
      return NetworkRouteType.other;
    } catch (_) {
      return NetworkRouteType.other;
    }
  }

  /// Factory that creates its own DAO instances from [DBProvider.db].
  factory MediaResolverService.create(PluginService pluginService) {
    final trackDao = TrackDAO(DBProvider.db);
    final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
    return MediaResolverService(
      downloadDao: DownloadDAO(DBProvider.db, trackDao, playlistDao),
      settingsDao: SettingsDAO(DBProvider.db),
      pluginService: pluginService,
    );
  }

  /// Resolve [track] into a playable URI.
  Future<ResolvedMediaSource> resolve(Track track) {
    final existing = _resolutions[track.id];
    if (existing != null) return existing;
    // CancelableOperation/timeout only stop the Dart waiter; the WASM call
    // continues. Share that work with preload/retry instead of queuing a
    // second extraction behind the same plugin's mutex.
    final pending = _resolve(track);
    _resolutions[track.id] = pending;
    void clear() {
      if (identical(_resolutions[track.id], pending)) {
        _resolutions.remove(track.id);
      }
    }

    unawaited(pending.then<void>((_) => clear(),
        onError: (Object error, StackTrace stack) => clear()));
    return pending;
  }

  Future<ResolvedMediaSource> _resolve(Track track) async {
    // 1. Check for an offline/downloaded version.
    try {
      final down = await _downloadDao.getDownloadRecord(track.id);
      if (down != null) {
        log('Playing Offline: ${track.title}', name: 'MediaResolverService');
        return ResolvedMediaSource(
          uri: DownloadStorage.mediaUri(down.filePath, down.fileName),
          isOffline: true,
        );
      }
    } catch (e) {
      log('Download check failed: $e', name: 'MediaResolverService');
      // Non-fatal — continue to online resolution
    }

    // 2. Plugin-based stream resolution.
    final parts = tryParseMediaId(track.id);
    if (parts == null) {
      GlobalEventBus.instance.emitError(
        AppError.malformedMediaId(rawId: track.id),
      );
      throw Exception(
        'Cannot resolve stream for "${track.title}" — '
        'malformed media ID: "${track.id}"',
      );
    }

    if (parts.pluginId == 'local') {
      throw Exception(
        'Local file not found for "${track.title}" — '
        'it may have been deleted or moved.',
      );
    }

    log(
        'Resolving streams for "${track.title}" '
        '(plugin: ${parts.pluginId}, id: ${parts.localId})',
        name: 'MediaResolverService');

    PluginResponse response;
    try {
      response = await _pluginService.execute(
        pluginId: parts.pluginId,
        request: PluginRequest.contentResolver(
          ContentResolverCommand.getStreams(id: parts.localId),
        ),
      );
    } on PluginException catch (e) {
      if (e is PluginNotLoadedException) {
        GlobalEventBus.instance.emitError(
          AppError.pluginNotLoaded(pluginId: parts.pluginId, mediaId: track.id),
        );
      } else {
        GlobalEventBus.instance.emitError(
          AppError.pluginError(
            pluginId: parts.pluginId,
            message: e.message,
          ),
        );
      }
      rethrow;
    }

    return response.when(
      streams: (streams) async {
        if (streams.isEmpty) {
          throw Exception('No streams returned for "${track.title}"');
        }

        final [storedQuality, storedWifi, storedMobile] = await Future.wait([
          _settingsDao.getSettingStr(SettingKeys.strmQuality),
          _settingsDao.getSettingStr(SettingKeys.strmQualityWifi),
          _settingsDao.getSettingStr(SettingKeys.strmQualityMobile),
        ]);
        final normalizedQuality = normalizeStoredStreamQualityLabel(
          storedQuality,
          fallback: AudioStreamQualityPreference.high.label,
        );
        if (storedQuality != normalizedQuality) {
          await _settingsDao.putSettingStr(
            SettingKeys.strmQuality,
            normalizedQuality,
          );
        }
        final route = await _detectNetworkRoute();
        final preference = resolveNetworkStreamQuality(
          wifiQuality: storedWifi,
          mobileQuality: storedMobile,
          legacyQuality: normalizedQuality,
          route: route,
        );
        final selectedStream = StreamQualitySelector.selectPlaybackStream(
          streams,
          preference: preference,
          preferAtmos: mode == SpatialMode.hdmi,
          preferSurround: mode == SpatialMode.android &&
              (await AndroidSpatial.status()).ready,
        );
        final streamUrl = selectedStream?.url.trim();

        if (streamUrl == null || streamUrl.isEmpty) {
          throw Exception(
            'Streams returned for "${track.title}" contain no playable URL',
          );
        }

        final uri = Uri.tryParse(streamUrl);
        if (uri == null ||
            uri.scheme.isEmpty ||
            (uri.scheme != 'http' &&
                uri.scheme != 'https' &&
                uri.scheme != 'file')) {
          throw Exception(
            'Invalid stream URL for "${track.title}": $streamUrl',
          );
        }

        final resolution = selectedStream == null
            ? (0, 0)
            : StreamQualitySelector.parseResolution(selectedStream);
        final isLossless = selectedStream != null &&
            (selectedStream.quality == Quality.lossless ||
                StreamQualitySelector.isAtmos(selectedStream));

        return ResolvedMediaSource(
          uri: uri,
          isOffline: false,
          expiresAt: selectedStream?.expiresAt,
          atmos: selectedStream != null &&
              StreamQualitySelector.isAtmos(selectedStream),
          isLosslessOrHiRes: isLossless,
          isWifi: route == NetworkRouteType.wifi,
          headers: selectedStream == null
              ? null
              : streamHeadersToMap(selectedStream.headers),
          sourceBits: resolution.$1 > 0 ? resolution.$1 : null,
          sourceRate: resolution.$2 > 0 ? resolution.$2 : null,
        );
      },
      trackDetails: (_) =>
          throw Exception('Unexpected response type: trackDetails'),
      albumDetails: (_) =>
          throw Exception('Unexpected response type: albumDetails'),
      artistDetails: (_) =>
          throw Exception('Unexpected response type: artistDetails'),
      playlistDetails: (_) =>
          throw Exception('Unexpected response type: playlistDetails'),
      search: (_) => throw Exception('Unexpected response type: search'),
      moreTracks: (_) =>
          throw Exception('Unexpected response type: moreTracks'),
      moreAlbums: (_) =>
          throw Exception('Unexpected response type: moreAlbums'),
      homeSections: (_) =>
          throw Exception('Unexpected response type: homeSections'),
      loadMoreItems: (_) =>
          throw Exception('Unexpected response type: loadMoreItems'),
      charts: (_) => throw Exception('Unexpected response type: charts'),
      chartDetails: (_) =>
          throw Exception('Unexpected response type: chartDetails'),
      segments: (_) => throw Exception('Unexpected response type: segments'),
      lyricsResult: (_) =>
          throw Exception('Unexpected response type: lyricsResult'),
      lyricsSearchResults: (_) =>
          throw Exception('Unexpected response type: lyricsSearchResults'),
      lyricsById: (_, __) =>
          throw Exception('Unexpected response type: lyricsById'),
      suggestions: (_) =>
          throw Exception('Unexpected response type: suggestions'),
      canHandle: (_) => throw Exception('Unexpected response type: canHandle'),
      collectionInfo: (_) =>
          throw Exception('Unexpected response type: collectionInfo'),
      importTracks: (_) =>
          throw Exception('Unexpected response type: importTracks'),
      ack: () => throw Exception('Unexpected response type: ack'),
    );
  }
}
