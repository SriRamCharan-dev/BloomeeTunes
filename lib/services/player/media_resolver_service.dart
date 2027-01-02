import 'package:Bloomee/services/download/download_storage.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:developer';
import 'android_spatial.dart';
import 'spatial_audio.dart';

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
import 'package:Bloomee/services/meta_resolver/cross_plugin_resolver.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:Bloomee/src/rust/api/plugin/plugin_info.dart';
import 'package:Bloomee/src/rust/api/plugin/types.dart';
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
  final Quality? quality;
  final String? format;
  final int? bitrateBps;
  final String? sourcePluginId;
  final bool adaptiveStepDownActive;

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
    this.quality,
    this.format,
    this.bitrateBps,
    this.sourcePluginId,
    this.adaptiveStepDownActive = false,
  });
}

class _WifiUpgradeCacheEntry {
  final ResolvedMediaSource? upgradedSource;
  final DateTime expiresAt;

  const _WifiUpgradeCacheEntry({
    required this.upgradedSource,
    required this.expiresAt,
  });
}

/// Resolves a [Track] into a playable [Uri].
///
/// Resolution order:
/// 1. Local downloaded file (offline).
/// 2. Plugin system — asks the owning plugin for stream URIs via [GetStreams].
/// 3. Optional playback-time Wi-Fi upgrade — queries up to 2 already-installed
///    content-resolver plugins when [SettingKeys.preferHighestBitrateWifi] is
///    enabled on Wi-Fi without mutating queues, playlists, lyrics, or history.
class MediaResolverService {
  static const int maxCrossPluginAlternates = 2;
  static const Duration crossPluginSearchTimeout = Duration(seconds: 4);
  static const Duration crossPluginStreamTimeout = Duration(seconds: 6);
  static const Duration crossPluginUpgradeBudget = Duration(seconds: 8);
  static const Duration totalResolutionBudget = Duration(seconds: 40);
  static const Duration minUpgradeRemainingBudget = Duration(seconds: 2);
  static const int crossPluginCacheCapacity = 64;
  static const Duration crossPluginCacheTtl = Duration(minutes: 30);
  static const double crossPluginMinConfidence = 0.90;

  static final Object _crossPluginUpgradeZoneKey = Object();

  SpatialMode mode = SpatialMode.off;

  void invalidate() {
    _resolutions.clear();
    invalidateWifiUpgradeCache();
  }

  void invalidateWifiUpgradeCache() {
    _wifiUpgradeCacheEpoch++;
    _wifiUpgradeCache.clear();
    _wifiUpgradePluginsKey = null;
  }

  final Map<String, Future<ResolvedMediaSource>> _resolutions = {};
  final LinkedHashMap<String, _WifiUpgradeCacheEntry> _wifiUpgradeCache =
      LinkedHashMap();
  final DownloadDAO _downloadDao;
  final SettingsDAO _settingsDao;
  final PluginService _pluginService;
  final CrossPluginResolver _crossPluginResolver;
  final AdaptiveMobileQualityController _adaptiveQuality;
  final Future<NetworkRouteType> Function()? _networkRouteProvider;
  final bool Function()? _preferHighestBitrateWifiProvider;
  final Future<List<String>> Function()? _alternatePluginsProvider;
  final Future<List<ScoredTrackCandidate>> Function({
    required Track source,
    required List<String> pluginIds,
  })? _crossPluginSearchFn;
  final Future<ResolvedMediaSource> Function({
    required Track candidate,
    required AudioStreamQualityPreference preference,
  })? _resolveAlternateStreamFn;
  final bool Function({
    required Track source,
    required Track candidate,
  })? _isStrongMatchFn;
  final DateTime Function() _clock;
  final Duration _crossPluginUpgradeBudget;
  final Duration _totalResolutionBudget;

  int _wifiUpgradeCacheEpoch = 0;
  bool? _preferHighestBitrateWifiOverride;
  String? _wifiUpgradePluginsKey;
  String? _lastConfiguredMobilePref;

  AdaptiveMobileQualityController get adaptiveQuality => _adaptiveQuality;

