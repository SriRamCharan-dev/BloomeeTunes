import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/backup/backup_settings_policy.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/repository/backup/backup_repository.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/meta_resolver/cross_plugin_resolver.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

Track _track({
  required String id,
  String title = 'Midnight City',
  List<String> artists = const ['M83'],
  int? durationMs = 243000,
}) =>
    Track(
      id: id,
      title: title,
      artists: [
        for (var i = 0; i < artists.length; i++)
          ArtistSummary(id: 'artist_$i', name: artists[i]),
      ],
      durationMs: durationMs == null ? null : BigInt.from(durationMs),
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

class _SafeFakeDownloadDAO implements DownloadDAO {
  final Map<String, DownloadDB> records;

  _SafeFakeDownloadDAO({Map<String, DownloadDB>? records})
      : records = Map<String, DownloadDB>.from(records ?? const {});

  @override
  Future<DownloadDB?> getDownloadRecord(String mediaId) async =>
      records[mediaId];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSettingsDAO implements SettingsDAO {
  final Map<String, String> strings;
  final Map<String, bool> bools;
  final List<(String key, String value)> putStrCalls = [];
  final List<(String key, bool value)> putBoolCalls = [];

  _FakeSettingsDAO({
    Map<String, String>? strings,
    Map<String, bool>? bools,
  })  : strings = Map<String, String>.from(strings ?? const {}),
        bools = Map<String, bool>.from(bools ?? const {});

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async =>
      strings[key] ?? defaultValue;

  @override
  Future<bool?> getSettingBool(String key, {bool? defaultValue}) async =>
      bools[key] ?? defaultValue;

  @override
  Future<void> putSettingStr(String key, String value) async {
    putStrCalls.add((key, value));
    strings[key] = value;
  }

  @override
  Future<void> putSettingBool(String key, bool value) async {
    putBoolCalls.add((key, value));
    bools[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginService implements PluginService {
  final Map<String, Future<PluginResponse> Function(PluginRequest request)>
      handlers;
  final List<String> executedPlugins = [];
  final List<String> loadedPlugins;

  _FakePluginService({
    Map<String, Future<PluginResponse> Function(PluginRequest request)>?
        handlers,
    List<String>? loadedPlugins,
  })  : handlers = handlers ?? {},
        loadedPlugins = loadedPlugins ?? const [];

  @override
  List<String> getLoadedPlugins() => loadedPlugins;

  @override
  Future<PluginResponse> execute({
    required String pluginId,
    required PluginRequest request,
  }) async {
    executedPlugins.add(pluginId);
    final handler = handlers[pluginId];
    if (handler == null) {
      throw StateError('No handler for plugin $pluginId');
    }
    return handler(request);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSettingsRepository implements SettingsRepository {
  final Map<String, String> strings;
  final Map<String, bool> bools;
  final List<(String key, bool value)> putBoolCalls = [];
  Future<void> Function(String key, bool value)? onPutSettingBool;

  _FakeSettingsRepository({
    Map<String, String>? strings,
    Map<String, bool>? bools,
  })  : strings = Map<String, String>.from(strings ?? const {}),
        bools = Map<String, bool>.from(bools ?? const {});

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async =>
      strings[key] ?? defaultValue;

  @override
  Future<bool?> getSettingBool(String key, {bool? defaultValue}) async =>
      bools[key] ?? defaultValue;

  @override
  Future<void> putSettingStr(String key, String value) async {
    strings[key] = value;
  }

  @override
  Future<void> putSettingBool(String key, bool value) async {
    putBoolCalls.add((key, value));
    if (onPutSettingBool != null) {
      await onPutSettingBool!(key, value);
    }
    bools[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBackupRepository implements BackupRepository {
  @override
  Future<void> automaticIfDue() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Phase5FakeEngine extends TestPlayerEngine {
  SpatialMode _spatialMode = SpatialMode.off;
  int _headRadius = 88;

  @override
  SpatialMode get spatialMode => _spatialMode;

  @override
  set spatialMode(SpatialMode value) => _spatialMode = value;

  @override
  int get headRadius => _headRadius;

  @override
  set headRadius(int value) => _headRadius = value;
}

class _RecordingPhase5Player extends TestMusicPlayer {
  final List<(bool enabled, bool persist)> preferWifiCalls = [];

  _RecordingPhase5Player() {
    engine = _Phase5FakeEngine();
  }

  @override
  Future<void> configurePreferHighestBitrateWifi(
    bool enabled, {
    bool persist = false,
  }) async {
    preferWifiCalls.add((enabled, persist));
  }
}

class _FakePlayerCubit extends Cubit<BloomeePlayerState>
    implements BloomeePlayerCubit {
  @override
  final _RecordingPhase5Player bloomeePlayer;

  _FakePlayerCubit(this.bloomeePlayer) : super(BloomeePlayerInitial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MediaResolverService _makeResolver({
  required _FakePluginService pluginService,
  _FakeSettingsDAO? settingsDao,
  _SafeFakeDownloadDAO? downloadDao,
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
  bool Function({required Track source, required Track candidate})?
      isStrongMatchFn,
  DateTime Function()? clock,
  Duration? crossPluginUpgradeBudget,
  Duration? totalResolutionBudget,
}) =>
    MediaResolverService(
      downloadDao: downloadDao ?? _SafeFakeDownloadDAO(),
      settingsDao: settingsDao ??
          _FakeSettingsDAO(strings: {
            SettingKeys.strmQuality: 'High',
            SettingKeys.strmQualityWifi: 'High',
            SettingKeys.strmQualityMobile: 'High',
          }),
      pluginService: pluginService,
      networkRouteProvider: networkRouteProvider,
      adaptiveQualityController: adaptiveQualityController,
      preferHighestBitrateWifiProvider: preferHighestBitrateWifiProvider,
      alternatePluginsProvider: alternatePluginsProvider,
      crossPluginSearchFn: crossPluginSearchFn,
      resolveAlternateStreamFn: resolveAlternateStreamFn,
      isStrongMatchFn: isStrongMatchFn,
      clock: clock,
      crossPluginUpgradeBudget: crossPluginUpgradeBudget,
      totalResolutionBudget: totalResolutionBudget,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 5 — Gap 5a: CellularPreloadPolicy', () {
    test('allows eager preload on Wi-Fi/ethernet and for local/offline next tracks',
        () {
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: false,
          isNextOfflineOrLocal: false,
          position: Duration.zero,
          duration: const Duration(minutes: 4),
          crossfadeDuration: const Duration(seconds: 2),
        ),
        isFalse,
      );
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: true,
          position: Duration.zero,
          duration: const Duration(minutes: 4),
          crossfadeDuration: const Duration(seconds: 2),
        ),
        isFalse,
      );
    });

    test('defers when duration is null or zero on cellular', () {
      for (final dur in [null, Duration.zero, const Duration(seconds: -1)]) {
        expect(
          CellularPreloadPolicy.shouldDeferPreload(
            isMobileData: true,
            isNextOfflineOrLocal: false,
            position: const Duration(seconds: 30),
            duration: dur,
            crossfadeDuration: const Duration(seconds: 3),
          ),
          isTrue,
        );
      }
    });

    test('uses crossfade + 25s lead boundary on normal tracks and enforces 25s floor',
        () {
      const dur = Duration(seconds: 180);
      // crossfade 5s -> threshold 30s -> preload starts at 150s.
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(milliseconds: 149999),
          duration: dur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isTrue,
      );
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(seconds: 150),
          duration: dur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isFalse,
      );

      // Negative crossfade clamps to 0s -> floor remains 25s.
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(milliseconds: 154999),
          duration: dur,
          crossfadeDuration: const Duration(seconds: -10),
        ),
        isTrue,
      );
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(seconds: 155),
          duration: dur,
          crossfadeDuration: const Duration(seconds: -10),
        ),
        isFalse,
      );
    });

    test('uses 50% progress rule for short tracks (duration <= threshold * 2)',
        () {
      // crossfade 5s -> threshold 30s -> 2*threshold = 60s.
      const shortDur = Duration(seconds: 40);
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(milliseconds: 19999),
          duration: shortDur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isTrue,
      );
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(seconds: 20),
          duration: shortDur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isFalse,
      );

      // Exact boundary: duration == threshold * 2 (60s).
      const exactBoundaryDur = Duration(seconds: 60);
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(milliseconds: 29999),
          duration: exactBoundaryDur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isTrue,
      );
      expect(
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: const Duration(seconds: 30),
          duration: exactBoundaryDur,
          crossfadeDuration: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });
  });

  group('Phase 5 — Gap 5b: PlayerErrorHandler 401 fix', () {
    test('classifies word-bounded 401 and unauthorized as sourceExpired without matching 1401',
        () {
      final handler = PlayerErrorHandler();
      addTearDown(handler.dispose);

      expect(handler.categorizeError('HTTP 401'), PlayerErrorType.sourceExpired);
      expect(
        handler.categorizeError('401 Unauthorized'),
        PlayerErrorType.sourceExpired,
      );
      expect(
        handler.categorizeError('Unauthorized'),
        PlayerErrorType.sourceExpired,
      );
      expect(
        handler.categorizeError('status=401 from cdn'),
        PlayerErrorType.sourceExpired,
      );
      expect(
        handler.categorizeError('Error code 1401'),
        isNot(PlayerErrorType.sourceExpired),
      );
      expect(
        handler.categorizeError('track_401_remix failed'),
        isNot(PlayerErrorType.sourceExpired),
      );
    });
  });

  group('Phase 5 — Gap 5b: AdaptiveMobileQualityController', () {
    test('steps down after 2 consecutive mobile online network/buffering errors down to Low floor',
        () {
      final ctrl = AdaptiveMobileQualityController();

      // 1 transient error does not step down.
      expect(
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
          configuredPreference: 'Hi-Res',
        ),
        isFalse,
      );
      expect(ctrl.effectivePreference('Hi-Res', route: NetworkRouteType.mobile),
          'Hi-Res');

      // 2nd consecutive error steps down 1 tier.
      expect(
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.bufferingError,
          configuredPreference: 'Hi-Res',
        ),
        isTrue,
      );
      expect(ctrl.effectivePreference('Hi-Res', route: NetworkRouteType.mobile),
          'Lossless');

      // Walk down the full ladder: Lossless -> High -> Medium -> Low.
      for (final expected in ['High', 'Medium', 'Low']) {
        expect(
          ctrl.recordRecovery(
            route: NetworkRouteType.mobile,
            online: true,
            errorType: PlayerErrorType.networkDropped,
            configuredPreference: 'Hi-Res',
          ),
          isFalse,
        );
        expect(
          ctrl.recordRecovery(
            route: NetworkRouteType.mobile,
            online: true,
            errorType: PlayerErrorType.networkDropped,
            configuredPreference: 'Hi-Res',
          ),
          isTrue,
        );
        expect(
          ctrl.effectivePreference('Hi-Res', route: NetworkRouteType.mobile),
          expected,
        );
      }

      // Already at floor Low -> never steps further or inflates stepDownSteps.
      final stepsAtFloor = ctrl.stepDownSteps;
      expect(
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
          configuredPreference: 'Hi-Res',
        ),
        isFalse,
      );
      expect(
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
          configuredPreference: 'Hi-Res',
        ),
        isFalse,
      );
      expect(ctrl.stepDownSteps, stepsAtFloor);
      expect(ctrl.effectivePreference('Hi-Res', route: NetworkRouteType.mobile),
          'Low');
    });

    test('never exceeds user ceiling and ignores non-network, offline, and Wi-Fi errors',
        () {
      final ctrl = AdaptiveMobileQualityController();

      for (final ignoredType in [
        PlayerErrorType.sourceExpired,
        PlayerErrorType.sourceError,
        PlayerErrorType.playbackError,
        PlayerErrorType.permissionError,
        PlayerErrorType.unknownError,
      ]) {
        expect(
          ctrl.recordRecovery(
            route: NetworkRouteType.mobile,
            online: true,
            errorType: ignoredType,
            configuredPreference: 'High',
          ),
          isFalse,
        );
      }

      // Offline & Wi-Fi ignored.
      for (var i = 0; i < 4; i++) {
        expect(
          ctrl.recordRecovery(
            route: NetworkRouteType.mobile,
            online: false,
            errorType: PlayerErrorType.networkDropped,
            configuredPreference: 'High',
          ),
          isFalse,
        );
        expect(
          ctrl.recordRecovery(
            route: NetworkRouteType.wifi,
            online: true,
            errorType: PlayerErrorType.networkDropped,
            configuredPreference: 'High',
          ),
          isFalse,
        );
      }
      expect(ctrl.isSteppedDown, isFalse);

      // Floor clamping relative to configured 'High' (max 2 steps: High -> Medium -> Low).
      for (var i = 0; i < 4; i++) {
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
          configuredPreference: 'High',
        );
      }
      expect(ctrl.stepDownSteps, 2);
      expect(ctrl.effectivePreference('High', route: NetworkRouteType.mobile),
          'Low');
      expect(ctrl.effectivePreference('Medium', route: NetworkRouteType.mobile),
          'Low');
    });

    test('steps up 1 tier after 3 healthy plays and resets immediately on Wi-Fi or reset()',
        () {
      final ctrl = AdaptiveMobileQualityController();
      // Step down twice from High -> Low.
      for (var i = 0; i < 4; i++) {
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
          configuredPreference: 'High',
        );
      }
      expect(ctrl.effectivePreference('High', route: NetworkRouteType.mobile),
          'Low');

      // 2 healthy plays do not yet step up; 3rd steps up to Medium.
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isFalse);
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isFalse);
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isTrue);
      expect(ctrl.effectivePreference('High', route: NetworkRouteType.mobile),
          'Medium');

      // Error resets healthy-play streak.
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isFalse);
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isFalse);
      expect(
        ctrl.recordRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.bufferingError,
          configuredPreference: 'High',
        ),
        isFalse,
      );
      expect(ctrl.consecutiveHealthyPlays, 0);

      // Healthy play breaks the 1-error streak.
      expect(ctrl.recordHealthyPlay(route: NetworkRouteType.mobile), isFalse);
      expect(ctrl.consecutiveRecoveries, 0);

      // Wi-Fi immediately resets.
      ctrl.onNetworkRoute(NetworkRouteType.wifi);
      expect(ctrl.isSteppedDown, isFalse);
      expect(ctrl.stepDownSteps, 0);
      expect(ctrl.effectivePreference('High', route: NetworkRouteType.mobile),
          'High');

      // Also reset via effectivePreference(..., route: wifi).
      ctrl.recordRecovery(
        route: NetworkRouteType.mobile,
        online: true,
        errorType: PlayerErrorType.networkDropped,
        configuredPreference: 'High',
      );
      ctrl.recordRecovery(
        route: NetworkRouteType.mobile,
        online: true,
        errorType: PlayerErrorType.networkDropped,
        configuredPreference: 'High',
      );
      expect(ctrl.isSteppedDown, isTrue);
      expect(ctrl.effectivePreference('High', route: NetworkRouteType.wifi),
          'High');
      expect(ctrl.isSteppedDown, isFalse);
    });
  });

  group('Phase 5 — MediaResolverService adaptive & metadata integration', () {
    test('applies lowered tier ephemerally on mobile without mutating SettingsDAO and resets on Wi-Fi',
        () async {
      var route = NetworkRouteType.mobile;
      final settings = _FakeSettingsDAO(strings: {
        SettingKeys.strmQuality: 'High',
        SettingKeys.strmQualityWifi: 'High',
        SettingKeys.strmQualityMobile: 'High',
      });
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://cdn.example/high.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000;rate=48000',
                ),
                StreamSource(
                  url: 'https://cdn.example/medium.opus',
                  quality: Quality.medium,
                  format: 'opus;bitrate=96000;rate=48000',
                ),
              ]),
        },
      );

      final resolver = _makeResolver(
        pluginService: plugin,
        settingsDao: settings,
        networkRouteProvider: () async => route,
      );
      final song = _track(id: 'ytmusic::abc');

      final first = await resolver.resolve(song);
      expect(first.uri.toString(), 'https://cdn.example/high.opus');
      expect(first.quality, Quality.high);
      expect(first.format, 'opus;bitrate=140000;rate=48000');
      expect(first.bitrateBps, 140000);
      expect(first.sourcePluginId, 'ytmusic');
      expect(first.adaptiveStepDownActive, isFalse);

      // Two consecutive mobile network errors step down High -> Medium.
      expect(
        resolver.recordNetworkRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.networkDropped,
        ),
        isFalse,
      );
      expect(
        resolver.recordNetworkRecovery(
          route: NetworkRouteType.mobile,
          online: true,
          errorType: PlayerErrorType.bufferingError,
        ),
        isTrue,
      );

      final stepped = await resolver.resolve(song);
      expect(stepped.uri.toString(), 'https://cdn.example/medium.opus');
      expect(stepped.quality, Quality.medium);
      expect(stepped.bitrateBps, 96000);
      expect(stepped.adaptiveStepDownActive, isTrue);

      // SettingsDAO must NEVER be mutated with the stepped-down tier.
      expect(settings.strings[SettingKeys.strmQualityMobile], 'High');
      expect(settings.putStrCalls, isEmpty);

      // Switching to Wi-Fi resets adaptive step-down immediately.
      route = NetworkRouteType.wifi;
      final onWifi = await resolver.resolve(song);
      expect(onWifi.uri.toString(), 'https://cdn.example/high.opus');
      expect(onWifi.adaptiveStepDownActive, isFalse);
      expect(resolver.adaptiveQuality.isSteppedDown, isFalse);
    });

    test('classifyConnectivity prioritizes wifi/ethernet over mobile', () {
      expect(
        MediaResolverService.classifyConnectivity([
          ConnectivityResult.mobile,
          ConnectivityResult.wifi,
        ]),
        NetworkRouteType.wifi,
      );
      expect(
        MediaResolverService.classifyConnectivity([
          ConnectivityResult.mobile,
          ConnectivityResult.ethernet,
        ]),
        NetworkRouteType.wifi,
      );
      expect(
        MediaResolverService.classifyConnectivity([ConnectivityResult.mobile]),
        NetworkRouteType.mobile,
      );
      expect(
        MediaResolverService.classifyConnectivity([ConnectivityResult.none]),
        NetworkRouteType.other,
      );
    });

    test('isTrackOfflineOrLocal checks local prefix and download DAO safely',
        () async {
      final downloadDao = _SafeFakeDownloadDAO(
        records: {
          'ytmusic::dl1': DownloadDB(
            fileName: 'song.m4a',
            filePath: '/music',
            lastDownloaded: DateTime(2027),
            mediaId: 'ytmusic::dl1',
          ),
        },
      );
      final resolver = _makeResolver(
        pluginService: _FakePluginService(),
        downloadDao: downloadDao,
      );
      expect(await resolver.isTrackOfflineOrLocal('local::123'), isTrue);
      expect(await resolver.isTrackOfflineOrLocal('ytmusic::dl1'), isTrue);
      expect(await resolver.isTrackOfflineOrLocal('ytmusic::online'), isFalse);
    });
  });

  group('Phase 5 — Gap 6: shouldUpgradeCrossPluginStream', () {
    test('320 kbps AAC beats 140 kbps Opus (no codec-over-bitrate inversion)', () {
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 140000,
          candidateQuality: Quality.high,
          candidateBitrateBps: 320000,
        ),
        isTrue,
      );
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 320000,
          candidateQuality: Quality.high,
          candidateBitrateBps: 140000,
        ),
        isFalse,
      );
    });

    test('rejects gains below 64 kbps margin and respects Wi-Fi ceilings', () {
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 128000,
          candidateQuality: Quality.high,
          candidateBitrateBps: 144000,
        ),
        isFalse,
      );
      // High ceiling rejects Lossless upgrade.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 140000,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 1411000,
        ),
        isFalse,
      );
      // Lossless ceiling accepts FLAC over 320 kbps AAC.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.lossless,
          currentQuality: Quality.high,
          currentBitrateBps: 320000,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 0,
        ),
        isTrue,
      );
      // Low and Medium disable upgrades completely.
      for (final pref in [
        AudioStreamQualityPreference.low,
        AudioStreamQualityPreference.medium,
      ]) {
        expect(
          shouldUpgradeCrossPluginStream(
            wifiPreference: pref,
            currentQuality: Quality.high,
            currentBitrateBps: 128000,
            candidateQuality: Quality.lossless,
            candidateBitrateBps: 1411000,
          ),
          isFalse,
        );
      }
    });

    test('handles Hi-Res lossless, lossless bitrate gains, and untagged streams conservatively',
        () {
      // Hi-Res accepts 24/96 over 16/44.1.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.hiRes,
          currentQuality: Quality.lossless,
          currentBitrateBps: 0,
          currentBits: 16,
          currentRate: 44100,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 0,
          candidateBits: 24,
          candidateRate: 96000,
        ),
        isTrue,
      );
      // Both lossless with >= 64 kbps gain.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.lossless,
          currentQuality: Quality.lossless,
          currentBitrateBps: 900000,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 1000000,
        ),
        isTrue,
      );
      // Untagged original accepts >= 256 kbps or strictly higher allowed tier.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 0,
          candidateQuality: Quality.high,
          candidateBitrateBps: 256000,
        ),
        isTrue,
      );
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.medium,
          currentBitrateBps: 0,
          candidateQuality: Quality.high,
          candidateBitrateBps: 192000,
        ),
        isTrue,
      );
      // Untagged original rejects same-tier < 256 kbps candidate.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 0,
          candidateQuality: Quality.high,
          candidateBitrateBps: 192000,
        ),
        isFalse,
      );
      // Untagged candidate keeps original when same tier or when original is tagged.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.high,
          currentBitrateBps: 0,
          candidateQuality: Quality.high,
          candidateBitrateBps: 0,
        ),
        isFalse,
      );
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.high,
          currentQuality: Quality.medium,
          currentBitrateBps: 128000,
          candidateQuality: Quality.high,
          candidateBitrateBps: 0,
        ),
        isFalse,
      );
    });
  });

  group('Phase 5 — Gap 6: isCrossPluginQualityMatch', () {
    test('enforces plugin separation, confidence >= 0.90, isStrongMatch, non-empty artists, and 3s duration',
        () {
      final src = _track(id: 'ytmusic::1', artists: ['M83'], durationMs: 240000);
      final valid =
          _track(id: 'jisaavn::2', artists: ['M83'], durationMs: 243000);

      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: valid,
          confidence: 0.90,
          isStrongMatch: true,
        ),
        isTrue,
      );
      // Same track ID or same plugin rejected.
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: src,
          confidence: 1.0,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: _track(id: 'ytmusic::2'),
          confidence: 1.0,
          isStrongMatch: true,
        ),
        isFalse,
      );
      // Empty / blank artists rejected on either side.
      expect(
        isCrossPluginQualityMatch(
          source: _track(id: 'ytmusic::1', artists: ['   ']),
          candidate: valid,
          confidence: 0.98,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: _track(id: 'jisaavn::2', artists: const []),
          confidence: 0.98,
          isStrongMatch: true,
        ),
        isFalse,
      );
      // Duration delta > 3000 ms rejected.
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate:
              _track(id: 'jisaavn::2', artists: ['M83'], durationMs: 243001),
          confidence: 0.99,
          isStrongMatch: true,
        ),
        isFalse,
      );
      // Confidence < 0.90 or isStrongMatch == false rejected.
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: valid,
          confidence: 0.89,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: src,
          candidate: valid,
          confidence: 0.99,
          isStrongMatch: false,
        ),
        isFalse,
      );
    });
  });

  group('Phase 5 — Gap 6: Cross-plugin Wi-Fi routing end-to-end', () {
    test('upgrades transparently on Wi-Fi, caps alternates at 2 excluding origin, and never mutates Track',
        () async {
      List<String>? queriedPlugins;
      var searchCalls = 0;
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000;rate=48000',
                ),
              ]),
        },
      );
      final resolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async =>
            ['ytmusic', 'jisaavn', 'tidal', 'qobuz'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          searchCalls++;
          queriedPlugins = List<String>.from(pluginIds);
          return [
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::m1', durationMs: 243500),
              pluginId: 'jisaavn',
              confidence: 0.95,
            ),
            ScoredTrackCandidate(
              track: _track(id: 'tidal::m2', durationMs: 243000),
              pluginId: 'tidal',
              confidence: 0.96,
            ),
            // Should be ignored because qobuz exceeded the 2-alternate cap.
            ScoredTrackCandidate(
              track: _track(id: 'qobuz::m3', durationMs: 243000),
              pluginId: 'qobuz',
              confidence: 0.99,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          if (candidate.id.startsWith('jisaavn::')) {
            return ResolvedMediaSource(
              uri: Uri.parse('https://saavn.example/320.m4a'),
              isOffline: false,
              isWifi: true,
              quality: Quality.high,
              format: 'aac;bitrate=320000',
              bitrateBps: 320000,
              sourcePluginId: 'jisaavn',
            );
          }
          // High Wi-Fi preference must reject this lossless stream from tidal.
          return ResolvedMediaSource(
            uri: Uri.parse('https://tidal.example/flac'),
            isOffline: false,
            isLosslessOrHiRes: true,
            isWifi: true,
            quality: Quality.lossless,
            format: 'flac;bits=16;rate=44100',
            bitrateBps: 900000,
            sourcePluginId: 'tidal',
          );
        },
      );

      final track = _track(id: 'ytmusic::orig');
      final resolved = await resolver.resolve(track);

      expect(track.id, 'ytmusic::orig');
      expect(queriedPlugins, ['jisaavn', 'tidal']);
      expect(resolved.uri.toString(), 'https://saavn.example/320.m4a');
      expect(resolved.sourcePluginId, 'jisaavn');
      expect(resolved.bitrateBps, 320000);
      expect(searchCalls, 1);

      // Cached hit avoids re-searching.
      final cached = await resolver.resolve(track);
      expect(cached.uri.toString(), 'https://saavn.example/320.m4a');
      expect(searchCalls, 1);

      // Toggling off clears upgrade cache and skips alternate plugins.
      resolver.setPreferHighestBitrateWifi(false);
      final reverted = await resolver.resolve(track);
      expect(reverted.uri.toString(), 'https://yt.example/140.opus');
      expect(reverted.sourcePluginId, 'ytmusic');
      expect(searchCalls, 1);
    });

    test('skips upgrade on mobile, disabled, local, offline, and Low/Medium Wi-Fi ceiling',
        () async {
      var route = NetworkRouteType.mobile;
      var enabled = true;
      var searchCalls = 0;
      final settings = _FakeSettingsDAO(strings: {
        SettingKeys.strmQuality: 'High',
        SettingKeys.strmQualityWifi: 'High',
        SettingKeys.strmQualityMobile: 'High',
      });
      final downloadDao = _SafeFakeDownloadDAO(
        records: {
          'ytmusic::offline': DownloadDB(
            fileName: 'offline.opus',
            filePath: '/downloads',
            lastDownloaded: DateTime(2027),
            mediaId: 'ytmusic::offline',
          ),
        },
      );
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000',
                ),
              ]),
        },
      );
      final resolver = _makeResolver(
        pluginService: plugin,
        settingsDao: settings,
        downloadDao: downloadDao,
        networkRouteProvider: () async => route,
        preferHighestBitrateWifiProvider: () => enabled,
        alternatePluginsProvider: () async => ['jisaavn'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          searchCalls++;
          return const [];
        },
      );

      final track = _track(id: 'ytmusic::t1');
      // Mobile data skips upgrade.
      await resolver.resolve(track);
      // Offline track on Wi-Fi skips upgrade.
      route = NetworkRouteType.wifi;
      final offlineRes = await resolver.resolve(_track(id: 'ytmusic::offline'));
      expect(offlineRes.isOffline, isTrue);
      // Disabled skips upgrade.
      enabled = false;
      await resolver.resolve(track);
      // Medium ceiling on Wi-Fi skips upgrade.
      enabled = true;
      settings.strings[SettingKeys.strmQualityWifi] = 'Medium';
      await resolver.resolve(track);
      expect(searchCalls, 0);
    });

    test('invalidates cache on plugin-set change, manual invalidation, TTL expiry, and falls back on error without recursion',
        () async {
      var now = DateTime(2027, 1, 2, 12);
      var plugins = ['jisaavn'];
      var searchCalls = 0;
      var shouldThrow = false;
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000',
                ),
              ]),
        },
      );

      late MediaResolverService resolver;
      resolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => plugins,
        clock: () => now,
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          searchCalls++;
          if (shouldThrow) throw TimeoutException('search timed out');
          return [
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::m1'),
              pluginId: 'jisaavn',
              confidence: 0.95,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          if (searchCalls == 1) {
            // Re-entrant call back into resolver.resolve(source) must NOT deadlock or recurse.
            final inner = await resolver.resolve(_track(id: 'ytmusic::t1'));
            expect(inner.uri.toString(), 'https://yt.example/140.opus');
          }
          return ResolvedMediaSource(
            uri: Uri.parse('https://saavn.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: 'jisaavn',
          );
        },
      );

      final track = _track(id: 'ytmusic::t1');
      final first = await resolver.resolve(track);
      expect(first.uri.toString(), 'https://saavn.example/320.m4a');
      expect(searchCalls, 1);

      // Plugin set change invalidates cache.
      plugins = ['jisaavn', 'tidal'];
      await resolver.resolve(track);
      expect(searchCalls, 2);

      // Manual invalidation clears cache.
      resolver.invalidateWifiUpgradeCache();
      await resolver.resolve(track);
      expect(searchCalls, 3);

      // TTL expiry (30 min) triggers fresh query.
      now = now.add(const Duration(minutes: 31));
      shouldThrow = true;
      final fallback = await resolver.resolve(track);
      expect(fallback.uri.toString(), 'https://yt.example/140.opus');
      expect(searchCalls, 4);

      // Transient error was NOT cached as a 30m negative hit.
      shouldThrow = false;
      final recovered = await resolver.resolve(track);
      expect(recovered.uri.toString(), 'https://saavn.example/320.m4a');
      expect(searchCalls, 5);
    });

    test('evicts oldest entry past 64-entry LRU cache and falls back cleanly on alternate stream failure',
        () async {
      final searches = <String>[];
      var altShouldThrow = false;
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000',
                ),
              ]),
        },
      );
      final resolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          searches.add(source.id);
          return [
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::${source.id.split('::').last}'),
              pluginId: 'jisaavn',
              confidence: 0.95,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          if (altShouldThrow) {
            throw TimeoutException('getStreams timed out');
          }
          return ResolvedMediaSource(
            uri: Uri.parse('https://saavn.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: 'jisaavn',
          );
        },
      );

      // Fill cache to capacity (64).
      for (var i = 0; i < MediaResolverService.crossPluginCacheCapacity; i++) {
        await resolver.resolve(_track(id: 'ytmusic::lru_$i'));
      }
      expect(searches.length, 64);

      // Touch lru_0 so it moves to MRU; lru_1 becomes LRU.
      await resolver.resolve(_track(id: 'ytmusic::lru_0'));
      expect(searches.length, 64);

      // Adding lru_64 evicts lru_1 (not lru_0).
      await resolver.resolve(_track(id: 'ytmusic::lru_64'));
      expect(searches.length, 65);

      await resolver.resolve(_track(id: 'ytmusic::lru_0'));
      expect(searches.length, 65);

      await resolver.resolve(_track(id: 'ytmusic::lru_1'));
      expect(searches.length, 66);

      // Alternate stream failure falls back silently without throwing or caching failure.
      altShouldThrow = true;
      final fallback = await resolver.resolve(_track(id: 'ytmusic::alt_fail'));
      expect(fallback.uri.toString(), 'https://yt.example/140.opus');
      expect(searches.last, 'ytmusic::alt_fail');

      altShouldThrow = false;
      final retried = await resolver.resolve(_track(id: 'ytmusic::alt_fail'));
      expect(retried.uri.toString(), 'https://saavn.example/320.m4a');
      expect(searches.length, 68);
    });
  });

  group('Phase 5 — BackupSettingsPolicy & SettingsCubit [37]', () {
    test('supports preferHighestBitrateWifi as boolean-only backup setting and keeps ReplayGain off default',
        () {
      expect(
        BackupSettingsPolicy.booleanKeys
            .contains(SettingKeys.preferHighestBitrateWifi),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.supports(SettingKeys.preferHighestBitrateWifi),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.valid(SettingKeys.preferHighestBitrateWifi, true),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.valid(SettingKeys.preferHighestBitrateWifi, 'yes'),
        isFalse,
      );
      expect(SettingsInitial().preferHighestBitrateWifi, isFalse);
      expect(SettingsInitial().replayGainFallback, ReplayGainFallbackValues.off);
    });

    test('SettingsCubit loads [37], serializes writes, and survives close() mid-write',
        () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
        bools: {SettingKeys.preferHighestBitrateWifi: true},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      await cubit.stream.firstWhere((s) => s.settingsReady);
      expect(cubit.state.preferHighestBitrateWifi, isTrue);
      expect(cubit.state.replayGainFallback, ReplayGainFallbackValues.off);

      final gate = Completer<void>();
      final entered = Completer<void>();
      repo.onPutSettingBool = (key, value) async {
        if (key == SettingKeys.preferHighestBitrateWifi && value == false) {
          entered.complete();
          await gate.future;
        }
      };
      final first = cubit.setPreferHighestBitrateWifi(false);
      await entered.future;
      final second = cubit.setPreferHighestBitrateWifi(true);
      gate.complete();
      await Future.wait([first, second]);
      expect(cubit.state.preferHighestBitrateWifi, isTrue);
      expect(repo.bools[SettingKeys.preferHighestBitrateWifi], isTrue);

      final closeGate = Completer<void>();
      repo.onPutSettingBool = (key, value) async {
        if (key == SettingKeys.preferHighestBitrateWifi) {
          await closeGate.future;
        }
      };
      final pending = cubit.setPreferHighestBitrateWifi(false);
      await Future<void>.delayed(Duration.zero);
      await cubit.close();
      closeGate.complete();
      await expectLater(pending, completes);
    });
  });

  group('Phase 5 — PlayerSettings widget tests (320×700 & 390×844, textScaler 1.6)', () {
    for (final size in [const Size(320, 700), const Size(390, 844)]) {
      testWidgets(
        'renders Wi-Fi highest-bitrate plugin toggle cleanly at ${size.width.toInt()}x${size.height.toInt()} textScaler=1.6',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final repo = _FakeSettingsRepository(
            strings: {SettingKeys.downPathSetting: '/tmp/dl'},
          );
          final settingsCubit = SettingsCubit(
            repo,
            backupRepository: _FakeBackupRepository(),
          );
          addTearDown(settingsCubit.close);
          await settingsCubit.stream.firstWhere((s) => s.settingsReady);

          final player = _RecordingPhase5Player();
          addTearDown(player.closeStreams);
          final playerCubit = _FakePlayerCubit(player);

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.6),
              ),
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<SettingsCubit>.value(value: settingsCubit),
                  BlocProvider<BloomeePlayerCubit>.value(value: playerCubit),
                ],
                child: MaterialApp(
                  theme: AppTheme().defaultThemeData,
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: const PlayerSettings(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          const label = 'Prefer highest-bitrate plugin on Wi-Fi';
          await tester.scrollUntilVisible(find.text(label), 200);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text(label), findsOneWidget);
          expect(
            find.textContaining('Does not modify your queue or playlists'),
            findsOneWidget,
          );

          final tile = find.ancestor(
            of: find.text(label),
            matching: find.byType(SettingToggleTile),
          );
          final toggle = find.descendant(
            of: tile,
            matching: find.byType(BloomeeSwitch),
          );
          await tester.ensureVisible(toggle);
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();

          expect(settingsCubit.state.preferHighestBitrateWifi, isTrue);
          expect(player.preferWifiCalls, [(true, false)]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Phase 5 — Review regressions (B1–B4, N1–N5, N7a)', () {
    test('B1: PlayerErrorHandler.handleError suppresses duplicate bursts per attempt sequence',
        () {
      final handler = PlayerErrorHandler();
      addTearDown(handler.dispose);
      final adaptive = AdaptiveMobileQualityController();
      final track = _track(id: 'ytmusic::burst');

      expect(
        handler.handleError(PlayerErrorType.networkDropped, 'null track', null),
        isFalse,
      );

      handler.registerAttempt(track.id);
      final firstSeq = handler.currentAttemptSequence;
      expect(firstSeq, greaterThan(0));

      var steppedDown = false;
      void handleAdaptiveError(PlayerErrorType type, String message) {
        if (handler.handleError(type, message, track)) {
          steppedDown = adaptive.recordRecovery(
            route: NetworkRouteType.mobile,
            online: true,
            errorType: type,
            configuredPreference: 'High',
          );
        }
      }

      // First error for attempt #1 counts once (1/2 recoveries).
      handleAdaptiveError(PlayerErrorType.networkDropped, 'EOF #1');
      expect(steppedDown, isFalse);
      expect(adaptive.consecutiveRecoveries, 1);
      expect(adaptive.isSteppedDown, isFalse);

      // Duplicate errors in the same attempt burst are suppressed.
      handleAdaptiveError(PlayerErrorType.networkDropped, 'EOF #2');
      handleAdaptiveError(PlayerErrorType.bufferingError, 'buffer #3');
      expect(steppedDown, isFalse);
      expect(adaptive.consecutiveRecoveries, 1);
      expect(adaptive.isSteppedDown, isFalse);

      // A new attempt sequence allows the next real error to count (2/2 -> step down).
      handler.registerAttempt(track.id);
      expect(handler.currentAttemptSequence, firstSeq + 1);
      handleAdaptiveError(PlayerErrorType.networkDropped, 'retry EOF');
      expect(steppedDown, isTrue);
      expect(adaptive.isSteppedDown, isTrue);
      expect(
        adaptive.effectivePreference('High', route: NetworkRouteType.mobile),
        'Medium',
      );
      handler.cancelPendingRetry();
    });

    test('B2: HealthyPlayAccumulator rejects seeks/pauses and gates completion credit',
        () {
      var nowMs = 10000;
      final acc = HealthyPlayAccumulator(clockMs: () => nowMs);

      // Initial sample establishes baseline only.
      acc.recordTick(
        position: const Duration(seconds: 1),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, Duration.zero);

      // Forward seek jump 1s -> 35s in 100ms wall time is rejected.
      nowMs += 100;
      acc.recordTick(
        position: const Duration(seconds: 35),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, Duration.zero);
      expect(acc.hasReachedThreshold, isFalse);
      expect(
        acc.qualifiesOnCompletion(trackDuration: const Duration(minutes: 3)),
        isFalse,
      );

      // Backward seek 35s -> 5s is rejected.
      nowMs += 1000;
      acc.recordTick(
        position: const Duration(seconds: 5),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, Duration.zero);

      // Large forward jump > 5s even after a long wall gap is rejected.
      nowMs += 20000;
      acc.recordTick(
        position: const Duration(seconds: 12),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, Duration.zero);

      // Pause clears baseline so a jump while paused cannot credit playback.
      nowMs += 1000;
      acc.recordTick(
        position: const Duration(seconds: 12),
        isPlaying: false,
        isReady: true,
      );
      nowMs += 5000;
      acc.recordTick(
        position: const Duration(seconds: 15),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, Duration.zero);

      // Genuine 1s ticks accumulate accurately to 30s.
      for (var i = 0; i < 29; i++) {
        nowMs += 1000;
        acc.recordTick(
          position: Duration(seconds: 16 + i),
          isPlaying: true,
          isReady: true,
        );
      }
      expect(acc.accumulated, const Duration(seconds: 29));
      expect(acc.hasReachedThreshold, isFalse);
      expect(
        acc.qualifiesOnCompletion(trackDuration: const Duration(seconds: 30)),
        isFalse,
      );
      expect(acc.qualifiesOnCompletion(trackDuration: null), isFalse);

      nowMs += 1000;
      acc.recordTick(
        position: const Duration(seconds: 45),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, const Duration(seconds: 30));
      expect(acc.hasReachedThreshold, isTrue);
      expect(
        acc.qualifiesOnCompletion(trackDuration: const Duration(minutes: 3)),
        isTrue,
      );

      // reset() clears accumulated playback and baseline.
      acc.reset();
      expect(acc.accumulated, Duration.zero);
      expect(acc.hasReachedThreshold, isFalse);

      // Short track (< 30s): 20s track requires >= 17s (85%).
      acc.recordTick(
        position: const Duration(seconds: 1),
        isPlaying: true,
        isReady: true,
      );
      for (var i = 0; i < 16; i++) {
        nowMs += 1000;
        acc.recordTick(
          position: Duration(seconds: 2 + i),
          isPlaying: true,
          isReady: true,
        );
      }
      expect(acc.accumulated, const Duration(seconds: 16));
      expect(
        acc.qualifiesOnCompletion(trackDuration: const Duration(seconds: 20)),
        isFalse,
      );
      nowMs += 1000;
      acc.recordTick(
        position: const Duration(seconds: 18),
        isPlaying: true,
        isReady: true,
      );
      expect(acc.accumulated, const Duration(seconds: 17));
      expect(
        acc.qualifiesOnCompletion(trackDuration: const Duration(seconds: 20)),
        isTrue,
      );
    });

    test('B3: toggling off or invalidating mid-flight discards stale result and keeps cache clean',
        () async {
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000',
                ),
              ]),
        },
      );

      // (i) Toggle OFF mid-flight during searchFn.
      var searchCalls = 0;
      var altCalls = 0;
      final searchEntered = Completer<void>();
      final searchGate = Completer<void>();
      final toggleResolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          searchCalls++;
          if (searchCalls == 1) {
            searchEntered.complete();
            await searchGate.future;
          }
          return [
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::m1'),
              pluginId: 'jisaavn',
              confidence: 0.96,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          altCalls++;
          return ResolvedMediaSource(
            uri: Uri.parse('https://saavn.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: 'jisaavn',
          );
        },
      );

      final track = _track(id: 'ytmusic::b3_toggle');
      final inFlightToggle = toggleResolver.resolve(track);
      await searchEntered.future;
      toggleResolver.setPreferHighestBitrateWifi(false);
      searchGate.complete();
      final toggleResult = await inFlightToggle;
      expect(toggleResult.uri.toString(), 'https://yt.example/140.opus');
      expect(altCalls, 0);

      // Re-enabling must re-search (cache stayed empty).
      toggleResolver.setPreferHighestBitrateWifi(true);
      final afterReenable = await toggleResolver.resolve(track);
      expect(afterReenable.uri.toString(), 'https://saavn.example/320.m4a');
      expect(searchCalls, 2);

      // (ii) invalidateWifiUpgradeCache() mid-flight during _getAlternatePluginIds() and resolveAltFn.
      var invSearchCalls = 0;
      var blockPlugins = false;
      var blockAlt = false;
      final pluginsEntered = Completer<void>();
      final pluginsGate = Completer<void>();
      final altEntered = Completer<void>();
      final altGate = Completer<void>();
      var pluginsToReturn = ['jisaavn'];

      final invResolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async {
          if (blockPlugins) {
            pluginsEntered.complete();
            await pluginsGate.future;
          }
          return pluginsToReturn;
        },
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          invSearchCalls++;
          return [
            ScoredTrackCandidate(
              track: _track(id: '${pluginIds.first}::m1'),
              pluginId: pluginIds.first,
              confidence: 0.96,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          if (blockAlt) {
            altEntered.complete();
            await altGate.future;
          }
          return ResolvedMediaSource(
            uri: Uri.parse('https://saavn.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: candidate.id.split('::').first,
          );
        },
      );

      // Populate cache with ['jisaavn'] first.
      final trackInv = _track(id: 'ytmusic::b3_inv');
      await invResolver.resolve(trackInv);
      expect(invSearchCalls, 1);

      // Block inside _getAlternatePluginIds(), invalidate mid-flight, return ['jisaavn', 'tidal'].
      blockPlugins = true;
      pluginsToReturn = ['jisaavn', 'tidal'];
      final stalePluginsCall = invResolver.resolve(trackInv);
      await pluginsEntered.future;
      invResolver.invalidateWifiUpgradeCache();
      pluginsGate.complete();
      final stalePluginsRes = await stalePluginsCall;
      expect(stalePluginsRes.uri.toString(), 'https://yt.example/140.opus');
      expect(invSearchCalls, 1);

      // Block inside resolveAltFn, invalidate mid-flight -> stale result must not repopulate cache.
      blockPlugins = false;
      blockAlt = true;
      pluginsToReturn = ['jisaavn'];
      final staleAltCall = invResolver.resolve(trackInv);
      await altEntered.future;
      invResolver.invalidateWifiUpgradeCache();
      altGate.complete();
      final staleAltRes = await staleAltCall;
      expect(staleAltRes.uri.toString(), 'https://yt.example/140.opus');
      expect(invSearchCalls, 2);

      // Cache remained empty, so a fresh call re-searches and upgrades.
      blockAlt = false;
      final freshRes = await invResolver.resolve(trackInv);
      expect(freshRes.uri.toString(), 'https://saavn.example/320.m4a');
      expect(invSearchCalls, 3);
    });

    test('B4: resolves alternates concurrently with deterministic priority winner and enforces budgets',
        () async {
      final plugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async => const PluginResponse.streams([
                StreamSource(
                  url: 'https://yt.example/140.opus',
                  quality: Quality.high,
                  format: 'opus;bitrate=140000',
                ),
              ]),
        },
      );

      // (i) Rendezvous proves concurrency (sequential execution would deadlock/timeout).
      final jisaavnStarted = Completer<void>();
      final tidalStarted = Completer<void>();
      final concurrentResolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn', 'tidal'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async => [
          ScoredTrackCandidate(
            track: _track(id: 'jisaavn::m1'),
            pluginId: 'jisaavn',
            confidence: 0.95,
          ),
          ScoredTrackCandidate(
            track: _track(id: 'tidal::m2'),
            pluginId: 'tidal',
            confidence: 0.95,
          ),
        ],
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          if (candidate.id.startsWith('jisaavn::')) {
            jisaavnStarted.complete();
            await tidalStarted.future.timeout(const Duration(seconds: 2));
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return ResolvedMediaSource(
              uri: Uri.parse('https://saavn.example/320.m4a'),
              isOffline: false,
              isWifi: true,
              quality: Quality.high,
              format: 'aac;bitrate=320000',
              bitrateBps: 320000,
              sourcePluginId: 'jisaavn',
            );
          }
          tidalStarted.complete();
          await jisaavnStarted.future.timeout(const Duration(seconds: 2));
          // Finishes before jisaavn with equal 320 kbps; jisaavn must still win deterministically.
          return ResolvedMediaSource(
            uri: Uri.parse('https://tidal.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: 'tidal',
          );
        },
      );
      final concurrentRes =
          await concurrentResolver.resolve(_track(id: 'ytmusic::b4_par'));
      expect(concurrentRes.sourcePluginId, 'jisaavn');

      // (ii) Overall upgrade deadline expiry silently falls back to baseSource.
      final budgetResolver = _makeResolver(
        pluginService: plugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        crossPluginUpgradeBudget: const Duration(milliseconds: 100),
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async => [
          ScoredTrackCandidate(
            track: _track(id: 'jisaavn::slow'),
            pluginId: 'jisaavn',
            confidence: 0.96,
          ),
        ],
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          return ResolvedMediaSource(
            uri: Uri.parse('https://saavn.example/320.m4a'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=320000',
            bitrateBps: 320000,
            sourcePluginId: 'jisaavn',
          );
        },
      );
      final timedOutRes =
          await budgetResolver.resolve(_track(id: 'ytmusic::b4_budget'));
      expect(timedOutRes.uri.toString(), 'https://yt.example/140.opus');
      expect(timedOutRes.sourcePluginId, 'ytmusic');

      // (iii) Slow origin extraction consuming total resolution budget skips upgrade.
      var now = DateTime(2027, 1, 2, 12);
      var originBudgetSearchCalls = 0;
      final slowOriginPlugin = _FakePluginService(
        handlers: {
          'ytmusic': (_) async {
            now = now.add(const Duration(seconds: 39));
            return const PluginResponse.streams([
              StreamSource(
                url: 'https://yt.example/140.opus',
                quality: Quality.high,
                format: 'opus;bitrate=140000',
              ),
            ]);
          },
        },
      );
      final slowOriginResolver = _makeResolver(
        pluginService: slowOriginPlugin,
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        clock: () => now,
        totalResolutionBudget: const Duration(seconds: 40),
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          originBudgetSearchCalls++;
          return const [];
        },
      );
      final slowOriginRes =
          await slowOriginResolver.resolve(_track(id: 'ytmusic::b4_origin'));
      expect(slowOriginRes.uri.toString(), 'https://yt.example/140.opus');
      expect(originBudgetSearchCalls, 0);
    });

    test('N1-N5 & N7a: Hi-Res guard, Atmos skip, no partial negative cache, safeToPreload, strict IDs/NaN, and origin bitrate cache key',
        () async {
      // N1: Hi-Res rejects lower-resolution lossless even when bitrate is higher.
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.hiRes,
          currentQuality: Quality.lossless,
          currentBitrateBps: 1200000,
          currentBits: 24,
          currentRate: 96000,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 1411000,
          candidateBits: 16,
          candidateRate: 44100,
        ),
        isFalse,
      );
      expect(
        shouldUpgradeCrossPluginStream(
          wifiPreference: AudioStreamQualityPreference.hiRes,
          currentQuality: Quality.lossless,
          currentBitrateBps: 2500000,
          currentBits: 24,
          currentRate: 192000,
          candidateQuality: Quality.lossless,
          candidateBitrateBps: 2800000,
          candidateBits: 24,
          candidateRate: 96000,
        ),
        isFalse,
      );

      // N5: Empty plugin IDs ('::123') and non-finite confidence rejected.
      final validTrack = _track(id: 'jisaavn::456');
      expect(
        isCrossPluginQualityMatch(
          source: _track(id: '::123'),
          candidate: _track(id: '::456'),
          confidence: 0.99,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: _track(id: '::123'),
          candidate: validTrack,
          confidence: 0.99,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: _track(id: 'ytmusic::123'),
          candidate: validTrack,
          confidence: double.nan,
          isStrongMatch: true,
        ),
        isFalse,
      );
      expect(
        isCrossPluginQualityMatch(
          source: _track(id: 'ytmusic::123'),
          candidate: validTrack,
          confidence: double.infinity,
          isStrongMatch: true,
        ),
        isFalse,
      );

      // N2: HDMI Dolby Atmos passthrough skips cross-plugin upgrade.
      var atmosSearchCalls = 0;
      final atmosResolver = _makeResolver(
        pluginService: _FakePluginService(
          handlers: {
            'ytmusic': (_) async => const PluginResponse.streams([
                  StreamSource(
                    url: 'https://yt.example/atmos.eac3',
                    quality: Quality.high,
                    format: 'audio/eac3;atmos=1;bitrate=768000',
                  ),
                ]),
          },
        ),
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          atmosSearchCalls++;
          return const [];
        },
      )..mode = SpatialMode.hdmi;
      final atmosRes =
          await atmosResolver.resolve(_track(id: 'ytmusic::atmos'));
      expect(atmosRes.atmos, isTrue);
      expect(atmosRes.uri.toString(), 'https://yt.example/atmos.eac3');
      expect(atmosSearchCalls, 0);

      // N3 & N4 & N5(trackId/pluginId mismatch):
      var n3SearchCalls = 0;
      var alt1TimesOut = true;
      var alt1ExpiringSoon = false;
      final n3Resolver = _makeResolver(
        pluginService: _FakePluginService(
          handlers: {
            'ytmusic': (_) async => const PluginResponse.streams([
                  StreamSource(
                    url: 'https://yt.example/140.opus',
                    quality: Quality.high,
                    format: 'opus;bitrate=140000',
                  ),
                ]),
          },
        ),
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn', 'tidal'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          n3SearchCalls++;
          return [
            // Mismatched candidate.pluginId vs candidate.track.id must be ignored.
            ScoredTrackCandidate(
              track: _track(id: 'evil::spoofed'),
              pluginId: 'jisaavn',
              confidence: 1.0,
            ),
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::m1'),
              pluginId: 'jisaavn',
              confidence: 0.96,
            ),
            ScoredTrackCandidate(
              track: _track(id: 'tidal::m2'),
              pluginId: 'tidal',
              confidence: 0.95,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async {
          expect(candidate.id, isNot('evil::spoofed'));
          if (candidate.id.startsWith('jisaavn::')) {
            if (alt1TimesOut) throw TimeoutException('alt 1 timeout');
            if (alt1ExpiringSoon) {
              final soon =
                  BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5);
              return ResolvedMediaSource(
                uri: Uri.parse('https://saavn.example/expiring.m4a'),
                isOffline: false,
                isWifi: true,
                expiresAt: soon,
                quality: Quality.high,
                format: 'aac;bitrate=320000',
                bitrateBps: 320000,
                sourcePluginId: 'jisaavn',
              );
            }
            return ResolvedMediaSource(
              uri: Uri.parse('https://saavn.example/320.m4a'),
              isOffline: false,
              isWifi: true,
              quality: Quality.high,
              format: 'aac;bitrate=320000',
              bitrateBps: 320000,
              sourcePluginId: 'jisaavn',
            );
          }
          // Alt #2 returns non-upgrade.
          return ResolvedMediaSource(
            uri: Uri.parse('https://tidal.example/140.aac'),
            isOffline: false,
            isWifi: true,
            quality: Quality.high,
            format: 'aac;bitrate=140000',
            bitrateBps: 140000,
            sourcePluginId: 'tidal',
          );
        },
      );

      final n3Track = _track(id: 'ytmusic::n3');
      // Alt #1 times out, alt #2 non-upgrade -> must NOT negative-cache.
      final n3First = await n3Resolver.resolve(n3Track);
      expect(n3First.uri.toString(), 'https://yt.example/140.opus');
      expect(n3SearchCalls, 1);

      // Alt #1 returns expiring (!safeToPreload) stream -> skipped and NOT negative-cached.
      alt1TimesOut = false;
      alt1ExpiringSoon = true;
      final n4Res = await n3Resolver.resolve(n3Track);
      expect(n4Res.uri.toString(), 'https://yt.example/140.opus');
      expect(n3SearchCalls, 2);

      // Once alt #1 succeeds normally, re-searches and upgrades.
      alt1ExpiringSoon = false;
      final n3Recovered = await n3Resolver.resolve(n3Track);
      expect(n3Recovered.uri.toString(), 'https://saavn.example/320.m4a');
      expect(n3SearchCalls, 3);

      // N7(a): Cache key includes origin quality/bitrate so degraded origin still upgrades.
      var originBitrate = 320000;
      var n7SearchCalls = 0;
      final n7Resolver = _makeResolver(
        pluginService: _FakePluginService(
          handlers: {
            'ytmusic': (_) async => PluginResponse.streams([
                  StreamSource(
                    url: 'https://yt.example/$originBitrate.opus',
                    quality: Quality.high,
                    format: 'opus;bitrate=$originBitrate',
                  ),
                ]),
          },
        ),
        networkRouteProvider: () async => NetworkRouteType.wifi,
        preferHighestBitrateWifiProvider: () => true,
        alternatePluginsProvider: () async => ['jisaavn'],
        isStrongMatchFn: ({required source, required candidate}) => true,
        crossPluginSearchFn: ({required source, required pluginIds}) async {
          n7SearchCalls++;
          return [
            ScoredTrackCandidate(
              track: _track(id: 'jisaavn::m1'),
              pluginId: 'jisaavn',
              confidence: 0.96,
            ),
          ];
        },
        resolveAlternateStreamFn: ({required candidate, required preference}) async =>
            ResolvedMediaSource(
          uri: Uri.parse('https://saavn.example/320.m4a'),
          isOffline: false,
          isWifi: true,
          quality: Quality.high,
          format: 'aac;bitrate=320000',
          bitrateBps: 320000,
          sourcePluginId: 'jisaavn',
        ),
      );

      final n7Track = _track(id: 'ytmusic::n7');
      final orig320 = await n7Resolver.resolve(n7Track);
      expect(orig320.uri.toString(), 'https://yt.example/320000.opus');
      expect(n7SearchCalls, 1);

      // Origin degrades to 128 kbps -> distinct cache key triggers upgrade search.
      originBitrate = 128000;
      final degradedUpgraded = await n7Resolver.resolve(n7Track);
      expect(degradedUpgraded.uri.toString(), 'https://saavn.example/320.m4a');
      expect(n7SearchCalls, 2);
    });
  });
}
