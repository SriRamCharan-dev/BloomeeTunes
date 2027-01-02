import 'dart:developer';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'player/android_spatial.dart';
import 'player/spatial_audio.dart';

import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/models/exported.dart' hide MediaItem;
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/player/media_resolver_service.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/services/player/queue_manager.dart';
import 'package:Bloomee/services/player/related_songs_manager.dart';
import 'package:Bloomee/services/player/buds_auto_switch.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/player/recently_played_tracker.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/meta_resolver/smart_track_replacement_service.dart';
import 'package:Bloomee/services/discord_service.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:async/async.dart';
import 'package:easy_debounce/easy_debounce.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rxdart/rxdart.dart';

/// What a playlist's play button does (see
/// [BloomeeMusicPlayer.playOrResumePlaylist]).
enum PlaylistPlayAction { resume, resyncAndResume, load }

/// BloomeeTunes main audio player.
///
/// Extends [BaseAudioHandler] so the OS MediaSession contract is satisfied:
/// the notification, headset buttons, lock screen, and Android Auto all work
/// correctly without any extra native code.
///
/// ## Audio Session / Focus Lifecycle
/// AudioSession.configure() is called **before** this class is instantiated
/// (in audio_service_initializer.dart → setupPlayerCubit()). By the time the
/// first user tap reaches play(), the session is already fully configured and
/// setActive(true) → requestAudioFocus() is guaranteed to work.
///
/// ## Interruption Handling
/// The handler is **synchronous** — matches the official audio_session example.
/// Per the audio_session documentation:
///   - AudioInterruptionType.pause END → auto-resume (e.g. call ended)
///   - AudioInterruptionType.unknown END → do NOT auto-resume (user must press play)
/// The `_shouldResumeAfterInterruption` bool is a single field encoding one decision.
///
/// ## Concurrency
/// All play/resolve operations use [CancelableCompleter] / [CancelableOperation]
/// so that rapid track skipping never leaves orphaned network requests.
class BloomeeMusicPlayer extends BaseAudioHandler
    with SeekHandler, QueueHandler {
  late PlayerEngine engine;

  late PlayerErrorHandler _errorHandler;
  late QueueManager _queueManager;
  late RelatedSongsManager _relatedSongsManager;
  late RecentlyPlayedTracker _recentlyPlayedTracker;
  late MediaResolverService _resolver;
  late SmartTrackReplacementService _replacements;

  // Long-lived stream subjects — kept open to prevent downstream StreamBuilder
  // widgets from entering error state when the player is revived.
  BehaviorSubject<bool> fromPlaylist = BehaviorSubject<bool>.seeded(false);
  BehaviorSubject<bool> isOffline = BehaviorSubject<bool>.seeded(false);
  BehaviorSubject<LoopMode> loopMode =
      BehaviorSubject<LoopMode>.seeded(LoopMode.off);
  BehaviorSubject<bool> isResolving = BehaviorSubject<bool>.seeded(false);
  BehaviorSubject<UsbBitPerfectStatus> usbBitPerfectStatus =
      BehaviorSubject<UsbBitPerfectStatus>.seeded(
    UsbBitPerfectStatus.unsupported,
  );

  bool _isDisposed = false;
  bool _usbBitPerfectEnabled = false;
  int _usbBitPerfectSeq = 0;
  int? _lastUsbDeviceId;
  StreamSubscription? _usbFormatSub;
  Timer? _usbFormatTimer;

  Future<UsbBitPerfectStatus> _requestUsbFormat(bool enabled) {
    final info = engine.sourceInfo;
    final channels = switch (info?.channels) {
      'mono' || '1' => 1,
      'stereo' || '2' => 2,
      _ => null,
    };
    final encoding = switch (info?.explicitBits) {
      16 => 'pcm_16bit',
      24 => 'pcm_24bit_packed',
      32 => 'pcm_32bit',
      _ => switch (info?.format) {
          's16' || 's16p' => 'pcm_16bit',
          's32' || 's32p' => 'pcm_32bit',
          'float' || 'floatp' || 'flt' || 'fltp' => 'pcm_float',
          _ => null,
        },
    };
    return AndroidSpatial.setUsbBitPerfect(
        enabled: enabled,
        sampleRate: info?.sampleRate,
        channels: channels,
        encoding: encoding);
  }

  // ── Concurrency tokens ─────────────────────────────────────────────────────
  CancelableCompleter<void>? _playCompleter;
  bool _playRequested = false;
  Duration _retryPosition = Duration.zero;
  CancelableOperation<(Track, ResolvedMediaSource)>? _preResolveOp;
  CancelableOperation<(Track, ResolvedMediaSource)>? _currentResolveOp;
  bool _isAdvancing = false;

  // ── Preload identity ───────────────────────────────────────────────────────
  String? _preloadedTrackId;
  bool _preloadedTrackOffline = false;
  ResolvedMediaSource? _standbySource;
  bool _renewedStandby = false;
  StreamSubscription<List<ConnectivityResult>>? _networkSub;
  NetworkRouteType _networkRoute = NetworkRouteType.other;
  bool _isOnline = true;
  bool get _isMobileData => _networkRoute == NetworkRouteType.mobile;
  String? _deferredPreloadForTrackId;
  bool? _lastOnline;
  int _preloadCheckSeq = 0;
  String? _healthTrackId;
  bool _currentTrackHadNetworkError = false;
  bool _currentTrackHealthRecorded = false;
  final HealthyPlayAccumulator _healthyPlay = HealthyPlayAccumulator();
  bool _needsReload = false;
  int _intent = 0;

  bool _canActivate(String? id) =>
      id != null &&
      id == _preloadedTrackId &&
      engine.isPreloaded &&
      (engine.albumHandoffStarted || (_standbySource?.safeToPreload ?? false));
  // The track a preload was last started for (in flight or done).
  String? _preloadTargetId;

  // ── Stream subscriptions ───────────────────────────────────────────────────
  StreamSubscription? _engineStateSub;
  StreamSubscription? _completionSub;
  StreamSubscription? _errorSub;
  StreamSubscription? _queueSyncSub;
  StreamSubscription? _positionSuccessSub;
  StreamSubscription<AudioInterruptionEvent>? _audioInterruptionSub;
  StreamSubscription<void>? _audioNoisySub;
  Timer? _relatedSongTimer;

  // ── Audio session state ────────────────────────────────────────────────────
  AudioSession? _audioSession;
  // Volume before duck — restored when duck ends.
  double? _volumeBeforeDuck;
  // True only when we paused due to an interruption with AudioInterruptionType.pause.
  // Per audio_session docs: only resume automatically on 'pause' end, never on 'unknown'.
  bool _shouldResumeAfterInterruption = false;

  // ── M-12 ──────────────────────────────────────────────────────────────────
  Duration _savedPositionForRevive = Duration.zero;

  // ── Modular component accessors ───────────────────────────────────────────
  BehaviorSubject<bool> get shuffleMode => _queueManager.shuffleMode;
  BehaviorSubject<PlayerError?> get lastError => _errorHandler.lastError;
  BehaviorSubject<List<Track>> get relatedSongs =>
      _relatedSongsManager.relatedSongs;

  @override
  BehaviorSubject<String> get queueTitle => _queueManager.queueTitle;

  Track _currentTrack = trackNull;
  Track get currentTrackInfo => _currentTrack;

  /// Unmodifiable.
  List<Track> get queueTracks => _queueManager.tracks;
  int get currentQueueIndex => _queueManager.currentIndex;
  PluginService get pluginService => ServiceLocator.pluginService;
  SmartTrackReplacementService get smartReplacement => _replacements;

  // ─── Constructor ───────────────────────────────────────────────────────────

  BloomeeMusicPlayer() {
    _initEngine();
    _initModules();
    _initSubscriptions();
    _setupInterruptionListeners();
    // Engine settings (EQ, crossfade) restore happens async — acceptable
    // because the first play() will work with defaults until restore completes.
    _restoreEngineSettings();
    // Session restore runs after engine settings but does NOT auto-play.
    _restoreLastSession();
  }

  /// Restores the last queue from SettingsDAO so the user sees it on relaunch.
  ///
  /// Intentionally does NOT auto-play — the user must tap play to resume.
  /// Guarded by [_isDisposed] so a rapid dispose() during cold start is safe.
  Future<void> _restoreLastSession() async {
    if (_isDisposed) return;
    try {
      final restored = await _queueManager.restoreQueueState();
      if (_isDisposed) return; // re-check after await
      if (restored) {
        final track = _queueManager.currentTrack;
        if (track != null) {
          _updateCurrentTrack(track);
        }
      }
    } catch (e) {
      log('Session restore failed: $e', name: 'BloomeeMusicPlayer');
    }
  }

  // ─── Engine & Module Initialization ───────────────────────────────────────

  void _initEngine() {
    _isDisposed = false;
    engine = PlayerEngine();
  }

  /// Attaches to the already-configured AudioSession singleton and subscribes
  /// to interruption events. Since setupAudioSession() ran before this class
  /// was constructed, AudioSession.instance is guaranteed to be configured.
  ///
  /// This method is synchronous in its listener setup — it only calls `.then()`
  /// to retrieve the singleton, not to do async work. The listeners themselves
  /// are synchronous per the official audio_session example pattern.
  void _setupInterruptionListeners() {
    AudioSession.instance.then((session) {
      if (_isDisposed) return;
      _audioSession = session;

      // Cancel any existing subs first (safe for revive() calls).
      _audioInterruptionSub?.cancel();
      _audioNoisySub?.cancel();

      // Synchronous listener body: per audio_session official example, the
      // handler does NOT use async/await. Operations like pause/play are
      // called fire-and-forget — the engine queues them internally.
      _audioInterruptionSub =
          session.interruptionEventStream.listen(_handleInterruptionSync);

      _audioNoisySub = session.becomingNoisyEventStream
          .listen((_) => _onHeadphonesUnplugged());
    });
  }

  // ─── Interruption Handler ─────────────────────────────────────────────────

  /// Synchronous interruption handler.
  ///
  /// CRITICAL: This MUST be synchronous. The audio_session official example
  /// (pub.dev/packages/audio_session/example) uses synchronous calls throughout.
  /// Async handlers create a race: if BEGIN and END events arrive close together
  /// (short call, short notification), two async handlers can run concurrently
  /// and read/write `_shouldResumeAfterInterruption` in undefined order.
  ///
  /// Per the audio_session documentation:
  ///   - `pause` END   → interruption ended, auto-resume
  ///   - `unknown` END → interruption ended, do NOT auto-resume (user presses play)
  void _handleInterruptionSync(AudioInterruptionEvent event) {
    if (_isDisposed) return;

    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          // Lower volume to 35% for notifications/navigation. Restore on end.
          _volumeBeforeDuck ??= engine.volume;
          engine.setVolume((engine.volume * 0.35).clamp(0.0, 1.0));

        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // Both map to "pause" on begin — the distinction matters only on END.
          _shouldResumeAfterInterruption |= _playRequested;
          _playRequested = false;
          ++_intent;
          _errorHandler.cancelPendingRetry();
          unawaited(engine.pause());
      }
      return;
    }

    // — Interruption ended —
    switch (event.type) {
      case AudioInterruptionType.duck:
        final prev = _volumeBeforeDuck;
        _volumeBeforeDuck = null;
        if (prev != null) engine.setVolume(prev.clamp(0.0, 1.0));

      case AudioInterruptionType.pause:
        // e.g. short phone call ended, alarm finished → auto-resume.
        if (_shouldResumeAfterInterruption) {
          _shouldResumeAfterInterruption = false;
          _resumePlaybackAfterInterruption();
        }

      case AudioInterruptionType.unknown:
        // Per audio_session docs: "The interruption ended but we should NOT resume."
        // This includes the case where the OS sends AUDIOFOCUS_LOSS (permanent)
        // followed later by AUDIOFOCUS_GAIN — the user should press play manually.
        _shouldResumeAfterInterruption = false;
    }
  }

  /// Re-requests audio focus and resumes playback after an interruption ends.
  /// Called fire-and-forget from the synchronous handler.
  void _resumePlaybackAfterInterruption() {
    play().catchError((Object e) {
      log('Resume after interruption failed: $e', name: 'BloomeeMusicPlayer');
    });
  }

  void _onHeadphonesUnplugged() {
    if (!_isDisposed) unawaited(pause());
  }

  // ─── Audio Session Activation ──────────────────────────────────────────────

  Future<bool> _activateAudioSession() async {
    try {
      final session = _audioSession ?? await AudioSession.instance;
      _audioSession = session;
      return await session.setActive(true);
    } catch (e) {
      log('setActive(true) failed: $e', name: 'BloomeeMusicPlayer');
      return false;
    }
  }

  Future<void> _deactivateAudioSession() async {
    try {
      await _audioSession?.setActive(false);
    } catch (_) {}
  }

  // ─── Engine Settings Restore ───────────────────────────────────────────────

  Future<void> refreshAudioSource() async {
    _resolver.resetAdaptiveQuality();
    _resolver.invalidate();
    _deferredPreloadForTrackId = null;
    _preResolveOp?.cancel();
    _clearPreloadedMarker();
    await engine.clearPreload();
    if (!_isDisposed &&
        !_isLoadingTrack &&
        !engine.suspendsPreload &&
        engine.state != EngineState.idle) {
      _preResolveNextTrack();
    }
  }

  /// Applies the opt-in Wi-Fi cross-plugin highest-bitrate routing preference
  /// without writing Isar by default (SettingsCubit is the single writer).
  Future<void> configurePreferHighestBitrateWifi(
    bool enabled, {
    bool persist = false,
  }) async {
    _resolver.setPreferHighestBitrateWifi(enabled);
    if (!persist) return;
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingBool(SettingKeys.preferHighestBitrateWifi, enabled);
  }

  Future<void> configureSpatial(SpatialMode mode, int radius) async {
    final changed = mode != engine.spatialMode;
    _resolver.mode = mode;
    await engine.setSpatialMode(mode, radius);
    final dao = SettingsDAO(DBProvider.db);
    // Receiver volume is independent. Never arm passthrough on startup.
    await dao.putSettingStr(SettingKeys.spatialMode,
        mode == SpatialMode.hdmi ? SpatialMode.off.name : mode.name);
    await dao.putSettingStr(
        SettingKeys.headRadius, engine.headRadius.toString());
    if (changed && !_isDisposed) await refreshAudioSource();
  }

  Future<void> configureReplayGain(ReplayGainMode mode) async {
    await engine.setReplayGainMode(mode);
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingStr(SettingKeys.replayGainMode, mode.key);
  }

  Future<void> configureReplayGainFallback(
    ReplayGainFallbackLevel level, {
    bool persist = true,
  }) async {
    await engine.setReplayGainFallback(level);
    if (!persist) return;
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingStr(SettingKeys.replayGainFallback, level.key);
  }

  Future<void> configureAndroidAudioOutput(AndroidAudioOutput backend) async {
    await engine.setAndroidAudioOutput(backend);
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingStr(SettingKeys.androidAudioOutput, backend.key);
  }

  /// Applies the album-aware auto-gapless preference without writing Isar by
  /// default (SettingsCubit is the single writer).
  Future<void> configureAutoGapless(
    bool enabled, {
    bool persist = false,
  }) async {
    await engine.setAutoGapless(enabled);
    if (!_isLoadingTrack &&
        engine.state != EngineState.idle &&
        !engine.albumHandoffStarted) _preResolveNextTrack();
    if (!persist) return;
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingBool(SettingKeys.autoGapless, enabled);
  }

  /// Applies the software resampling quality preference without writing Isar by
  /// default (SettingsCubit is the single writer).
  Future<void> configureResamplerQuality(
    ResamplerQuality quality, {
    bool persist = false,
  }) async {
    await engine.setResamplerQuality(quality);
    if (!persist) return;
    final dao = SettingsDAO(DBProvider.db);
    await dao.putSettingStr(SettingKeys.resamplerQuality, quality.key);
  }

  /// Applies the desktop `audio-exclusive=yes` preference without writing Isar
  /// by default (SettingsCubit is the single writer).
  Future<bool> configureDesktopAudioExclusive(
    bool enabled, {
    bool persist = false,
  }) async {
    final engaged = await engine.setDesktopAudioExclusive(enabled);
    if (persist) {
      final dao = SettingsDAO(DBProvider.db);
      await dao.putSettingBool(SettingKeys.desktopAudioExclusive, enabled);
    }
    return engaged;
  }

  void _emitUsbBitPerfectStatus(UsbBitPerfectStatus status) {
    if (!_isDisposed && !usbBitPerfectStatus.isClosed) {
      usbBitPerfectStatus.add(status);
    }
  }

  Future<void> _usbEngineSyncChain = Future<void>.value();

  void _recordUsbDeviceId(UsbBitPerfectStatus status) {
    if (!status.deviceConnected) {
      _lastUsbDeviceId = null;
    } else if (status.reason != 'query_failed') {
      _lastUsbDeviceId = status.deviceId;
    }
  }

  Future<void> _syncEngineUsbBitPerfect(bool active) {
    final next = _usbEngineSyncChain.catchError((_) {}).then((_) async {
      if (_isDisposed) return;
      try {
        await engine.setUsbBitPerfectActive(active);
      } catch (e) {
        log('USB bit-perfect engine sync failed: $e',
            name: 'BloomeeMusicPlayer');
      }
    });
    _usbEngineSyncChain = next;
    return next;
  }

  Future<UsbBitPerfectStatus> refreshUsbBitPerfect({
    bool reengageIfEnabled = false,
  }) async {
    if (_isDisposed || !Platform.isAndroid) {
      return UsbBitPerfectStatus.unsupported;
    }
    final seq = ++_usbBitPerfectSeq;
    var status = await AndroidSpatial.usbBitPerfectStatus();
    if (_isDisposed || seq != _usbBitPerfectSeq) return status;
    if (reengageIfEnabled &&
        _usbBitPerfectEnabled &&
        status.deviceConnected &&
        status.supported &&
        !status.active &&
        status.reason == null) {
      status = await _requestUsbFormat(true);
      if (_isDisposed || seq != _usbBitPerfectSeq) return status;
    }
    _recordUsbDeviceId(status);
    await _syncEngineUsbBitPerfect(status.isEngaged);
    if (_isDisposed || seq != _usbBitPerfectSeq) return status;
    _emitUsbBitPerfectStatus(status);
    return status;
  }

  /// Applies the user's opt-in USB bit-perfect preference to the Android 14+
  /// mixer API without writing Isar (SettingsCubit is the single writer).
  Future<UsbBitPerfectStatus> configureUsbBitPerfect(bool enabled) async {
    _usbBitPerfectEnabled = enabled;
    if (_isDisposed || !Platform.isAndroid) {
      return UsbBitPerfectStatus.unsupported;
    }
    final seq = ++_usbBitPerfectSeq;
    final status = await _requestUsbFormat(enabled);
    if (_isDisposed || seq != _usbBitPerfectSeq) return status;
    _recordUsbDeviceId(status);
    await _syncEngineUsbBitPerfect(status.isEngaged);
    if (_isDisposed || seq != _usbBitPerfectSeq) return status;
    _emitUsbBitPerfectStatus(status);
    return status;
  }

  void _onUsbBitPerfectChanged(UsbBitPerfectStatus status) {
    if (_isDisposed) return;
    final seq = ++_usbBitPerfectSeq;
    final isQueryFailed = status.reason == 'query_failed';
    final isNewUsbDevice = !isQueryFailed &&
        status.deviceConnected &&
        status.deviceId != _lastUsbDeviceId;
    _recordUsbDeviceId(status);
    if (!_usbBitPerfectEnabled && status.isEngaged) {
      // Do not blindly re-enable DSP bypass from a possibly queued push after
      // disable; re-probe the live OS mixer state under sequence ordering.
      unawaited(refreshUsbBitPerfect());
      return;
    }
    if (_usbBitPerfectEnabled &&
        isNewUsbDevice &&
        status.supported &&
        !status.active &&
        status.reason == null) {
      unawaited(configureUsbBitPerfect(true));
      return;
    }
    unawaited(_syncEngineUsbBitPerfect(status.isEngaged).then((_) {
      if (_isDisposed || seq != _usbBitPerfectSeq) return;
      _emitUsbBitPerfectStatus(status);
    }));
  }

  Future<void> reloadPreferences() => _restoreEngineSettings();

  Future<void> _restoreEngineSettings() async {
    try {
      final dao = SettingsDAO(DBProvider.db);

      final mode = SpatialMode.restore(
          await dao.getSettingStr(SettingKeys.spatialMode),
          android: Platform.isAndroid);
      final radius =
          int.tryParse(await dao.getSettingStr(SettingKeys.headRadius) ?? '') ??
              88;
      _resolver.mode = mode;
      await engine.setSpatialMode(mode, radius);
      final replayGainFallback = ReplayGainFallbackLevel.fromStored(
        await dao.getSettingStr(SettingKeys.replayGainFallback),
      );
      await engine.setReplayGainFallback(replayGainFallback);
      final replayGain = ReplayGainMode.fromStored(
        await dao.getSettingStr(SettingKeys.replayGainMode),
      );
      await engine.setReplayGainMode(replayGain);
      final androidAo = AndroidAudioOutput.fromStored(
        await dao.getSettingStr(SettingKeys.androidAudioOutput),
      );
      await engine.setAndroidAudioOutput(androidAo);
      final usbBitPerfect =
          await dao.getSettingBool(SettingKeys.usbBitPerfect) ?? false;
      _usbBitPerfectEnabled = usbBitPerfect;
      if (Platform.isAndroid && !_isDisposed) {
        AndroidSpatial.setUsbBitPerfectChangedListener(_onUsbBitPerfectChanged);
        await _usbFormatSub?.cancel();
        _usbFormatSub = engine.sourceInfoStream
            .map(
                (i) => (i?.sampleRate, i?.explicitBits, i?.channels, i?.format))
            .distinct()
            .listen((format) {
          _usbFormatTimer?.cancel();
          if (!_usbBitPerfectEnabled || _isDisposed) return;
          _usbFormatTimer = Timer(const Duration(milliseconds: 650), () {
            if (!_isDisposed && _usbBitPerfectEnabled)
              unawaited(configureUsbBitPerfect(true));
          });
        });
        if (usbBitPerfect) {
          await configureUsbBitPerfect(true);
        } else {
          final live = await refreshUsbBitPerfect();
          if (live.active && !_isDisposed && !_usbBitPerfectEnabled) {
            await configureUsbBitPerfect(false);
          }
        }
      }
      final cfStr = await dao.getSettingStr(SettingKeys.crossfadeDuration);
      engine.crossfadeDuration =
          Duration(seconds: int.tryParse(cfStr ?? '0') ?? 0);
      final autoGapless =
          await dao.getSettingBool(SettingKeys.autoGapless) ?? false;
      await engine.setAutoGapless(autoGapless);
      final resamplerQuality = ResamplerQuality.fromStored(
        await dao.getSettingStr(SettingKeys.resamplerQuality),
      );
      await engine.setResamplerQuality(resamplerQuality);
      final desktopAudioExclusive =
          await dao.getSettingBool(SettingKeys.desktopAudioExclusive) ?? false;
      if (Platform.isWindows || Platform.isLinux) {
        await engine.setDesktopAudioExclusive(desktopAudioExclusive);
      }
      final preferHighestBitrateWifi =
          await dao.getSettingBool(SettingKeys.preferHighestBitrateWifi) ??
              false;
      _resolver.setPreferHighestBitrateWifi(preferHighestBitrateWifi);

      final eqSource = await dao.getSettingStr(SettingKeys.eqSource);
      if (eqSource == EqSourceValues.device) {
        // Keep the stored curve available for switching back to built-in EQ.
        await engine.setEqualizerEnabled(false);
      }

      final gainsJson = await dao.getSettingStr(SettingKeys.eqBandGains);
      if (gainsJson != null) {
        try {
          final gains = (jsonDecode(gainsJson) as List)
              .map((e) => (e as num).toDouble())
              .toList();
          if (gains.length == 10) {
            await engine.setEqualizerBandGains(gains, immediate: true);
          }
        } catch (_) {}
      }

      if (eqSource == EqSourceValues.device) return;
      final eqOn = await dao.getSettingBool(SettingKeys.eqEnabled) ?? false;
      await engine.setEqualizerEnabled(eqOn);
    } catch (e) {
      log('restoreEngineSettings failed: $e', name: 'BloomeeMusicPlayer');
    }
  }

  // ─── Module Init ───────────────────────────────────────────────────────────

  void _initModules() {
    _errorHandler = PlayerErrorHandler();
    _queueManager = QueueManager();
    _relatedSongsManager = RelatedSongsManager(ServiceLocator.pluginService);
    _resolver = MediaResolverService.create(ServiceLocator.pluginService);
    _replacements =
        SmartTrackReplacementService.create(ServiceLocator.pluginService);

    engine.canStartCrossfade = () {
      final next = _queueManager.peekNext(loopMode: loopMode.value);
      return canStartCrossfadeForQueue(
        playRequested: _playRequested,
        isLoadingTrack: _isLoadingTrack,
        canActivateNext: !engine.hasAlbumNext && _canActivate(next?.id),
        autoGapless: engine.autoGapless,
        shuffleEnabled: _queueManager.shuffleMode.value,
        current: _queueManager.currentTrack,
        next: next,
      );
    };
    _errorHandler.onClearCachedSource = (_) => _resolver.invalidate();
    _errorHandler.onNetworkTimeout = () {
      if (_isDisposed || !_playRequested) return;
      _needsReload = true;
      unawaited(pause());
      SnackbarService.showMessage(
          'Connection interrupted. Press play to resume.');
    };
    _errorHandler.onSkipToNext = _internalSkipToNext;
    _errorHandler.onRetryCurrentTrack = _retryCurrentTrack;
    _errorHandler.onStopPlayback = () async {
      _playRequested = false;
      ++_intent;
      _playCompleter?.operation.cancel();
      _playCompleter = null;
      _currentResolveOp?.cancel();
      _preResolveOp?.cancel();
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        playing: false,
      ));
      await engine.stop();
      DiscordService.clearPresence();
    };

    _relatedSongsManager.onAddQueueItems = _queueManager.addTracks;
    BudsAutoSwitchService.instance.attach(engine).ignore();

    _recentlyPlayedTracker = RecentlyPlayedTracker(
      engine,
      () => _queueManager.currentTrack,
    );
  }

  // ─── Subscriptions ─────────────────────────────────────────────────────────

  void _initSubscriptions() {
    _networkSub?.cancel();
    final handler = _errorHandler;
    var receivedNetworkEvent = false;
    void applyNetworkRoutes(List<ConnectivityResult> routes) {
      if (_isDisposed || !identical(handler, _errorHandler)) return;
      final prevRoute = _networkRoute;
      final nextRoute = MediaResolverService.classifyConnectivity(routes);
      final online = routes.any((route) => route != ConnectivityResult.none);
      _networkRoute = nextRoute;
      _isOnline = online;
      handler.setOnline(online);
      _resolver.onNetworkRouteChanged(nextRoute);
      if (prevRoute == nextRoute && _lastOnline == online) return;
      _lastOnline = online;
      _healthyPlay.reset();
      final next = _queueManager.peekNext(loopMode: loopMode.value);
      if (next == null ||
          engine.albumHandoffStarted ||
          _preloadedTrackOffline ||
          isLocalMediaId(next.id)) {
        return;
      }
      // Invalidate both late resolver completions and already-open standby audio.
      _preResolveOp?.cancel();
      _preResolveOp = null;
      _clearPreloadedMarker();
      _deferredPreloadForTrackId = null;
      final seq = _preloadCheckSeq;
      unawaited(engine.clearPreload().then((_) {
        if (_isDisposed ||
            !online ||
            _isLoadingTrack ||
            seq != _preloadCheckSeq ||
            engine.state == EngineState.idle ||
            engine.suspendsPreload) return;
        _preResolveNextTrack();
      }));
    }

    unawaited(
      Connectivity().checkConnectivity().then((routes) {
        if (receivedNetworkEvent) return;
        applyNetworkRoutes(routes);
      }).catchError((Object _) {
        if (!receivedNetworkEvent &&
            !_isDisposed &&
            identical(handler, _errorHandler)) {
          _isOnline = true;
          handler.setOnline(true);
        }
      }),
    );

    _networkSub = Connectivity().onConnectivityChanged.listen((routes) {
      receivedNetworkEvent = true;
      applyNetworkRoutes(routes);
    }, onError: (Object _) {
      if (_isDisposed || !identical(handler, _errorHandler)) return;
      _isOnline = true;
      handler.setOnline(true);
    });
    // Combine engine state signals into a single broadcast.
    _engineStateSub = Rx.combineLatest4(
      engine.stateStream,
      engine.playingStream,
      engine.bufferedStream,
      engine.speedStream,
      (s, pl, buf, spd) => (s, pl, buf, spd),
    ).distinct().listen((r) {
      final (s, pl, buf, spd) = r;
      _broadcastPlaybackState(s, pl, engine.position, buf, spd);
    });

    // Mark a track as successfully playing only once we see real position
    // advancement — guards circuit breaker against false positives.
    _positionSuccessSub = engine.positionStream.listen((pos) {
      final isPlaying = engine.playing;
      final isReady = engine.state == EngineState.ready;
      if (pos > Duration.zero && isReady && isPlaying) {
        final track = _queueManager.currentTrack;
        if (track != null) {
          _errorHandler.markTrackSuccess(track.id);
          if (_healthTrackId == track.id &&
              !_currentTrackHealthRecorded &&
              !_currentTrackHadNetworkError) {
            _healthyPlay.recordTick(
              position: pos,
              isPlaying: isPlaying,
              isReady: isReady,
            );
            if (_healthyPlay.hasReachedThreshold) {
              _currentTrackHealthRecorded = true;
              _resolver.recordHealthyPlay(route: _networkRoute);
            }
          }
          if (_isOnline &&
              !_isLoadingTrack &&
              _deferredPreloadForTrackId == track.id &&
              !CellularPreloadPolicy.shouldDeferPreload(
                isMobileData: _isMobileData,
                isNextOfflineOrLocal: false,
                position: pos,
                duration: engine.duration,
                crossfadeDuration: engine.crossfadeDuration,
              )) {
            _deferredPreloadForTrackId = null;
            _preResolveNextTrack(allowCellularPreload: true);
          }
        }
        // Renew a short-lived URL once near the end. Never restart a
        // healthy current track just because the network route changed.
        if (!_isLoadingTrack &&
            !_renewedStandby &&
            _standbySource?.expiresAt != null &&
            engine.duration > Duration.zero &&
            engine.duration - pos <=
                engine.crossfadeDuration + const Duration(seconds: 25) &&
            !_standbySource!.safeToPreload) {
          _renewedStandby = true;
          _preResolveNextTrack();
        }
      } else {
        _healthyPlay.recordTick(
          position: pos,
          isPlaying: isPlaying,
          isReady: isReady,
        );
      }
    });

    _completionSub = engine.completionStream.listen((_) => _onTrackCompleted());

    _errorSub = engine.errorStream.listen((error) {
      if (_isDisposed || engine.state != EngineState.error) return;
      _needsReload = true;
      log('Engine error: $error', name: 'BloomeeMusicPlayer');
      final track = _queueManager.currentTrack;
      if (track != null) {
        if (engine.recoveryPosition > Duration.zero) {
          _retryPosition = engine.recoveryPosition;
        }
        if (_playRequested) {
          final errorType = _errorHandler.categorizeError(error);
          _handlePlayerError(errorType, error, track);
        }
      }
    });

    _queueSyncSub = _queueManager.tracksStream.listen((tracks) {
      _deferredPreloadForTrackId = null;
      queue.add(tracks.map(trackToMediaItem).toList());
      _refreshPreloadIfStale();
      // Don't persist during restore — we'd just write back what we read.
      if (_queueManager.isRestoring) return;
      _schedulePersist();
    });

    // M-11: Related songs check fires every 15s, but only if actively playing.
    // A 15-second Timer.periodic is negligible battery impact — no need for
    // a reactive subscription approach that adds implementation complexity.
    _relatedSongTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_isDisposed && engine.playing) _checkRelatedSongs();
    });
  }

  /// Persists queue + current index shortly after the last change.
  ///
  /// Trailing debounce (not a leading throttle): bursts of queue edits and
  /// rapid track changes collapse into one write that captures the FINAL
  /// state. Must also run on index-only changes (auto-advance, skips), which
  /// do not emit on tracksStream.
  void _schedulePersist() {
    if (_isDisposed || _queueManager.isRestoring) return;
    EasyDebounce.debounce(
      'persist_queue',
      const Duration(seconds: 1),
      () => unawaited(_queueManager.persistQueueState()),
    );
  }

  // ─── Playback State Broadcast ─────────────────────────────────────────────

  void _broadcastPlaybackState(EngineState state, bool playing,
      Duration position, Duration buffered, double speed) {
    final processingState = switch (state) {
      EngineState.idle => AudioProcessingState.idle,
      EngineState.loading => AudioProcessingState.loading,
      EngineState.buffering => AudioProcessingState.buffering,
      EngineState.ready => AudioProcessingState.ready,
      EngineState.completed => AudioProcessingState.completed,
      EngineState.error => AudioProcessingState.error,
    };

    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      processingState: processingState,
      systemActions: const {
        MediaAction.skipToPrevious,
        MediaAction.playPause,
        MediaAction.skipToNext,
        MediaAction.seek,
      },
      androidCompactActionIndices: const [0, 1, 2],
      updatePosition: position,
      updateTime: DateTime.now(),
      playing: playing,
      bufferedPosition: buffered,
      speed: speed,
    ));

    EasyThrottle.throttle('discord_rpc', const Duration(seconds: 1), () {
      DiscordService.updatePresence(
        track: currentTrackInfo,
        isPlaying: playing,
        position: position,
        duration: engine.duration,
      );
    });
  }

  // ─── Track Identity ───────────────────────────────────────────────────────

  Track get currentMedia => _queueManager.currentTrack ?? trackNull;

  void _updateCurrentTrack(Track track) {
    _currentTrack = track;
    mediaItem.add(trackToMediaItem(track));
  }

  // ─── Public Playback Controls ─────────────────────────────────────────────

  @override
  Future<void> play() async {
    if (_isDisposed) return;
    final intent = ++_intent;
    _playRequested = true;
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    final granted = await _activateAudioSession();
    if (_isDisposed || intent != _intent || !_playRequested) return;
    if (!granted) {
      _playRequested = false;
      SnackbarService.showMessage('Audio focus denied. Cannot start playback.');
      return;
    }
    // Cold resume: engine has nothing loaded, but queue has a track
    // (happens after session restore). Resolve and play the current track.
    if (_isLoadingTrack) return;
    if (_needsReload ||
        engine.state == EngineState.idle ||
        engine.state == EngineState.error) {
      final track = _queueManager.currentTrack;
      if (track != null) {
        await _enqueuePlayTrack(track,
            doPlay: true, initialPosition: _retryPosition);
        return;
      }
    }
    final current = _queueManager.currentTrack;
    if (current != null) _errorHandler.registerAttempt(current.id);
    await engine.play();
  }

  @override
  Future<void> pause() async {
    if (_isDisposed) return;
    ++_intent;
    _playRequested = false;
    _errorHandler.cancelPendingRetry();
    // Manual pause clears any pending auto-resume.
    _shouldResumeAfterInterruption = false;
    _healthyPlay.recordTick(
      position: Duration.zero,
      isPlaying: false,
      isReady: false,
    );
    await engine.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_isDisposed) return;
    _healthyPlay.reset();
    await engine.seek(position);
    _healthyPlay.reset();
  }

  Future<void> seekNSecForward(Duration n) async {
    if (_isDisposed) return;
    _healthyPlay.reset();
    final dur = engine.duration;
    await engine.seek(engine.position + n > dur ? dur : engine.position + n);
    _healthyPlay.reset();
  }

  Future<void> seekNSecBackward(Duration n) async {
    if (_isDisposed) return;
    _healthyPlay.reset();
    final back = engine.position - n;
    await engine.seek(back < Duration.zero ? Duration.zero : back);
    _healthyPlay.reset();
  }

  @override
  Future<void> stop() async {
    ++_intent;
    _playRequested = false;
    _retryPosition = Duration.zero;
    _deferredPreloadForTrackId = null;
    _preloadCheckSeq++;
    _healthyPlay.reset();
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _playCompleter?.operation.cancel();
    _playCompleter = null;
    _preResolveOp?.cancel();
    _currentResolveOp?.cancel();
    playbackState.add(playbackState.value
        .copyWith(processingState: AudioProcessingState.idle));
    await engine.stop();
    await _deactivateAudioSession();
    DiscordService.clearPresence();
    await super.stop();
  }

  @override
  Future<void> rewind() async {
    if (_isDisposed) return;
    if (engine.state == EngineState.ready ||
        engine.state == EngineState.buffering) {
      _healthyPlay.reset();
      await engine.seek(Duration.zero);
      _healthyPlay.reset();
    } else if (engine.state == EngineState.completed) {
      final track = _queueManager.currentTrack;
      if (track != null) await _enqueuePlayTrack(track, doPlay: true);
    }
  }

  // ─── Loop / Shuffle ────────────────────────────────────────────────────────

  void setLoopMode(LoopMode mode) {
    _deferredPreloadForTrackId = null;
    loopMode.add(mode);
    engine.setLoopMode(mode);
    // Loop-all changes what follows the last track.
    _refreshPreloadIfStale();
  }

  void setCrossfadeDuration(Duration duration) {
    engine.crossfadeDuration = duration;
  }

  Future<void> shuffle(bool enabled) async {
    _queueManager.setShuffle(enabled);
  }

  // ─── Core Play Dispatch ────────────────────────────────────────────────────

  void _clearPreloadedMarker() {
    _preloadCheckSeq++;
    _standbySource = null;
    _preloadedTrackId = null;
    _preloadedTrackOffline = false;
    _preloadTargetId = null;
  }

  void _handlePlayerError(
    PlayerErrorType errorType,
    String message,
    Track track, [
    dynamic originalError,
  ]) {
    final attemptSeq = _errorHandler.currentAttemptSequence;
    if (_errorHandler.handleError(errorType, message, track, originalError)) {
      _recordAdaptiveNetworkError(
        track.id,
        errorType,
        markTrackHealth: _errorHandler.currentAttemptSequence == attemptSeq,
      );
    }
  }

  void _recordAdaptiveNetworkError(
    String trackId,
    PlayerErrorType errorType, {
    bool markTrackHealth = true,
  }) {
    if (errorType != PlayerErrorType.networkDropped &&
        errorType != PlayerErrorType.bufferingError) {
      return;
    }
    if (markTrackHealth && _healthTrackId == trackId) {
      _currentTrackHadNetworkError = true;
    }
    _resolver.recordNetworkRecovery(
      route: _networkRoute,
      online: _isOnline,
      errorType: errorType,
    );
  }

  Future<void> _enqueuePlayTrack(
    Track track, {
    bool doPlay = true,
    Duration? initialPosition,
  }) {
    if (_isDisposed) return Future.value();
    ++_intent;
    _playRequested = doPlay;
    _needsReload = false;
    _renewedStandby = false;
    _deferredPreloadForTrackId = null;
    if (_healthTrackId != track.id) {
      _healthTrackId = track.id;
      _currentTrackHadNetworkError = false;
      _currentTrackHealthRecorded = false;
      _healthyPlay.reset();
    }
    _preResolveOp?.cancel();
    _preResolveOp = null;
    _retryPosition = initialPosition ?? Duration.zero;
    // Every track change (skip, auto-advance, jump) funnels through here.
    _schedulePersist();

    // Cancel any in-flight play operation — user changed track.
    final prev = _playCompleter;
    final completer = CancelableCompleter<void>(
      onCancel: () => log('Track load cancelled: ${track.title}',
          name: 'BloomeeMusicPlayer'),
    );
    _playCompleter = completer;
    prev?.operation.cancel();

    _errorHandler.registerAttempt(track.id);
    _doPlay(track, completer, doPlay: doPlay, initialPosition: initialPosition);
    return completer.operation.valueOrCancellation().then((_) {});
  }

  Future<void> _doPlay(
    Track track,
    CancelableCompleter<void> token, {
    bool doPlay = true,
    Duration? initialPosition,
  }) async {
    bool alive() => !token.isCanceled && !_isDisposed;
    void complete() {
      if (!token.isCompleted && !token.isCanceled) token.complete();
    }

    if (!alive()) return;

    var resolvedTrack = track;
    final outgoingTrack =
        _currentTrack.id == trackNull.id ? null : _currentTrack;

    try {
      _updateCurrentTrack(track);

      if (doPlay) {
        final granted = await _activateAudioSession();
        if (!alive()) return;
        if (!granted) {
          _playRequested = false;
          _needsReload = true;
          SnackbarService.showMessage(
              'Audio focus denied. Cannot start playback.');
          return complete();
        }
      }

      _currentResolveOp?.cancel();
      engine.setLoadingState();
      isResolving.add(true);

      EngineResult result;
      final canUsePreloaded = _canActivate(track.id);

      if (canUsePreloaded) {
        isOffline.add(_preloadedTrackOffline);
        result = !engine.hasAlbumNext &&
                canCrossfadeTransition(
                  autoGapless: engine.autoGapless,
                  shuffleEnabled: _queueManager.shuffleMode.value,
                  current: outgoingTrack,
                  next: track,
                  hasFadeSource: engine.hasFadeSource,
                  crossfadeDuration: engine.crossfadeDuration,
                  playRequested: _playRequested,
                )
            ? await engine.crossfadeToPreloaded(engine.crossfadeDuration)
            : await engine.activatePreloaded(autoPlay: _playRequested);
        if (!alive()) return;
        _clearPreloadedMarker();
      } else {
        _clearPreloadedMarker();
        await engine.stop(keepLoadingState: true);
        if (!alive()) return;

        _currentResolveOp = CancelableOperation.fromFuture(
          // Plugin HTTP requests can take up to 30 seconds. Do not expire
          // playback at 15 seconds while extraction is still running.
          _resolveWithFallback(track).timeout(const Duration(seconds: 45)),
        );
        final resolved = await _currentResolveOp!.valueOrCancellation();
        if (resolved == null || !alive()) return;

        resolvedTrack = resolved.$1;
        if (resolvedTrack.id != track.id) {
          // Smart Replace swapped in another track: track its success and
          // retries under the id now in the queue.
          _healthTrackId = resolvedTrack.id;
          _currentTrackHadNetworkError = false;
          _currentTrackHealthRecorded = false;
          _healthyPlay.reset();
          _errorHandler.registerAttempt(resolvedTrack.id);
          _updateCurrentTrack(resolvedTrack);
        }
        isOffline.add(resolved.$2.isOffline);

        result = await engine.openDirect(
          resolved.$2.uri,
          httpHeaders: resolved.$2.headers,
          atmos: resolved.$2.atmos,
          isLosslessOrHiRes: resolved.$2.isLosslessOrHiRes,
          isWifi: resolved.$2.isWifi,
          sourceBits: resolved.$2.sourceBits,
          sourceRate: resolved.$2.sourceRate,
          // Complete loading and establish the resume point before deciding
          // to play. Pause may arrive while the native open is awaiting I/O.
          autoPlay: false,
          initialPosition: initialPosition,
        );
      }

      if (!alive()) return;

      if (result is EngineFailure) {
        isResolving.add(false);
        _needsReload = true;
        if (!_playRequested) return complete();
        final errorType = _errorHandler.categorizeError(result.error);
        _handlePlayerError(
          errorType,
          result.error.toString(),
          resolvedTrack,
          result.error,
        );
        return complete();
      }

      if (canUsePreloaded &&
          initialPosition != null &&
          initialPosition > Duration.zero) {
        await engine.seek(initialPosition);
      }

      if (!alive()) return;
      if (_playRequested && (!canUsePreloaded || !engine.playing)) {
        await engine.play();
      } else if (!_playRequested) {
        await engine.pause();
      }

      if (!alive()) return;
      isResolving.add(false);
      _errorHandler.clearError();
      _preResolveNextTrack();
      _checkRelatedSongs();
      complete();
    } on TimeoutException catch (e) {
      if (!alive()) return;
      isResolving.add(false);
      _needsReload = true;
      if (!_playRequested) return complete();
      _handlePlayerError(
        PlayerErrorType.networkDropped,
        'Network timeout',
        resolvedTrack,
        e,
      );
      complete();
    } catch (e, stack) {
      if (!alive()) return;
      isResolving.add(false);
      _needsReload = true;
      if (!_playRequested) return complete();
      log('Play failed: ${track.title}: $e',
          name: 'BloomeeMusicPlayer', stackTrace: stack);
      final errorType = _errorHandler.categorizeError(e);
      _handlePlayerError(errorType, e.toString(), resolvedTrack, e);
      complete();
    }
  }

  /// Resolves [track]; if its source is gone, plays a matching track from
  /// another resolver instead (Smart Replace) and swaps it into the queue,
  /// and into the playlists when the match is near-certain, so the search
  /// happens once per dead track. Used for playback and preload alike.
  Future<(Track, ResolvedMediaSource)> _resolveWithFallback(Track track) async {
    try {
      return (track, await _resolver.resolve(track));
    } catch (error, stack) {
      if (!await _shouldAutoReplace(track, error)) rethrow;
      for (final candidate in await _replacements.findAutoReplacements(track)) {
        try {
          final source = await _resolver.resolve(candidate.track);
          _adoptReplacement(track, candidate);
          return (candidate.track, source);
        } catch (e) {
          log('Replacement ${candidate.track.id} unplayable: $e',
              name: 'BloomeeMusicPlayer');
        }
      }
      _replacements.forget(track.id);
      Error.throwWithStackTrace(error, stack);
    }
  }

  /// Network failures are left to the retry logic: a search would fail the
  /// same way, and the track itself is fine.
  Future<bool> _shouldAutoReplace(Track track, Object error) async {
    if (_isDisposed || isLocalMediaId(track.id)) return false;
    if (_errorHandler.categorizeError(error) ==
        PlayerErrorType.networkDropped) {
      return false;
    }
    final enabled = await SettingsDAO(DBProvider.db)
        .getSettingBool(SettingKeys.autoResolveUnavailableTracks);
    return enabled != false;
  }

  void _adoptReplacement(
      Track original, SmartTrackReplacementCandidate candidate) {
    if (_isDisposed) return;
    final replacement = candidate.track;
    // A preload of [original] carries on as the preload of [replacement];
    // without this the queue change would restart it.
    if (_preloadTargetId == original.id) _preloadTargetId = replacement.id;
    _queueManager.replaceTrack(original.id, replacement);
    final persist = candidate.confidence >=
        SmartTrackReplacementService.persistMinConfidence;
    if (persist) {
      unawaited(_replacements
          .applyReplacement(original: original, replacement: replacement)
          .then<void>((_) {}, onError: (Object e) {
        log('Saving replacement failed: $e', name: 'BloomeeMusicPlayer');
      }));
    }
    SnackbarService.showMessage(
      persist
          ? 'Replaced unavailable "${original.title}" with a copy from '
              '${candidate.pluginName}.'
          : 'Playing "${original.title}" from ${candidate.pluginName}.',
      duration: const Duration(seconds: 3),
    );
  }

  // ─── Preload ───────────────────────────────────────────────────────────────

  bool get _isLoadingTrack => !(_playCompleter?.isCompleted ?? true);

  /// Re-preloads when a queue edit or loop change altered the next track.
  /// Never while a track is loading: it would compete for the same plugin.
  void _refreshPreloadIfStale() {
    if (_isDisposed || _isLoadingTrack || engine.state == EngineState.idle) {
      return;
    }
    final nextId = _queueManager.peekNext(loopMode: loopMode.value)?.id;
    if (nextId != _preloadTargetId) _preResolveNextTrack();
  }

  void _preResolveNextTrack({bool allowCellularPreload = false}) {
    if (engine.suspendsPreload) return;
    final next = _queueManager.peekNext(loopMode: loopMode.value);
    _preResolveOp?.cancel();
    if (engine.hasAlbumNext) unawaited(engine.cancelAlbumNext());
    _clearPreloadedMarker();
    if (next == null) {
      _deferredPreloadForTrackId = null;
      _clearPreloadedMarker();
      engine.clearPreload(); // ignore: discarded_futures
      return;
    }

    final currentTrack = _queueManager.currentTrack;
    if (_isMobileData &&
        !allowCellularPreload &&
        !isLocalMediaId(next.id) &&
        currentTrack != null &&
        CellularPreloadPolicy.shouldDeferPreload(
          isMobileData: true,
          isNextOfflineOrLocal: false,
          position: engine.position,
          duration: engine.duration,
          crossfadeDuration: engine.crossfadeDuration,
        )) {
      _deferredPreloadForTrackId = currentTrack.id;
      engine.clearPreload(); // ignore: discarded_futures
      final checkSeq = ++_preloadCheckSeq;
      final currentId = currentTrack.id;
      final nextId = next.id;
      unawaited(_resolver.isTrackOfflineOrLocal(nextId).then((offline) {
        if (!offline ||
            _isDisposed ||
            checkSeq != _preloadCheckSeq ||
            _isLoadingTrack ||
            engine.suspendsPreload ||
            _queueManager.currentTrack?.id != currentId ||
            _queueManager.peekNext(loopMode: loopMode.value)?.id != nextId) {
          return;
        }
        _deferredPreloadForTrackId = null;
        _preResolveNextTrack(allowCellularPreload: true);
      }));
      return;
    }

    _deferredPreloadForTrackId = null;
    _preloadTargetId = next.id;

    final op = CancelableOperation.fromFuture(_resolveWithFallback(next));
    _preResolveOp = op;
    op.value.then((resolved) async {
      // [track] is a replacement if [next] was unavailable; the queue
      // already holds it in [next]'s place.
      final (track, source) = resolved;
      if (_isDisposed || op.isCanceled || !identical(_preResolveOp, op)) return;
      if (!source.safeToPreload) {
        _standbySource = source;
        await engine.clearPreload();
        return;
      }
      if (_queueManager.peekNext(loopMode: loopMode.value)?.id != track.id) {
        _clearPreloadedMarker();
        engine.clearPreload(); // ignore: discarded_futures
        return;
      }
      final album = shouldSuppressCrossfadeForAlbum(
          autoGapless: engine.autoGapless,
          shuffleEnabled: _queueManager.shuffleMode.value,
          current: currentTrack,
          next: track);
      final queued = album &&
          await engine.queueAlbumNext(source.uri,
              headers: source.headers,
              bits: source.sourceBits,
              rate: source.sourceRate);
      if (_isDisposed || !identical(_preResolveOp, op)) return;
      final ok = queued ||
          await engine.preloadNext(
            source.uri,
            httpHeaders: source.headers,
            isLosslessOrHiRes: source.isLosslessOrHiRes,
            isWifi: source.isWifi,
            sourceBits: source.sourceBits,
            sourceRate: source.sourceRate,
          );
      if (!_isDisposed && ok && identical(_preResolveOp, op)) {
        _standbySource = source;
        _preloadedTrackId = track.id;
        _preloadedTrackOffline = source.isOffline;
      }
    }).catchError((Object _) {
      if (!identical(_preResolveOp, op)) return;
      _clearPreloadedMarker();
      engine.clearPreload(); // ignore: discarded_futures
    });
  }

  // ─── Completion / Auto-Next ────────────────────────────────────────────────

  void _onTrackCompleted() {
    if (!_playRequested ||
        _isDisposed ||
        loopMode.value == LoopMode.one ||
        _isAdvancing) return;
    final intent = _intent;
    _isAdvancing = true;
    Future.microtask(() async {
      try {
        if (_isDisposed || !_playRequested || intent != _intent) return;
        final completedTrack = _queueManager.currentTrack;
        if (completedTrack != null &&
            _healthTrackId == completedTrack.id &&
            !_currentTrackHealthRecorded &&
            !_currentTrackHadNetworkError) {
          final trackDuration = engine.duration > Duration.zero
              ? engine.duration
              : (completedTrack.durationMs != null &&
                      completedTrack.durationMs! > BigInt.zero
                  ? Duration(milliseconds: completedTrack.durationMs!.toInt())
                  : null);
          if (_healthyPlay.qualifiesOnCompletion(
            trackDuration: trackDuration,
          )) {
            _currentTrackHealthRecorded = true;
            _resolver.recordHealthyPlay(route: _networkRoute);
          }
        }
        final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
        if (advanced) {
          final next = _queueManager.currentTrack;
          if (next != null) await _enqueuePlayTrack(next, doPlay: true);
        } else {
          _playRequested = false;
          _retryPosition = Duration.zero;
          await engine.stop();
        }
      } finally {
        _isAdvancing = false;
      }
    });
  }

  Future<void> _retryCurrentTrack() async {
    final track = _queueManager.currentTrack;
    if (track == null || !_playRequested || _isDisposed) return;
    _errorHandler.clearError();
    await _enqueuePlayTrack(track,
        doPlay: true, initialPosition: _retryPosition);
  }

  // ─── Related Songs ────────────────────────────────────────────────────────

  // bool guard is correct in Dart's single-threaded cooperative model:
  // no two microtasks can read this field simultaneously. The try/finally
  // guarantees it resets even on exception.
  bool _checkingRelated = false;

  Future<void> _checkRelatedSongs() async {
    if (_checkingRelated) return;
    _checkingRelated = true;
    try {
      final track = _queueManager.currentTrack;
      if (track == null) return;
      await _relatedSongsManager.checkForRelatedSongs(
        currentMedia: track,
        remaining: () => _queueManager.remaining,
        loopMode: loopMode.value,
      );
    } finally {
      _checkingRelated = false;
    }
  }

  Future<void> check4RelatedSongs() => _checkRelatedSongs();

  // ─── Player Health ─────────────────────────────────────────────────────────

  bool get isPlayerHealthy {
    if (_isDisposed) return false;
    if (fromPlaylist.isClosed ||
        isOffline.isClosed ||
        loopMode.isClosed ||
        isResolving.isClosed ||
        usbBitPerfectStatus.isClosed) return false;
    try {
      final _ = engine.state;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Rebuilds the engine and subscriptions when the OS has killed the
  /// underlying audio service (e.g. memory pressure, OEM task killers).
  Future<void> revive() async {
    if (!_isDisposed && isPlayerHealthy) return;
    log('Reviving BloomeeMusicPlayer...', name: 'BloomeeMusicPlayer');

    // Save position before engine teardown (M-12).
    try {
      _savedPositionForRevive = engine.position;
    } catch (_) {}

    if (fromPlaylist.isClosed)
      fromPlaylist = BehaviorSubject<bool>.seeded(false);
    if (isOffline.isClosed) isOffline = BehaviorSubject<bool>.seeded(false);
    if (loopMode.isClosed)
      loopMode = BehaviorSubject<LoopMode>.seeded(LoopMode.off);
    if (isResolving.isClosed) isResolving = BehaviorSubject<bool>.seeded(false);
    if (usbBitPerfectStatus.isClosed) {
      usbBitPerfectStatus = BehaviorSubject<UsbBitPerfectStatus>.seeded(
        UsbBitPerfectStatus.unsupported,
      );
    }

    _shouldResumeAfterInterruption = false;

    _initEngine();
    _initModules();
    _initSubscriptions();
    _setupInterruptionListeners();
    _restoreEngineSettings();
    _isDisposed = false;

    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.idle,
      playing: false,
    ));

    // M-12: reload last track at saved position (paused, no auto-play).
    final track = _queueManager.currentTrack;
    if (track != null) {
      Future.delayed(const Duration(milliseconds: 200), () async {
        if (!_isDisposed) {
          await _enqueuePlayTrack(track,
              doPlay: false, initialPosition: _savedPositionForRevive);
        }
      });
    }
  }

  void syncPublicState() {
    if (_isDisposed) return;
    queue.add(_queueManager.tracks.map(trackToMediaItem).toList());
    final current = _queueManager.currentTrack;
    if (current != null) _updateCurrentTrack(current);
    _broadcastPlaybackState(
      engine.state,
      engine.playing,
      engine.position,
      engine.buffered,
      engine.speed,
    );
  }

  /// Swaps [original] for [replacement] in the queue in place. If
  /// [original] is the current track it is reloaded as [replacement] at the
  /// same position; a dead current track (not loaded) starts afresh.
  Future<void> replaceTrackInQueue(Track replacement, {Track? original}) async {
    if (_isDisposed) return;
    final oldId = original?.id ?? replacement.id;
    final wasCurrent = _queueManager.currentTrack?.id == oldId;
    if (!_queueManager.replaceTrack(oldId, replacement)) return;
    if (!wasCurrent) return;
    if (oldId == replacement.id) {
      _updateCurrentTrack(replacement); // metadata refresh
      return;
    }
    final loaded = engine.state == EngineState.ready ||
        engine.state == EngineState.buffering;
    if (!loaded && !_playRequested) {
      _updateCurrentTrack(replacement); // loads when the user presses play
      return;
    }
    await _enqueuePlayTrack(
      replacement,
      doPlay: _playRequested,
      initialPosition: loaded ? engine.position : null,
    );
  }

  // ─── Queue Operations ─────────────────────────────────────────────────────

  @override
  Future<void> playMediaItem(MediaItem mi,
      {bool doPlay = true, Duration? initialPosition}) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _enqueuePlayTrack(mediaItemToTrack(mi),
        doPlay: doPlay, initialPosition: initialPosition);
  }

  @override
  Future<void> skipToNext() async {
    _recordPotentialSkip();
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _internalSkipToNext();
  }

  /// Unlimited discovery swipe: plays the next track immediately when buffered,
  /// prefetches cross-app charts/sections/radio tracks whenever `<= 3` remain,
  /// and fetches on demand if the listener reaches the end of any queue.
  Future<void> skipToNextDiscovery() async {
    _recordPotentialSkip();
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    if (_queueManager.remaining <= 3) {
      final track = _queueManager.currentTrack;
      if (track != null) {
        if (_queueManager.remaining == 0) {
          await _relatedSongsManager.checkForRelatedSongs(
            currentMedia: track,
            remaining: () => _queueManager.remaining,
            loopMode: loopMode.value,
            forceDiscovery: true,
          );
        } else {
          _relatedSongsManager
              .checkForRelatedSongs(
                currentMedia: track,
                remaining: () => _queueManager.remaining,
                loopMode: loopMode.value,
                forceDiscovery: true,
              )
              .ignore();
        }
      }
    }
    await _internalSkipToNext();
  }

  void _recordPotentialSkip() {
    final track = _queueManager.currentTrack;
    if (track == null || !engine.playing) return;
    final pos = engine.position;
    final totalMs = track.durationMs?.toInt() ?? 0;
    final nearEnd = totalMs > 0 && pos.inMilliseconds >= totalMs - 8000;
    if (pos.inSeconds >= 1 && pos.inSeconds < 12 && !nearEnd) {
      SkipFeedbackStore.recordSkip(track).ignore();
    }
  }

  Future<void> _internalSkipToNext() async {
    _isAdvancing = true;
    try {
      final advanced = _queueManager.advanceToNext(loopMode: loopMode.value);
      if (advanced) {
        final next = _queueManager.currentTrack;
        if (next != null) await _enqueuePlayTrack(next, doPlay: true);
      } else {
        _playRequested = false;
        ++_intent;
        _retryPosition = Duration.zero;
        _playCompleter?.operation.cancel();
        _playCompleter = null;
        _currentResolveOp?.cancel();
        await engine.stop();
      }
    } finally {
      _isAdvancing = false;
    }
  }

  @override
  Future<void> skipToPrevious() async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    await _internalSkipToPrevious();
  }

  Future<void> _internalSkipToPrevious() async {
    _isAdvancing = true;
    try {
      final advanced =
          _queueManager.advanceToPrevious(loopMode: loopMode.value);
      if (advanced) {
        final prev = _queueManager.currentTrack;
        if (prev != null) await _enqueuePlayTrack(prev, doPlay: true);
      } else {
        _playRequested = false;
        ++_intent;
        _retryPosition = Duration.zero;
        _playCompleter?.operation.cancel();
        _playCompleter = null;
        await engine.stop();
      }
    } finally {
      _isAdvancing = false;
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _isAdvancing = true;
    try {
      _queueManager.jumpTo(index);
      final track = _queueManager.currentTrack;
      if (track != null) await _enqueuePlayTrack(track, doPlay: true);
    } finally {
      _isAdvancing = false;
    }
  }

  Future<void> loadPlaylist(
    Playlist playlist, {
    int idx = 0,
    bool doPlay = false,
    bool shuffling = false,
  }) async {
    _errorHandler.resetCircuitBreaker();
    _shouldResumeAfterInterruption = false;
    _isAdvancing = true;
    try {
      fromPlaylist.add(true);
      _relatedSongsManager.clearRelatedSongs();
      _clearPreloadedMarker();

      final trackToPlay = (idx >= 0 && idx < playlist.tracks.length)
          ? playlist.tracks[idx]
          : null;

      final sanitized = playlist.tracks
          .where((t) => t.id.trim().isNotEmpty && t.title.trim().isNotEmpty)
          .toList();

      if (sanitized.isEmpty) {
        SnackbarService.showMessage('This section has no playable tracks.',
            duration: const Duration(seconds: 2));
        return;
      }

      int newIdx = 0;
      if (trackToPlay != null) {
        final pos = sanitized.indexWhere((t) => t.id == trackToPlay.id);
        newIdx = pos != -1 ? pos : 0;
      }

      _queueManager.loadTracks(sanitized,
          title: playlist.title, index: newIdx, shuffle: shuffling);

      if (doPlay || shuffling) {
        final track = _queueManager.currentTrack;
        if (track != null) await _enqueuePlayTrack(track, doPlay: true);
      }
    } finally {
      _isAdvancing = false;
    }
  }

  /// Whether the queue is currently playing from the playlist [title].
  bool isQueueFromPlaylist(String title) {
    final current = _queueManager.currentTrack;
    return current != null && _queueManager.queueTitle.value == title;
  }

  /// The library's play button for a playlist: "locked" to that playlist.
  ///
  /// * The playlist is already the queue (its song is current and all of its
  ///   songs are queued): resume. Never reloads or restarts.
  /// * Its song is current but the queue has drifted (songs removed, queue
  ///   cleared, playlist edited since): rebuild the queue from the playlist
  ///   around the current song, then resume it without restarting.
  /// * Anything else (empty queue, another playlist, single songs): replace
  ///   the queue with the playlist and play it from the start.
  Future<void> playOrResumePlaylist(Playlist playlist) async {
    final current = _queueManager.currentTrack;
    switch (decidePlaylistPlay(
      queueTitle: _queueManager.queueTitle.value,
      currentTrackId: current?.id,
      queuedTrackIds: _queueManager.tracks.map((t) => t.id),
      playlist: playlist,
    )) {
      case PlaylistPlayAction.resume:
        await play();
      case PlaylistPlayAction.resyncAndResume:
        final idx = playlist.tracks.indexWhere((t) => t.id == current!.id);
        // doPlay: false keeps the engine on the current song; only the queue
        // around it is rebuilt.
        await loadPlaylist(playlist, idx: idx, doPlay: false);
        await play();
      case PlaylistPlayAction.load:
        await loadPlaylist(playlist, doPlay: true);
    }
  }

  @visibleForTesting
  static PlaylistPlayAction decidePlaylistPlay({
    required String queueTitle,
    required String? currentTrackId,
    required Iterable<String> queuedTrackIds,
    required Playlist playlist,
  }) {
    if (playlist.tracks.isEmpty) return PlaylistPlayAction.load;
    final playlistIds = {for (final t in playlist.tracks) t.id};
    final ownsCurrent = queueTitle == playlist.title &&
        currentTrackId != null &&
        playlistIds.contains(currentTrackId);
    if (!ownsCurrent) return PlaylistPlayAction.load;
    return queuedTrackIds.toSet().containsAll(playlistIds)
        ? PlaylistPlayAction.resume
        : PlaylistPlayAction.resyncAndResume;
  }

  @visibleForTesting
  static bool canStartCrossfadeForQueue({
    required bool playRequested,
    required bool isLoadingTrack,
    required bool canActivateNext,
    required bool autoGapless,
    required bool shuffleEnabled,
    required Track? current,
    required Track? next,
  }) =>
      playRequested &&
      !isLoadingTrack &&
      canActivateNext &&
      !shouldSuppressCrossfadeForAlbum(
        autoGapless: autoGapless,
        shuffleEnabled: shuffleEnabled,
        current: current,
        next: next,
      );

  @visibleForTesting
  static bool canCrossfadeTransition({
    required bool autoGapless,
    required bool shuffleEnabled,
    required Track? current,
    required Track? next,
    required bool hasFadeSource,
    required Duration crossfadeDuration,
    required bool playRequested,
  }) =>
      hasFadeSource &&
      crossfadeDuration > Duration.zero &&
      playRequested &&
      !shouldSuppressCrossfadeForAlbum(
        autoGapless: autoGapless,
        shuffleEnabled: shuffleEnabled,
        current: current,
        next: next,
      );

  /// "Add to queue" for a whole playlist.
  ///
  /// With nothing queued, the playlist becomes the queue (not started), so
  /// its play button then resumes it instead of loading it again. Otherwise
  /// its songs are appended in one step, skipping ones already queued.
  Future<void> addPlaylistToQueue(Playlist playlist) async {
    if (playlist.tracks.isEmpty) return;
    if (_queueManager.tracks.isEmpty) {
      await loadPlaylist(playlist, doPlay: false);
    } else {
      _queueManager.addTracks(playlist.tracks);
    }
  }

  @override
  Future<void> addQueueItem(MediaItem mi) async =>
      _queueManager.addTrack(mediaItemToTrack(mi));

  /// "Add to queue". Returns false if [track] is current or already upcoming.
  Future<bool> addQueueTrack(Track track) async =>
      _queueManager.addTrack(track);

  @override
  Future<void> addQueueItems(List<MediaItem> items) async =>
      _queueManager.addTracks(items.map(mediaItemToTrack));

  Future<void> updateQueueTracks(List<Track> tracks,
      {bool doPlay = false, int startIndex = 0, String? title}) async {
    _queueManager.loadTracks(tracks,
        index: startIndex, title: title ?? 'Queue');
    if (doPlay) {
      final t = _queueManager.currentTrack;
      if (t != null) await _enqueuePlayTrack(t, doPlay: true);
    }
  }

  /// "Play next". Returns false if [track] is the current track.
  Future<bool> addPlayNextTrack(Track track) async =>
      _queueManager.addPlayNext(track);

  @override
  Future<void> insertQueueItem(int index, MediaItem mi) async =>
      _queueManager.insertTrack(index, mediaItemToTrack(mi));

  /// The current track cannot be removed; skip it instead.
  @override
  Future<void> removeQueueItemAt(int index) async =>
      _queueManager.removeTrackAt(index);

  Future<void> moveQueueItem(int oldIndex, int newIndex) async =>
      _queueManager.moveTrack(oldIndex, newIndex);

  void clearQueue() {
    _clearPreloadedMarker();
    _queueManager.clearQueue();
  }

  @override
  Future<void> updateQueue(List<MediaItem> newQueue) =>
      updateQueueTracks(newQueue.map(mediaItemToTrack).toList());

  void setRecentlyPlayedThresholdSeconds(int s) =>
      _recentlyPlayedTracker.setThresholdSeconds(s);

  void setRecentlyPlayedPercentThreshold(double p) =>
      _recentlyPlayedTracker.setPercentThreshold(p);

  // ─── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  Future<void> onTaskRemoved() async {
    // Always persist queue before the OS kills us — this is our last chance.
    await _queueManager.persistQueueState();
    // Keep playing in background — only stop if nothing is active.
    if (!engine.playing && !_playRequested) {
      await stop();
      await _cleanup();
    }
    return super.onTaskRemoved();
  }

  @override
  Future<void> onNotificationDeleted() async {
    await stop();
    return super.onNotificationDeleted();
  }

  Future<void> _cleanup() async {
    if (_isDisposed) return;
    _isDisposed = true;
    _usbFormatTimer?.cancel();

    _playCompleter?.operation.cancel();
    _playCompleter = null;
    _preResolveOp?.cancel();
    _currentResolveOp?.cancel();

    _relatedSongTimer?.cancel();
    _relatedSongTimer = null;

    await Future.wait([
      _usbFormatSub?.cancel() ?? Future.value(),
      _networkSub?.cancel() ?? Future.value(),
      _engineStateSub?.cancel() ?? Future.value(),
      _completionSub?.cancel() ?? Future.value(),
      _errorSub?.cancel() ?? Future.value(),
      _queueSyncSub?.cancel() ?? Future.value(),
      _positionSuccessSub?.cancel() ?? Future.value(),
      _audioInterruptionSub?.cancel() ?? Future.value(),
      _audioNoisySub?.cancel() ?? Future.value(),
    ]);

    _errorHandler.dispose();
    _queueManager.dispose();
    _relatedSongsManager.dispose();
    await _recentlyPlayedTracker.dispose();
    if (Platform.isAndroid) {
      AndroidSpatial.setUsbBitPerfectChangedListener(null);
    }

    DiscordService.clearPresence();
    try {
      await engine.dispose();
    } catch (_) {}
    await _deactivateAudioSession();

    fromPlaylist.add(false);
    isOffline.add(false);
    loopMode.add(LoopMode.off);
    if (!usbBitPerfectStatus.isClosed) {
      await usbBitPerfectStatus.close();
    }

    await super.stop();
  }
}