  MediaResolverService({
    required DownloadDAO downloadDao,
    required SettingsDAO settingsDao,
    required PluginService pluginService,
    Future<NetworkRouteType> Function()? networkRouteProvider,
    AdaptiveMobileQualityController? adaptiveQualityController,
    bool Function()? preferHighestBitrateWifiProvider,
    Future<List<String>> Function()? alternatePluginsProvider,
    Future<List<ScoredTrackCandidate>> Function({
      required Track source,
      required List<String> pluginIds,
    })? crossPluginSearchFn,
    Future<ResolvedMediaSource> Function({
      required Track candidate,
      required AudioStreamQualityPreference preference,
    })? resolveAlternateStreamFn,
    bool Function({
      required Track source,
      required Track candidate,
    })? isStrongMatchFn,
    DateTime Function()? clock,
    Duration? crossPluginUpgradeBudget,
    Duration? totalResolutionBudget,
  })  : _downloadDao = downloadDao,
        _settingsDao = settingsDao,
        _pluginService = pluginService,
        _crossPluginResolver = CrossPluginResolver(
          pluginService: pluginService,
          pluginTimeout: crossPluginSearchTimeout,
        ),
        _adaptiveQuality =
            adaptiveQualityController ?? AdaptiveMobileQualityController(),
        _networkRouteProvider = networkRouteProvider,
        _preferHighestBitrateWifiProvider = preferHighestBitrateWifiProvider,
        _alternatePluginsProvider = alternatePluginsProvider,
        _crossPluginSearchFn = crossPluginSearchFn,
        _resolveAlternateStreamFn = resolveAlternateStreamFn,
        _isStrongMatchFn = isStrongMatchFn,
        _clock = clock ?? DateTime.now,
        _crossPluginUpgradeBudget = crossPluginUpgradeBudget ??
            MediaResolverService.crossPluginUpgradeBudget,
        _totalResolutionBudget =
            totalResolutionBudget ?? MediaResolverService.totalResolutionBudget;

  /// Maps `connectivity_plus` routes with Wi-Fi/ethernet taking precedence
  /// over cellular data.
  static NetworkRouteType classifyConnectivity(
    List<ConnectivityResult> routes,
  ) {
    if (routes.contains(ConnectivityResult.wifi) ||
        routes.contains(ConnectivityResult.ethernet)) {
      return NetworkRouteType.wifi;
    }
    if (routes.contains(ConnectivityResult.mobile)) {
      return NetworkRouteType.mobile;
    }
    return NetworkRouteType.other;
  }

  /// Updates the cached opt-in Wi-Fi cross-plugin routing flag and clears
  /// previous upgrade cache entries.
  void setPreferHighestBitrateWifi(bool enabled) {
    _preferHighestBitrateWifiOverride = enabled;
    invalidateWifiUpgradeCache();
  }

  bool recordNetworkRecovery({
    required NetworkRouteType route,
    required bool online,
    required PlayerErrorType errorType,
    String? configuredPreference,
  }) =>
      _adaptiveQuality.recordRecovery(
        route: route,
        online: online,
        errorType: errorType,
        configuredPreference: configuredPreference ?? _lastConfiguredMobilePref,
      );

  bool recordHealthyPlay({required NetworkRouteType route}) =>
      _adaptiveQuality.recordHealthyPlay(route: route);

  void resetAdaptiveQuality() => _adaptiveQuality.reset();

  NetworkRouteType? _lastRoute;
  void onNetworkRouteChanged(NetworkRouteType route) {
    if (_lastRoute != route) {
      _lastRoute = route;
      invalidate();
    }
    _adaptiveQuality.onNetworkRoute(route);
  }

  /// Returns true when [trackId] is a local media ID or has a persisted
  /// offline download record. Never throws.
  Future<bool> isTrackOfflineOrLocal(String trackId) async {
    if (isLocalMediaId(trackId)) return true;
    try {
      return (await _downloadDao.getDownloadRecord(trackId)) != null;
    } catch (_) {
      return false;
    }
  }

  Future<NetworkRouteType> _detectNetworkRoute() async {
    final override = _networkRouteProvider;
    if (override != null) return override();
    try {
      final routes = await Connectivity().checkConnectivity();
      return classifyConnectivity(routes);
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
    final inUpgradeZone = Zone.current[_crossPluginUpgradeZoneKey] == true;
    if (!inUpgradeZone) {
      final existing = _resolutions[track.id];
      if (existing != null) return existing;
    }
    // CancelableOperation/timeout only stop the Dart waiter; the WASM call
    // continues. Share that work with preload/retry instead of queuing a
    // second extraction behind the same plugin's mutex.
    final pending = _resolve(
      track,
      allowCrossPluginUpgrade: !inUpgradeZone,
    );
    if (inUpgradeZone) return pending;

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

  Future<ResolvedMediaSource> _resolve(
    Track track, {
    required bool allowCrossPluginUpgrade,
  }) async {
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

    return _resolveOnline(
      track,
      parts: parts,
      allowCrossPluginUpgrade: allowCrossPluginUpgrade,
    );
  }

  Future<ResolvedMediaSource> _resolveOnline(
    Track track, {
    required MediaIdParts parts,
    AudioStreamQualityPreference? preferenceOverride,
    NetworkRouteType? routeOverride,
    required bool allowCrossPluginUpgrade,
  }) async {
    log(
        'Resolving streams for "${track.title}" '
        '(plugin: ${parts.pluginId}, id: ${parts.localId})',
        name: 'MediaResolverService');

    final resolutionStartedAt = _clock();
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

        final route = routeOverride ?? await _detectNetworkRoute();
        AudioStreamQualityPreference configuredPreference;
        AudioStreamQualityPreference preference;
        var adaptiveStepDownActive = false;

        if (preferenceOverride != null) {
          configuredPreference = preferenceOverride;
          preference = preferenceOverride;
        } else {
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
          configuredPreference = resolveNetworkStreamQuality(
            wifiQuality: storedWifi,
            mobileQuality: storedMobile,
            legacyQuality: normalizedQuality,
            route: route,
          );
          if (route == NetworkRouteType.wifi) {
            _adaptiveQuality.reset();
            preference = configuredPreference;
          } else if (route == NetworkRouteType.mobile) {
            _lastConfiguredMobilePref = configuredPreference.label;
            final effectiveLabel = _adaptiveQuality.effectivePreference(
              configuredPreference.label,
              route: route,
            );
            preference = AudioStreamQualityPreferenceX.fromStored(
              effectiveLabel,
            );
            adaptiveStepDownActive = _adaptiveQuality.isSteppedDown &&
                preference != configuredPreference;
          } else {
            preference = configuredPreference;
          }
        }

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
        final parsedBitrateBps = selectedStream == null
            ? 0
            : StreamQualitySelector.parseFormatBitrateBps(selectedStream);
        final isLossless = selectedStream != null &&
            (selectedStream.quality == Quality.lossless ||
                StreamQualitySelector.isAtmos(selectedStream));

        final baseSource = ResolvedMediaSource(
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
          quality: selectedStream?.quality,
          format: selectedStream?.format,
          bitrateBps: parsedBitrateBps > 0 ? parsedBitrateBps : null,
          sourcePluginId: parts.pluginId,
          adaptiveStepDownActive: adaptiveStepDownActive,
        );

        if (!allowCrossPluginUpgrade ||
            route != NetworkRouteType.wifi ||
            parts.pluginId == kLocalPluginId) {
          return baseSource;
        }

        return _maybeUpgradeOnWifi(
          track: track,
          originalPluginId: parts.pluginId,
          wifiPreference: configuredPreference,
          baseSource: baseSource,
          resolutionStartedAt: resolutionStartedAt,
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

  Future<bool> _isPreferHighestBitrateWifiEnabled() async {
    final override = _preferHighestBitrateWifiOverride;
    if (override != null) return override;
    final provider = _preferHighestBitrateWifiProvider;
    if (provider != null) return provider();
    try {
      return await _settingsDao
              .getSettingBool(SettingKeys.preferHighestBitrateWifi) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> _getAlternatePluginIds() async {
    final provider = _alternatePluginsProvider;
    if (provider != null) {
      try {
        return await provider();
      } catch (_) {
        return const [];
      }
    }
    try {
      final loaded = _pluginService.getLoadedPlugins();
      if (loaded.isEmpty) return const [];
      final priorityRaw = await _settingsDao.getSettingStr(
            SettingKeys.resolverPriority,
            defaultValue: '[]',
          ) ??
          '[]';
      var priority = const <String>[];
      try {
        priority = (jsonDecode(priorityRaw) as List).cast<String>();
      } catch (_) {}
      int rank(PluginInfo p) {
        final idx = priority.indexOf(p.manifest.id);
        return idx == -1 ? priority.length : idx;
      }

      final loadedIds = loaded.toSet();
      final resolvers = (await _pluginService.getAvailablePlugins())
          .where((p) =>
              p.pluginType == PluginType.contentResolver &&
              loadedIds.contains(p.manifest.id))
          .toList()
        ..sort((a, b) {
          final byRank = rank(a).compareTo(rank(b));
          return byRank != 0 ? byRank : a.name.compareTo(b.name);
        });
      return [for (final p in resolvers) p.manifest.id];
    } catch (e) {
      log('Alternate plugin discovery failed: $e',
          name: 'MediaResolverService');
      return const [];
    }
  }

  Future<List<ScoredTrackCandidate>> _defaultCrossPluginSearch({
    required Track source,
    required List<String> pluginIds,
  }) async {
    final target = TrackMatchTarget.fromTrack(source);
    return _crossPluginResolver.resolveTrack(
      target: target,
      pluginIds: pluginIds,
      limit: maxCrossPluginAlternates * 2,
      minConfidence: crossPluginMinConfidence,
      earlyAcceptThreshold: 0.99,
      sequential: false,
      excludeTrackIds: {source.id},
      queries: _crossPluginResolver
          .buildTrackQueries(target)
          .take(2)
          .toList(growable: false),
    );
  }

  Future<ResolvedMediaSource> _defaultResolveAlternateStream({
    required Track candidate,
    required AudioStreamQualityPreference preference,
  }) async {
    final parts = tryParseMediaId(candidate.id);
    if (parts == null || parts.pluginId == kLocalPluginId) {
      throw Exception('Invalid alternate media ID: ${candidate.id}');
    }
    return _resolveOnline(
      candidate,
      parts: parts,
      preferenceOverride: preference,
      routeOverride: NetworkRouteType.wifi,
      allowCrossPluginUpgrade: false,
    );
  }

  bool _isStrongMatch(Track source, Track candidate) {
    final fn = _isStrongMatchFn;
    if (fn != null) {
      return fn(source: source, candidate: candidate);
    }
    try {
      return _crossPluginResolver.isStrongMatch(
        TrackMatchTarget.fromTrack(source),
        candidate,
      );
    } catch (_) {
      return false;
    }
  }

  Future<ResolvedMediaSource> _maybeUpgradeOnWifi({
    required Track track,
    required String originalPluginId,
    required AudioStreamQualityPreference wifiPreference,
    required ResolvedMediaSource baseSource,
    required DateTime resolutionStartedAt,
  }) async {
    if (baseSource.isOffline ||
        baseSource.atmos ||
        Zone.current[_crossPluginUpgradeZoneKey] == true) {
      return baseSource;
    }

    var epoch = _wifiUpgradeCacheEpoch;
    Future<bool> isStillValid() async {
      if (epoch != _wifiUpgradeCacheEpoch) return false;
      if (!await _isPreferHighestBitrateWifiEnabled()) return false;
      return epoch == _wifiUpgradeCacheEpoch;
    }

    if (!await isStillValid()) {
      return baseSource;
    }

    final allowsUpgrade = wifiPreference == AudioStreamQualityPreference.high ||
        wifiPreference == AudioStreamQualityPreference.lossless ||
        wifiPreference == AudioStreamQualityPreference.hiRes;
    if (!allowsUpgrade) return baseSource;

    // Already at peak allowed lossless tier with no higher ceiling.
    if (baseSource.quality == Quality.lossless) {
      if (wifiPreference == AudioStreamQualityPreference.lossless) {
        return baseSource;
      }
      final alreadyHiRes = (baseSource.sourceBits ?? 0) >= 24 &&
          (baseSource.sourceRate ?? 0) > 48000;
      if (wifiPreference == AudioStreamQualityPreference.hiRes &&
          alreadyHiRes) {
        return baseSource;
      }
    }

    final originElapsedRaw = _clock().difference(resolutionStartedAt);
    final originElapsed =
        originElapsedRaw.isNegative ? Duration.zero : originElapsedRaw;
    final totalRemaining = _totalResolutionBudget - originElapsed;
    if (totalRemaining < minUpgradeRemainingBudget) {
      log(
        'Wi-Fi upgrade skipped for ${track.id}: origin took ${originElapsed.inMilliseconds}ms',
        name: 'MediaResolverService',
      );
      return baseSource;
    }
    final upgradeBudget = totalRemaining < _crossPluginUpgradeBudget
        ? totalRemaining
        : _crossPluginUpgradeBudget;
    final upgradeDeadline = _clock().add(upgradeBudget);
    Duration remainingUpgradeTime() {
      final rem = upgradeDeadline.difference(_clock());
      return rem.isNegative ? Duration.zero : rem;
    }

    final altPluginRemaining = remainingUpgradeTime();
    if (altPluginRemaining <= Duration.zero) return baseSource;
    List<String> availablePluginIds;
    try {
      availablePluginIds =
          await _getAlternatePluginIds().timeout(altPluginRemaining);
    } catch (_) {
      return baseSource;
    }
    if (!await isStillValid()) return baseSource;

    final pluginSetKey = ([...availablePluginIds]..sort()).join(',');
    if (_wifiUpgradePluginsKey != pluginSetKey) {
      if (_wifiUpgradePluginsKey != null || _wifiUpgradeCache.isNotEmpty) {
        invalidateWifiUpgradeCache();
        epoch = _wifiUpgradeCacheEpoch;
      }
      _wifiUpgradePluginsKey = pluginSetKey;
    }

    final seenPlugins = <String>{};
    final alternatePlugins = <String>[];
    for (final rawId in availablePluginIds) {
      final id = rawId.trim();
      if (id.isEmpty ||
          id == originalPluginId ||
          id == kLocalPluginId ||
          !seenPlugins.add(id)) {
        continue;
      }
      alternatePlugins.add(id);
      if (alternatePlugins.length >= maxCrossPluginAlternates) break;
    }
    if (alternatePlugins.isEmpty) return baseSource;

    final cacheKey =
        '${track.id}|${wifiPreference.label}|${mode.name}|${baseSource.quality?.name ?? ''}|${baseSource.bitrateBps ?? 0}';
    final now = _clock();
    final cached = _wifiUpgradeCache.remove(cacheKey);
    if (cached != null && now.isBefore(cached.expiresAt)) {
      final cachedSource = cached.upgradedSource;
      if (cachedSource == null) {
        _wifiUpgradeCache[cacheKey] = cached;
        return baseSource;
      }
      if (cachedSource.safeToPreload) {
        _wifiUpgradeCache[cacheKey] = cached;
        return shouldUpgradeCrossPluginStream(
          wifiPreference: wifiPreference,
          currentQuality: baseSource.quality,
          currentBitrateBps: baseSource.bitrateBps ?? 0,
          candidateQuality: cachedSource.quality,
          candidateBitrateBps: cachedSource.bitrateBps ?? 0,
          currentBits: baseSource.sourceBits ?? 0,
          currentRate: baseSource.sourceRate ?? 0,
          candidateBits: cachedSource.sourceBits ?? 0,
          candidateRate: cachedSource.sourceRate ?? 0,
        )
            ? cachedSource
            : baseSource;
      }
    }

    final searchRemaining = remainingUpgradeTime();
    if (searchRemaining <= Duration.zero) return baseSource;
    final searchTimeout = searchRemaining < crossPluginSearchTimeout
        ? searchRemaining
        : crossPluginSearchTimeout;

    final searchFn = _crossPluginSearchFn ?? _defaultCrossPluginSearch;
    List<ScoredTrackCandidate> candidates;
    try {
      candidates = await runZoned(
        () => searchFn(source: track, pluginIds: alternatePlugins)
            .timeout(searchTimeout),
        zoneValues: {_crossPluginUpgradeZoneKey: true},
      );
    } catch (e) {
      log('Wi-Fi cross-plugin search skipped for ${track.id}: $e',
          name: 'MediaResolverService');
      return baseSource;
    }
    if (!await isStillValid()) return baseSource;

    final allowedSet = alternatePlugins.toSet();
    final bestByPlugin = <String, ScoredTrackCandidate>{};
    for (final candidate in candidates) {
      final pluginId = candidate.pluginId.trim();
      if (!allowedSet.contains(pluginId)) continue;
      final candidateParts = tryParseMediaId(candidate.track.id);
      if (candidateParts == null ||
          candidateParts.pluginId.trim() != pluginId) {
        continue;
      }
      if (!isCrossPluginQualityMatch(
        source: track,
        candidate: candidate.track,
        confidence: candidate.confidence,
        isStrongMatch: _isStrongMatch(track, candidate.track),
      )) {
        continue;
      }
      final prev = bestByPlugin[pluginId];
      if (prev == null || candidate.confidence > prev.confidence) {
        bestByPlugin[pluginId] = candidate;
      }
    }

    final pluginOrder = {
      for (var i = 0; i < alternatePlugins.length; i++) alternatePlugins[i]: i,
    };
    final matched = bestByPlugin.values.toList(growable: false)
      ..sort((a, b) {
        final byConfidence = b.confidence.compareTo(a.confidence);
        if (byConfidence != 0) return byConfidence;
        return (pluginOrder[a.pluginId.trim()] ?? alternatePlugins.length)
            .compareTo(
                pluginOrder[b.pluginId.trim()] ?? alternatePlugins.length);
      });

    final selectedMatches =
        matched.take(maxCrossPluginAlternates).toList(growable: false);
    final resolveAltFn =
        _resolveAlternateStreamFn ?? _defaultResolveAlternateStream;
    var bestSource = baseSource;
    var hadTransientAltFailure = false;

    if (selectedMatches.isNotEmpty) {
      final altRemaining = remainingUpgradeTime();
      if (altRemaining <= Duration.zero) return baseSource;
      final altTimeout = altRemaining < crossPluginStreamTimeout
          ? altRemaining
          : crossPluginStreamTimeout;

      final altResults = await Future.wait(
        selectedMatches.map(
          (match) async {
            try {
              final altSource = await runZoned(
                () => resolveAltFn(
                  candidate: match.track,
                  preference: wifiPreference,
                ).timeout(altTimeout),
                zoneValues: {_crossPluginUpgradeZoneKey: true},
              );
              if (!await isStillValid()) {
                return (
                  source: null as ResolvedMediaSource?,
                  transientFailure: true,
                  aborted: true,
                );
              }
              if (!altSource.safeToPreload) {
                log(
                  'Wi-Fi alternate stream skipped (expiring/unsafe) for ${match.track.id}',
                  name: 'MediaResolverService',
                );
                return (
                  source: null as ResolvedMediaSource?,
                  transientFailure: true,
                  aborted: false,
                );
              }
              return (
                source: altSource as ResolvedMediaSource?,
                transientFailure: false,
                aborted: false,
              );
            } catch (e) {
              log('Wi-Fi alternate stream skipped for ${match.track.id}: $e',
                  name: 'MediaResolverService');
              return (
                source: null as ResolvedMediaSource?,
                transientFailure: true,
                aborted: false,
              );
            }
          },
        ),
      );

      if (altResults.any((r) => r.aborted) || !await isStillValid()) {
        return baseSource;
      }

      for (final result in altResults) {
        if (result.transientFailure) {
          hadTransientAltFailure = true;
        }
        final altSource = result.source;
        if (altSource == null) continue;
        if (shouldUpgradeCrossPluginStream(
          wifiPreference: wifiPreference,
          currentQuality: bestSource.quality,
          currentBitrateBps: bestSource.bitrateBps ?? 0,
          candidateQuality: altSource.quality,
          candidateBitrateBps: altSource.bitrateBps ?? 0,
          currentBits: bestSource.sourceBits ?? 0,
          currentRate: bestSource.sourceRate ?? 0,
          candidateBits: altSource.sourceBits ?? 0,
          candidateRate: altSource.sourceRate ?? 0,
        )) {
          bestSource = altSource;
        }
      }
    }

    final upgraded = !identical(bestSource, baseSource);
    if (upgraded || !hadTransientAltFailure) {
      _putWifiUpgradeCache(
        cacheKey,
        _WifiUpgradeCacheEntry(
          upgradedSource: upgraded ? bestSource : null,
          expiresAt: _clock().add(crossPluginCacheTtl),
        ),
      );
    }

    return bestSource;
  }

  void _putWifiUpgradeCache(String key, _WifiUpgradeCacheEntry entry) {
    _wifiUpgradeCache.remove(key);
    _wifiUpgradeCache[key] = entry;
    while (_wifiUpgradeCache.length > crossPluginCacheCapacity) {
      _wifiUpgradeCache.remove(_wifiUpgradeCache.keys.first);
    }
  }
}
