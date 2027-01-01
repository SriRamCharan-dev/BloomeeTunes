import 'dart:async';
import 'dart:developer';
import 'dart:io' show Platform;
import 'android_spatial.dart';
import 'eq_dynamics.dart';
import 'source_audio_info.dart';
import 'spatial_audio.dart';
import 'stream_quality_selector.dart';
import 'playback_watchdog.dart';

import 'package:media_kit/media_kit.dart';
import 'package:rxdart/rxdart.dart';

enum EngineState { idle, loading, buffering, ready, completed, error }

enum LoopMode { off, one, all }

enum ReplayGainMode {
  off('off', 'Off'),
  track('track', 'Track'),
  album('album', 'Album');

  final String key;
  final String label;
  const ReplayGainMode(this.key, this.label);

  static ReplayGainMode fromStored(String? value) {
    final normalized = value?.trim().toLowerCase();
    for (final mode in values) {
      if (mode.key == normalized) return mode;
    }
    return ReplayGainMode.off;
  }
}

/// Fallback gain applied to tracks lacking ReplayGain tags when normalization
/// is active (`Track` or `Album`).
enum ReplayGainFallbackLevel {
  off('off', 'Off (0 dB)', 0),
  balanced('balanced', 'Balanced (-3 dB)', -3),
  quiet('quiet', 'Quiet (-6 dB)', -6);

  final String key;
  final String label;
  final int db;
  const ReplayGainFallbackLevel(this.key, this.label, this.db);

  static ReplayGainFallbackLevel fromStored(String? value) {
    final normalized = value?.trim().toLowerCase();
    for (final level in values) {
      if (level.key == normalized) return level;
    }
    return ReplayGainFallbackLevel.off;
  }
}

enum AndroidAudioOutput {
  audioTrack('audiotrack', 'AudioTrack', 'audiotrack,opensles'),
  openSles('opensles', 'OpenSL ES', 'opensles');

  final String key;
  final String label;
  final String mpvValue;
  const AndroidAudioOutput(this.key, this.label, this.mpvValue);

  static AndroidAudioOutput fromStored(String? value) {
    final normalized = value?.trim().toLowerCase();
    for (final backend in values) {
      if (backend.key == normalized) return backend;
    }
    return AndroidAudioOutput.audioTrack;
  }
}

sealed class EngineResult {}

class EngineSuccess extends EngineResult {}

class EngineFailure extends EngineResult {
  final Object error;
  EngineFailure(this.error);
}

class EngineCanceled extends EngineResult {}

class EqualizerBand {
  final double centerFrequency;
  double gain;
  EqualizerBand(this.centerFrequency, {this.gain = 0.0});
}

/// FIX M-07: Replaced the 20-step await loop with a Timer.periodic that fires
/// at ~30fps and calls setVolume fire-and-forget. This eliminates 20 sequential
/// platform-channel round-trips and removes jitter from event-loop pressure.
class VolumeFader {
  bool _cancelled = false;
  Timer? _timer;

  Future<void> fade(
      Player player, double startVol, double endVol, Duration duration) async {
    cancel();
    _cancelled = false;
    if (duration <= Duration.zero) {
      await player.setVolume(endVol.clamp(0.0, 100.0));
      return;
    }

    final startMs = DateTime.now().millisecondsSinceEpoch;
    final endMs = startMs + duration.inMilliseconds;

    _timer = Timer.periodic(const Duration(milliseconds: 33), (t) {
      if (_cancelled) {
        t.cancel();
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final frac = ((now - startMs) / (endMs - startMs)).clamp(0.0, 1.0);
      final vol = startVol + (endVol - startVol) * frac;
      // Fire and forget — do NOT await. Awaiting here would back-pressure the timer.
      player.setVolume(vol.clamp(0.0, 100.0));
      if (frac >= 1.0) t.cancel();
    });
  }

  void cancel() {
    _cancelled = true;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => cancel();
}

bool shouldBypassAudioProcessing({
  required SpatialMode spatialMode,
  required bool playerInPassthrough,
  required bool usbBitPerfectActive,
}) =>
    spatialMode == SpatialMode.hdmi ||
    playerInPassthrough ||
    usbBitPerfectActive;

class PlayerEngine {
  static const double _eqMinGainDb = -15.0;
  static const double _eqMaxGainDb = 15.0;

  late final Player _playerA;
  late final Player _playerB;
  bool _aIsActive = true;
  bool _disposed = false;

  Player get _active => _aIsActive ? _playerA : _playerB;
  Player get _standby => _aIsActive ? _playerB : _playerA;

  late final BehaviorSubject<Player> _activePlayerSubject;

  Duration _crossfadeDuration = Duration.zero;
  Duration get crossfadeDuration =>
      bypassMixer ? Duration.zero : _crossfadeDuration;
  set crossfadeDuration(Duration value) => _crossfadeDuration = value;
  SpatialMode spatialMode = SpatialMode.off;
  int headRadius = 88;
  ReplayGainMode _replayGainMode = ReplayGainMode.off;
  ReplayGainFallbackLevel _replayGainFallback = ReplayGainFallbackLevel.off;
  AndroidAudioOutput _androidAudioOutput = AndroidAudioOutput.audioTrack;
  bool _usbBitPerfectActive = false;
  final bool _useFilterLimiter;
  bool _filterLimiterUnavailable = false;
  bool _floatFormatUnavailable = false;
  Future<void>? _pendingEqFallback;
  final _passthrough = <Player>{};
  final _multichannel = <Player>{};
  final Map<Player, ({int? bits, int? rate})> _playerSourceHints = {};
  final Map<Player, int> _appliedSpatialRate = {};
  final Map<Player, double> _lastAppliedPreampDb = {};
  bool get usbBitPerfectActive => _usbBitPerfectActive;
  bool get bypassMixer => shouldBypassAudioProcessing(
        spatialMode: spatialMode,
        playerInPassthrough: _passthrough.contains(_active),
        usbBitPerfectActive: _usbBitPerfectActive,
      );
  bool _bypassesProcessing(Player player) =>
      _passthrough.contains(player) || _usbBitPerfectActive;
  ReplayGainMode get replayGainMode => _replayGainMode;
  ReplayGainFallbackLevel get replayGainFallback => _replayGainFallback;
  AndroidAudioOutput get androidAudioOutput => _androidAudioOutput;
  bool get usesFilterLimiter => _useFilterLimiter && !_filterLimiterUnavailable;
  double get eqPreampDb =>
      (_eqEnabled && !_usbBitPerfectActive) ? computeAutoPreampDb(_eqBandGains()) : 0.0;

  List<double> _eqBandGains() =>
      _eqBands.map((b) => b.gain).toList(growable: false);

  bool _usingFilterPreampFor(Player player) =>
      usesFilterLimiter && !_bypassesProcessing(player);

  double _preampDbFor(Player player) =>
      (_eqEnabled && !_usingFilterPreampFor(player) && !_bypassesProcessing(player))
          ? computeAutoPreampDb(_eqBandGains())
          : 0.0;

  double _effectiveVolumeFor(Player player, double userVol) {
    final clamped = userVol.clamp(0.0, 1.0);
    return (clamped * 100.0 * preampVolumeMultiplier(_preampDbFor(player)))
        .clamp(0.0, 100.0);
  }

  Future<void> _setNativeVolume(Player player, double userVol) async {
    final preampDb = _preampDbFor(player);
    final target = (userVol.clamp(0.0, 1.0) *
            100.0 *
            preampVolumeMultiplier(preampDb))
        .clamp(0.0, 100.0);
    final previous = _lastAppliedPreampDb[player];
    // Keep any prior non-zero marker until a restore to 0 dB completes so a
    // stale attenuated volume echo from libmpv cannot drag the UI slider down.
    if (preampDb != 0.0) {
      _lastAppliedPreampDb[player] = preampDb;
    }
    try {
      await player.setVolume(target);
      _lastAppliedPreampDb[player] = preampDb;
    } catch (_) {
      if (previous == null) {
        _lastAppliedPreampDb.remove(player);
      } else {
        _lastAppliedPreampDb[player] = previous;
      }
      rethrow;
    }
  }

  Future<String> _readPropertySafe(NativePlayer native, String key) async {
    try {
      return await native.getProperty(key);
    } catch (_) {
      return '';
    }
  }

  /// Snapshot of libmpv's output, before any OS or receiver processing.
  Future<String> outputInfo() async {
    final native = _active.platform;
    if (_disposed || !_hasMedia || native is! NativePlayer) {
      return 'No active output';
    }
    final gen = _generation;
    try {
      final fields = await Future.wait([
        for (final key in ['format', 'samplerate', 'channels'])
          _readPropertySafe(native, 'audio-out-params/$key'),
        _readPropertySafe(native, 'current-ao'),
      ]);
      if (_disposed ||
          gen != _generation ||
          fields.take(3).any((v) => v.isEmpty)) {
        return 'Output unavailable';
      }
      final [format, rate, channels, ao] = fields;
      final suffix = ao.trim().isNotEmpty ? ' (${ao.trim()})' : '';
      return '$format / $rate Hz / $channels$suffix';
    } catch (_) {
      return 'Output unavailable';
    }
  }

  /// Reads pre-mixer codec, bitrate, sample rate, decoder format, channels,
  /// and active audio output backend directly from libmpv.
  Future<SourceAudioInfo?> refreshSourceInfo() async {
    final player = _active;
    final native = player.platform;
    if (_disposed || !_hasMedia || native is! NativePlayer) {
      if (!_disposed && _sourceInfoSubject.value != null) {
        _sourceInfoSubject.add(null);
      }
      return null;
    }
    final gen = _generation;
    try {
      final fields = await Future.wait([
        _readPropertySafe(native, 'audio-codec-name'),
        _readPropertySafe(native, 'audio-bitrate'),
        _readPropertySafe(native, 'audio-params/samplerate'),
        _readPropertySafe(native, 'audio-params/format'),
        _readPropertySafe(native, 'audio-params/channels'),
        _readPropertySafe(native, 'current-ao'),
      ]);
      if (_disposed || gen != _generation || !identical(player, _active)) {
        return _sourceInfoSubject.value;
      }
      final [codec, bitrate, sampleRate, format, channels, ao] = fields;
      final hint = _playerSourceHints[player];
      final info = SourceAudioInfo.parse(
        codec: codec,
        bitrate: bitrate,
        sampleRate: sampleRate,
        format: format,
        channels: channels,
        explicitBits: hint?.bits,
        audioOutput: ao,
      );
      if (info != _sourceInfoSubject.value) {
        _sourceInfoSubject.add(info);
      }
      final nativeRate = info?.sampleRate;
      if (nativeRate != null &&
          !_usbBitPerfectActive &&
          (spatialMode == SpatialMode.headphones ||
              spatialMode == SpatialMode.surround) &&
          _appliedSpatialRate[player] != nativeRate) {
        await _applyEqualizerToPlayer(player, sampleRateOverride: nativeRate);
      }
      return info;
    } catch (_) {
      return _sourceInfoSubject.value;
    }
  }

  void _clearSourceInfo() {
    _sourceInfoTimer?.cancel();
    _sourceInfoTimer = null;
    _sourceInfoDebounceTimer?.cancel();
    _sourceInfoDebounceTimer = null;
    if (!_disposed && _sourceInfoSubject.value != null) {
      _sourceInfoSubject.add(null);
    }
  }

  void _scheduleSourceInfoProbes() {
    _sourceInfoTimer?.cancel();
    _sourceInfoProbeIndex = 0;
    unawaited(refreshSourceInfo());
    _queueNextSourceInfoProbe();
  }

  void _queueNextSourceInfoProbe() {
    const delaysMs = [250, 700, 1600, 3200];
    if (_disposed || _sourceInfoProbeIndex >= delaysMs.length) return;
    final delay = Duration(milliseconds: delaysMs[_sourceInfoProbeIndex++]);
    _sourceInfoTimer = Timer(delay, () {
      if (_disposed || !_hasMedia) return;
      unawaited(refreshSourceInfo());
      _queueNextSourceInfoProbe();
    });
  }

  void _scheduleSourceInfoRefreshDebounced() {
    if (_disposed || !_hasMedia) return;
    _sourceInfoDebounceTimer?.cancel();
    _sourceInfoDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (_disposed || !_hasMedia) return;
      unawaited(refreshSourceInfo());
    });
  }

  Future<void> setSpatialMode(SpatialMode mode, int radius) async {
    spatialMode = mode;
    headRadius = radius.clamp(70, 110);
    await _nativeConfiguration;
    await _applyEqualizer();
  }

  final Map<Player, Future<void>> _replayGainChains = {};
  final Map<Player, int> _replayGainEpochs = {};
  final Map<Player, Future<void>> _eqChains = {};
  final Map<Player, int> _eqEpochs = {};
  Future<void>? _usbBitPerfectChain;
  int _usbBitPerfectEpoch = 0;

  int _nextReplayGainEpoch(Player player) =>
      _replayGainEpochs[player] = (_replayGainEpochs[player] ?? 0) + 1;

  int _nextEqEpoch(Player player) =>
      _eqEpochs[player] = (_eqEpochs[player] ?? 0) + 1;

  void _cancelFadeTimers() {
    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeCleanupTimer = null;
    _fadeOutCleanupTimer?.cancel();
    _fadeOutCleanupTimer = null;
  }

  Future<void> setReplayGainMode(ReplayGainMode mode) async {
    if (_disposed) return;
    _replayGainMode = mode;
    await _nativeConfiguration;
    if (_disposed) return;
    await Future.wait([
      _applyReplayGain(_playerA),
      _applyReplayGain(_playerB),
    ]);
  }

  Future<void> setReplayGainFallback(ReplayGainFallbackLevel level) async {
    if (_disposed) return;
    _replayGainFallback = level;
    await _nativeConfiguration;
    if (_disposed) return;
    await Future.wait([
      _applyReplayGain(_playerA),
      _applyReplayGain(_playerB),
    ]);
  }

  Future<void> setAndroidAudioOutput(AndroidAudioOutput backend) async {
    _androidAudioOutput = backend;
    await _nativeConfiguration;
    if (!Platform.isAndroid || _disposed) return;
    await Future.wait([
      _applyAndroidAudioOutput(_playerA),
      _applyAndroidAudioOutput(_playerB),
    ]);
  }

  /// Engages or disengages DSP bypass when Android reports
  /// `MIXER_BEHAVIOR_BIT_PERFECT` active on a USB DAC. Preserves saved EQ,
  /// ReplayGain, crossfade, and Android audio backend preferences so
  /// disconnecting or disabling immediately restores them.
  Future<void> setUsbBitPerfectActive(bool active) {
    if (_disposed) return Future<void>.value();
    if (_usbBitPerfectActive == active) {
      return _usbBitPerfectChain ?? Future<void>.value();
    }
    _usbBitPerfectActive = active;
    final epoch = ++_usbBitPerfectEpoch;
    // Immediately invalidate any in-flight per-player ReplayGain/EQ calls so
    // resuming awaits cannot overwrite the newer bypass state or emit stale
    // preamp/volume updates.
    _nextReplayGainEpoch(_playerA);
    _nextReplayGainEpoch(_playerB);
    _nextEqEpoch(_playerA);
    _nextEqEpoch(_playerB);

    var cancelledTransition = false;
    if (active && _isTransitioning) {
      _cancelFadeTimers();
      _isTransitioning = false;
      _crossfadeTriggered = false;
      _switchingTrack = false;
      ++_generation;
      cancelledTransition = true;
    }

    final previous = _usbBitPerfectChain ?? Future<void>.value();
    bool isCurrent() => !_disposed && _usbBitPerfectEpoch == epoch;

    final next = previous.catchError((_) {}).then((_) async {
      if (!isCurrent()) return;
      await _nativeConfiguration;
      if (!isCurrent()) return;
      if (_usbBitPerfectActive && _isTransitioning) {
        _cancelFadeTimers();
        _isTransitioning = false;
        _crossfadeTriggered = false;
        _switchingTrack = false;
        ++_generation;
        cancelledTransition = true;
      }
      if (Platform.isAndroid) {
        if (_usbBitPerfectActive) {
          for (final player in [_playerA, _playerB]) {
            if (!isCurrent()) return;
            if (_passthrough.contains(player)) continue;
            final native = player.platform;
            if (native is! NativePlayer) continue;
            if (_multichannel.contains(player)) {
              try {
                await native.setProperty('audio-channels', 'auto-safe');
                _multichannel.remove(player);
              } catch (e) {
                log('Could not reset audio channels for USB bit-perfect: $e',
                    name: 'PlayerEngine');
              }
            }
            if (!isCurrent()) return;
            await _applyAndroidAudioOutput(player);
          }
        } else {
          await Future.wait([
            _applyAndroidAudioOutput(_playerA),
            _applyAndroidAudioOutput(_playerB),
          ]);
        }
      }
      if (!isCurrent()) return;
      await Future.wait([
        _applyReplayGain(_playerA),
        _applyReplayGain(_playerB),
      ]);
      if (!isCurrent()) return;
      await _applyEqualizer();
      if (!isCurrent()) return;
      if (_usbBitPerfectActive) {
        await clearPreload();
        if (cancelledTransition && isCurrent()) {
          await Future.wait([
            _setNativeVolume(_active, _userVolume).catchError((_) {}),
            _setNativeVolume(_standby, _userVolume).catchError((_) {}),
          ]);
        }
      }
    });
    _usbBitPerfectChain = next;
    return next.whenComplete(() {
      if (identical(_usbBitPerfectChain, next)) {
        _usbBitPerfectChain = null;
      }
    });
  }

  final Map<Player, StreamBufferProfile> _bufferProfiles = {};

  Future<void> _applyBufferProfile(
    Player player,
    StreamBufferProfile profile,
  ) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    if (_bufferProfiles[player] == profile) return;
    try {
      await native.setProperty('cache-secs', '${profile.cacheSecs}');
      await native.setProperty(
        'demuxer-readahead-secs',
        '${profile.readaheadSecs}',
      );
      await native.setProperty('demuxer-max-bytes', '${profile.maxBytes}');
      await native.setProperty(
        'demuxer-max-back-bytes',
        '${profile.maxBackBytes}',
      );
      _bufferProfiles[player] = profile;
    } catch (e) {
      log('Could not update demuxer buffer profile: $e', name: 'PlayerEngine');
    }
  }

  Future<void> _applyAndroidAudioOutput(Player player) async {
    final native = player.platform;
    if (!Platform.isAndroid ||
        native is! NativePlayer ||
        _passthrough.contains(player) ||
        _multichannel.contains(player)) {
      return;
    }
    try {
      await native.setProperty(
        'ao',
        _usbBitPerfectActive
            ? AndroidAudioOutput.audioTrack.mpvValue
            : _androidAudioOutput.mpvValue,
      );
    } catch (e) {
      log('Could not set Android audio output: $e', name: 'PlayerEngine');
    }
  }

  Future<void> _applyReplayGain(Player player) {
    final native = player.platform;
    if (_disposed || native is! NativePlayer) return Future<void>.value();
    final epoch = _nextReplayGainEpoch(player);
    final previous = _replayGainChains[player] ?? Future<void>.value();
    bool isCurrent() => !_disposed && _replayGainEpochs[player] == epoch;

    final next = previous.catchError((_) {}).then((_) async {
      if (!isCurrent()) return;
      try {
        if (_bypassesProcessing(player) ||
            _replayGainMode == ReplayGainMode.off) {
          await native.setProperty('replaygain', 'no');
          if (!isCurrent()) return;
          await native.setProperty('replaygain-fallback', '0');
          return;
        }
        await native.setProperty('replaygain', _replayGainMode.key);
        if (!isCurrent()) return;
        await native.setProperty('replaygain-preamp', '0');
        if (!isCurrent()) return;
        await native.setProperty('replaygain-clip', 'no');
        if (!isCurrent()) return;
        await native.setProperty(
          'replaygain-fallback',
          '${_replayGainFallback.db}',
        );
      } catch (e) {
        log('ReplayGain configuration unavailable: $e', name: 'PlayerEngine');
      }
    });
    _replayGainChains[player] = next;
    return next.whenComplete(() {
      if (identical(_replayGainChains[player], next)) {
        _replayGainChains.remove(player);
      }
    });
  }

  // Change route before the decoder negotiates its output.
  Future<void> _prepareAudio(Player player, {bool atmos = false}) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    Future<void> reset() async {
      await native.setProperty('audio-spdif', '');
      if ((await native.getProperty('audio-spdif')).isNotEmpty) {
        throw StateError('Could not disable HDMI passthrough');
      }
      await native.setProperty('audio-exclusive', 'no');
      _passthrough.remove(player);
      _nextReplayGainEpoch(player);
      _nextEqEpoch(player);
    }

    if (_passthrough.contains(player)) await reset();
    if (_multichannel.contains(player)) {
      await native.setProperty(
        'ao',
        Platform.isAndroid
            ? (_usbBitPerfectActive
                ? AndroidAudioOutput.audioTrack.mpvValue
                : _androidAudioOutput.mpvValue)
            : 'auto',
      );
      await native.setProperty('audio-channels', 'auto-safe');
      _multichannel.remove(player);
    }
    if (spatialMode == SpatialMode.hdmi && atmos) {
      _passthrough.add(player);
      _nextReplayGainEpoch(player);
      _nextEqEpoch(player);
      try {
        await native.setProperty('af', '');
        await native.setProperty('audio-exclusive', 'yes');
        await native.setProperty('audio-spdif', 'eac3,truehd');
        if ((await native.getProperty('audio-spdif')).isEmpty) {
          throw StateError('HDMI passthrough unavailable');
        }
        if (!_isTransitioning) {
          await _setNativeVolume(player, _userVolume).catchError((_) {});
        }
      } catch (e) {
        log('Passthrough unavailable: $e', name: 'PlayerEngine');
        await reset();
      }
    } else if (spatialMode == SpatialMode.android &&
        !_usbBitPerfectActive &&
        (await AndroidSpatial.status()).ready &&
        !_disposed) {
      try {
        await native.setProperty('ao', 'audiotrack,opensles');
        await native.setProperty('audio-channels', '5.1,stereo');
        _multichannel.add(player);
      } catch (e) {
        log('Multichannel output unavailable: $e', name: 'PlayerEngine');
      }
    } else {
      await _applyAndroidAudioOutput(player);
    }
    if (!_disposed) {
      await _applyReplayGain(player);
      await _applyEqualizerToPlayer(player);
    }
  }

  final VolumeFader _oldPlayerFader = VolumeFader();
  final VolumeFader _newPlayerFader = VolumeFader();
  Timer? _fadeCleanupTimer;
  Timer? _fadeOutCleanupTimer;

  int _generation = 0;
  bool _isTransitioning = false;
  bool _crossfadeTriggered = false;
  bool _suppressIdleUntilMediaLoads = false;

  Uri? _pendingPreloadUri;
  Map<String, String>? _pendingPreloadHeaders;
  bool _pendingPreloadLossless = false;
  bool _pendingPreloadWifi = false;
  int? _pendingPreloadSourceBits;
  int? _pendingPreloadSourceRate;
  Uri? _preloadedNextUri;
  Map<String, String>? _preloadedNextHeaders;
  bool _standbyPreloaded = false;

  LoopMode _loopMode = LoopMode.off;
  double _userVolume = 1.0;
  double _playerAVolume = 100.0;
  double _playerBVolume = 100.0;
  bool _hasMedia = false;
  int _preloadEpoch = 0;
  int _pauseEpoch = 0;
  bool Function()? canStartCrossfade;
  bool get hasFadeSource =>
      _hasMedia &&
      _active.state.playing &&
      !_active.state.completed &&
      _standbyPreloaded &&
      !_standby.state.buffering;
  late final _watchdog = PlaybackWatchdog(() {
    // A late network recovery must not start audio under a pending retry.
    unawaited(_active.pause().catchError((_) {}));
    _triggerEngineFailure('Playback timeout: position stopped advancing');
  });

  void _watchPlayback() {
    _watchdog.start(() {
      if (_disposed ||
          !_hasMedia ||
          _switchingTrack ||
          _isTransitioning ||
          state == EngineState.completed ||
          state == EngineState.error ||
          _active.state.completed) return null;
      // Watch the native clock, not queued UI position events.
      return _active.state.position;
    });
  }

  /// Last native error message per player. media_kit also reports errors mpv
  /// recovers from (e.g. a reconnected `tcp:` read), so a diagnostic only
  /// means "failed" if the player then unloads (idle) on its own.
  final Map<Player, String> _nativeDiagnostics = {};
  Duration _lastPlaybackPosition = Duration.zero;

  /// A switch to the preloaded track is in flight. Until the players are
  /// swapped, positions from the outgoing player must not become the
  /// recovery position: a failure now belongs to the incoming track.
  bool _switchingTrack = false;

  /// Native EOF can reset the reported position before notifying completion.
  Duration get recoveryPosition => _lastPlaybackPosition;

  final BehaviorSubject<EngineState> _stateSubject =
      BehaviorSubject.seeded(EngineState.idle);
  final BehaviorSubject<bool> _playingSubject = BehaviorSubject.seeded(false);
  final BehaviorSubject<Duration> _positionSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _durationSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<Duration> _bufferedSubject =
      BehaviorSubject.seeded(Duration.zero);
  final BehaviorSubject<double> _volumeSubject = BehaviorSubject.seeded(1.0);
  final BehaviorSubject<double> _speedSubject = BehaviorSubject.seeded(1.0);
  final BehaviorSubject<SourceAudioInfo?> _sourceInfoSubject =
      BehaviorSubject.seeded(null);
  final BehaviorSubject<double> _eqPreampDbSubject = BehaviorSubject.seeded(0.0);
  Timer? _sourceInfoTimer;
  Timer? _sourceInfoDebounceTimer;
  int _sourceInfoProbeIndex = 0;

  final StreamController<void> _completionController =
      StreamController<void>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  late final List<StreamSubscription> _subs;
  late final Future<void> _nativeConfiguration;

  bool _eqEnabled = false;
  final List<EqualizerBand> _eqBands = [
    EqualizerBand(32),
    EqualizerBand(64),
    EqualizerBand(125),
    EqualizerBand(250),
    EqualizerBand(500),
    EqualizerBand(1000),
    EqualizerBand(2000),
    EqualizerBand(4000),
    EqualizerBand(8000),
    EqualizerBand(16000),
  ];
  static const Duration _eqApplyDebounce = Duration(milliseconds: 180);
  Timer? _eqApplyDebounceTimer;

  // FIX L-01: Reactive EQ streams so EqualizerView can subscribe and stay
  // in sync even if EQ state changes from outside the view (settings restore,
  // revive, eqSource toggle).
  final BehaviorSubject<bool> _eqEnabledSubject = BehaviorSubject.seeded(false);
  final BehaviorSubject<List<double>> _eqBandGainsSubject =
      BehaviorSubject.seeded(List.filled(10, 0.0));

  Stream<bool> get equalizerEnabledStream => _eqEnabledSubject.stream;
  Stream<List<double>> get equalizerBandGainsStream =>
      _eqBandGainsSubject.stream;
  Stream<double> get eqPreampDbStream => _eqPreampDbSubject.stream;
  Stream<SourceAudioInfo?> get sourceInfoStream => _sourceInfoSubject.stream;
  SourceAudioInfo? get sourceInfo => _sourceInfoSubject.value;

  PlayerEngine({Player? playerA, Player? playerB, bool? useFilterLimiter})
      : _useFilterLimiter =
            useFilterLimiter ?? (Platform.isWindows || Platform.isLinux) {
    _playerA = playerA ??
        Player(
            configuration: const PlayerConfiguration(
                title: 'BloomeeTunes', bufferSize: 4 * 1024 * 1024));
    _playerB = playerB ??
        Player(
            configuration: const PlayerConfiguration(
                title: 'BloomeeTunes', bufferSize: 4 * 1024 * 1024));

    _nativeConfiguration = Future.wait([
      _configureNativePlayer(_playerA),
      _configureNativePlayer(_playerB),
    ]).then((_) {});

    _activePlayerSubject = BehaviorSubject.seeded(_playerA);
    _subs = _buildSubscriptions();
  }

  Future<void> _configureNativePlayer(Player player) async {
    if (player.platform is NativePlayer) {
      final native = player.platform as NativePlayer;
      await native.observeProperty('idle-active', (value) async {
        if (value == 'yes') _handleNativeIdle(player);
      });
      try {
        if (Platform.isAndroid) {
          // media_kit defaults to legacy opensles; prefer AudioTrack (with
          // automatic fallback to OpenSL ES). Note: bundled libmpv 0.35.1 does
          // not include aaudio.
          await native.setProperty('ao', _androidAudioOutput.mpvValue);
        }
        // media_kit enables disk caching by default. In that mode mpv's byte
        // limit caps packet metadata, not downloaded audio. Bound both time
        // and in-memory bytes, including the paused standby player.
        await native.setProperty('cache-on-disk', 'no');
        await native.setProperty('cache', 'auto');
        // Refill after an underrun without delaying normal local playback.
        await native.setProperty('cache-pause', 'yes');
        await native.setProperty('cache-pause-wait', '2');
        await native.setProperty('cache-secs', '20');
        await native.setProperty('demuxer-readahead-secs', '20');
        await native.setProperty('demuxer-max-bytes', '${4 * 1024 * 1024}');
        await native.setProperty('demuxer-max-back-bytes', '${1024 * 1024}');
        _bufferProfiles[player] = StreamBufferProfile.lossy;
        await native.setProperty('network-timeout', '15');
        await native.setProperty('stream-lavf-o',
            'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
        await _applyReplayGain(player);
      } catch (error, stack) {
        log('Could not configure native playback buffering',
            name: 'PlayerEngine', error: error, stackTrace: stack);
      }
    }
  }

  List<StreamSubscription> _buildSubscriptions() {
    return [
      _activePlayerSubject.switchMap((p) => p.stream.playing).listen((playing) {
        _playingSubject.add(playing && state != EngineState.error);
        _deriveState();
      }),
      _activePlayerSubject.switchMap((p) => p.stream.position).listen((pos) {
        if (pos > Duration.zero && !_switchingTrack) {
          _lastPlaybackPosition = pos;
        }
        _positionSubject.add(pos);
        _checkCrossfadeTrigger(pos);
      }),
      _activePlayerSubject.switchMap((p) => p.stream.duration).listen((d) {
        _durationSubject.add(d);
        _deriveState();
      }),
      _activePlayerSubject
          .switchMap((p) => p.stream.buffer)
          .listen(_bufferedSubject.add),
      _activePlayerSubject
          .switchMap((p) => p.stream.buffering)
          .listen((_) => _deriveState()),
      _activePlayerSubject
          .switchMap((p) => p.stream.completed)
          .listen((completed) {
        if (completed && _hasMedia && !_disposed && !_crossfadeTriggered) {
          final pos = recoveryPosition;
          final dur = _durationSubject.value;
          final endedEarly =
              dur > Duration.zero && (dur - pos) > const Duration(seconds: 2);
          // Unknown duration and nothing played: the stream died, it did not
          // finish. Treating it as a completion silently skipped the track.
          final endedUnplayed = dur <= Duration.zero && pos <= Duration.zero;
          if (endedEarly || endedUnplayed) {
            log('Abnormal EOF detected (pos: $pos, dur: $dur). Routing to error handler.',
                name: 'PlayerEngine');
            _triggerEngineFailure(
                'Abnormal EOF: Connection dropped prematurely');
          } else {
            _handleCompletion();
          }
        }
      }),
      _activePlayerSubject.switchMap((p) => p.stream.volume).listen((v) {
        if (!_isTransitioning &&
            _preampDbFor(_active) == 0.0 &&
            (_lastAppliedPreampDb[_active] ?? 0.0) == 0.0) {
          _volumeSubject.add((v / 100.0).clamp(0.0, 1.0));
        }
      }),
      _activePlayerSubject
          .switchMap((p) => p.stream.audioParams)
          .listen((_) => _scheduleSourceInfoRefreshDebounced()),
      _activePlayerSubject
          .switchMap((p) => p.stream.audioBitrate)
          .listen((_) => _scheduleSourceInfoRefreshDebounced()),
      _playerA.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerA, error));
      }),
      _playerB.stream.error.listen((error) {
        unawaited(_handlePlayerDiagnostic(_playerB, error));
      }),
      _playerA.stream.volume.listen((v) => _playerAVolume = v),
      _playerB.stream.volume.listen((v) => _playerBVolume = v),
    ];
  }

  Future<void> _handlePlayerDiagnostic(Player player, String error) async {
    if (_disposed) return;
    log('Native diagnostic: $error', name: 'PlayerEngine');
    final native = player.platform;
    if (native is! NativePlayer) {
      if (player == _active) _triggerEngineFailure(error);
      return;
    }
    _nativeDiagnostics[player] = error;
    // libmpv validates lavfi filter names lazily at playback start rather than
    // in setProperty('af', ...). If a build omits alimiter/volume/aformat,
    // degrade once to the built-in format=floatp + softvol preamp path.
    if (error.toLowerCase().contains('audio filter') &&
        _eqEnabled &&
        usesFilterLimiter) {
      _filterLimiterUnavailable = true;
      final fallback = _applyEqualizer();
      _pendingEqFallback = fallback.whenComplete(() {
        if (identical(_pendingEqFallback, fallback)) {
          _pendingEqFallback = null;
        }
      });
    }
    final generation = _generation;
    // Native error streams contain log messages, not terminal playback events.
    // Only an unloaded player or premature EOF authorizes an application retry.
    final idle = await native.getProperty('idle-active');
    if (!_disposed && generation == _generation && idle == 'yes') {
      _handleNativeIdle(player);
    }
  }

  void _handleNativeIdle(Player player) {
    final diagnostic = _nativeDiagnostics[player];
    if (_disposed || diagnostic == null) return;
    if (player == _active && _hasMedia) {
      _triggerEngineFailure(diagnostic);
    } else if (player == _standby) {
      _standbyPreloaded = false;
    }
  }

  void _checkCrossfadeTrigger(Duration pos) {
    if (_disposed ||
        !_hasMedia ||
        crossfadeDuration <= Duration.zero ||
        !_standbyPreloaded ||
        _standby.state.buffering ||
        _standby.state.completed ||
        !_active.state.playing ||
        _switchingTrack ||
        !(canStartCrossfade?.call() ?? true)) return;
    if (_crossfadeTriggered || _isTransitioning || _loopMode == LoopMode.one) {
      return;
    }
    final dur = _durationSubject.value;
    if (dur <= crossfadeDuration) return;
    final remaining = dur - pos;
    if (remaining <= crossfadeDuration && remaining.inMilliseconds > 50) {
      _crossfadeTriggered = true;
      _handleCompletion();
    }
  }

  void _triggerEngineFailure(String error) {
    if (_disposed || state == EngineState.error) return;
    _watchdog.stop();
    _hasMedia = false;
    _suppressIdleUntilMediaLoads = false;
    _clearSourceInfo();
    _playingSubject.add(false);
    _stateSubject.add(EngineState.error);
    _errorController.add(error);
  }

  /// Stops [player] on purpose. The resulting idle state is our own doing,
  /// so diagnostics from its earlier playback must not turn it into a load
  /// failure (of whichever track is current by then).
  Future<void> _stopPlayer(Player player) {
    _nativeDiagnostics.remove(player);
    return player.stop().catchError((_) {});
  }

  /// Starts a switch to another track: from here on, a failure belongs to
  /// the incoming track, which has not played anything yet.
  void _beginTrackSwitch() {
    _watchdog.stop();
    ++_preloadEpoch;
    _switchingTrack = true;
    _lastPlaybackPosition = Duration.zero;
  }

  void _swapActivePlayer() {
    _aIsActive = !_aIsActive;
    _switchingTrack = false;
    final p = _active;
    _lastPlaybackPosition = p.state.position;
    _playingSubject.add(p.state.playing);
    _positionSubject.add(p.state.position);
    _durationSubject.add(p.state.duration);
    _bufferedSubject.add(p.state.buffer);
    _activePlayerSubject.add(p);
    _deriveState();
    final diagnostic = _nativeDiagnostics[p];
    if (diagnostic != null) {
      unawaited(_handlePlayerDiagnostic(p, diagnostic));
    }
  }

  void _handleCompletion() {
    if (_disposed || !_hasMedia || _loopMode == LoopMode.one) return;
    _watchdog.stop();
    _stateSubject.add(EngineState.completed);
    _completionController.add(null);
  }

  void _deriveState() {
    if (_disposed) return;
    if (!_hasMedia) {
      if (!_suppressIdleUntilMediaLoads && state != EngineState.error) {
        _stateSubject.add(EngineState.idle);
      }
      return;
    }
    _suppressIdleUntilMediaLoads = false;
    final player = _active;
    if (player.state.buffering) {
      _stateSubject.add(EngineState.buffering);
    } else if (_isTransitioning) {
      _stateSubject.add(EngineState.ready);
    } else if (player.state.duration > Duration.zero ||
        player.state.position > Duration.zero ||
        player.state.playing) {
      _stateSubject.add(EngineState.ready);
    } else {
      _stateSubject.add(EngineState.loading);
    }
  }

  EngineState get state => _stateSubject.value;
  bool get playing => _playingSubject.value;
  Duration get position => _positionSubject.value;
  Duration get duration => _durationSubject.value;
  Duration get buffered => _bufferedSubject.value;
  double get volume => _volumeSubject.value;
  double get speed => _speedSubject.value;
  LoopMode get loopMode => _loopMode;
  Stream<EngineState> get stateStream => _stateSubject.stream;
  Stream<bool> get playingStream => _playingSubject.stream;
  Stream<Duration> get positionStream => _positionSubject.stream;
  Stream<Duration> get durationStream => _durationSubject.stream;
  Stream<Duration> get bufferedStream => _bufferedSubject.stream;
  Stream<double> get volumeStream => _volumeSubject.stream;
  Stream<double> get speedStream => _speedSubject.stream;
  Stream<void> get completionStream => _completionController.stream;
  Stream<String> get errorStream => _errorController.stream;

  void setLoadingState() {
    if (_disposed) return;
    _suppressIdleUntilMediaLoads = true;
    _stateSubject.add(EngineState.loading);
  }

  Future<EngineResult> openDirect(Uri uri,
      {Map<String, String>? httpHeaders,
      bool autoPlay = true,
      bool atmos = false,
      bool isLosslessOrHiRes = false,
      bool isWifi = false,
      Duration? initialPosition,
      int? sourceBits,
      int? sourceRate}) async {
    if (_disposed) return EngineFailure('Engine disposed');
    _switchingTrack = false;
    _watchdog.stop();
    ++_preloadEpoch;
    _lastPlaybackPosition = initialPosition ?? Duration.zero;
    final gen = ++_generation;
    _nativeDiagnostics.remove(_active);
    _clearSourceInfo();
    _playerSourceHints[_active] = (bits: sourceBits, rate: sourceRate);
    _appliedSpatialRate.remove(_active);

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    _isTransitioning = false;
    _crossfadeTriggered = false;
    _hasMedia = false;

    setLoadingState();

    try {
      await _nativeConfiguration;
      if (_disposed || _generation != gen) return EngineCanceled();
      await _applyBufferProfile(
        _active,
        StreamBufferProfile.forStream(
          isLosslessOrHiRes: isLosslessOrHiRes || atmos,
          isWifi: isWifi,
        ),
      );
      if (_disposed || _generation != gen) return EngineCanceled();
      await _prepareAudio(_active, atmos: atmos);
      if (_disposed || _generation != gen) return EngineCanceled();
      await _setNativeVolume(_active, _userVolume);
      await _active.open(
          Media(uri.toString(),
              httpHeaders: httpHeaders, start: initialPosition),
          play: autoPlay);
      if (_disposed || _generation != gen) return EngineCanceled();

      _hasMedia = true;
      _scheduleSourceInfoProbes();
      if (autoPlay) _watchPlayback();
      // Filters were applied before open to avoid rebuilding a live graph.
      _deriveState();
      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  Future<EngineResult> activatePreloaded({bool autoPlay = true}) async {
    if (_disposed || !_standbyPreloaded || _preloadedNextUri == null) {
      if (_pendingPreloadUri != null) {
        final uri = _pendingPreloadUri!;
        final headers = _pendingPreloadHeaders;
        final bits = _pendingPreloadSourceBits;
        final rate = _pendingPreloadSourceRate;
        _pendingPreloadUri = null;
        _pendingPreloadHeaders = null;
        _pendingPreloadSourceBits = null;
        _pendingPreloadSourceRate = null;
        return openDirect(
          uri,
          httpHeaders: headers,
          autoPlay: autoPlay,
          sourceBits: bits,
          sourceRate: rate,
        );
      }
      return EngineFailure('Not preloaded');
    }

    final gen = ++_generation;
    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();
    _isTransitioning = false;
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();
    final oldPlayer = _active;
    final newPlayer = _standby;
    final pauseEpoch = _pauseEpoch;
    final nextUri = _preloadedNextUri!;
    final nextHeaders = _preloadedNextHeaders;

    try {
      // Not awaited: the new track starts without waiting for the old one to
      // unload. Its idle notification may arrive before the swap below.
      _stopPlayer(oldPlayer);
      if (_generation != gen || _disposed) return EngineCanceled();

      await _setNativeVolume(newPlayer, _userVolume);
      if (_generation != gen || _disposed) return EngineCanceled();

      if (autoPlay && pauseEpoch == _pauseEpoch) {
        try {
          await newPlayer.play();
        } catch (e) {
          log('Socket dropped while idle on standby. Executing fallback re-open.',
              name: 'PlayerEngine');
          await newPlayer.open(
              Media(nextUri.toString(), httpHeaders: nextHeaders),
              play: pauseEpoch == _pauseEpoch);
        }
      }

      if (_generation != gen || _disposed) return EngineCanceled();

      _standbyPreloaded = false;
      _preloadedNextUri = null;
      _hasMedia = true;

      _clearSourceInfo();
      _swapActivePlayer();
      _scheduleSourceInfoProbes();
      if (pauseEpoch != _pauseEpoch) {
        await newPlayer.pause();
      } else if (autoPlay) {
        _watchPlayback();
      }
      // FIX M-09: Apply EQ to the newly active player after swap.
      if (_eqEnabled || spatialMode != SpatialMode.off) {
        await _applyEqualizerToPlayer(_active);
      }

      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _stopPlayer(newPlayer);
      _standbyPreloaded = false;
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  Future<EngineResult> crossfadeToPreloaded(Duration duration) async {
    if (_disposed) return EngineFailure('Engine disposed');

    if (!_standbyPreloaded) {
      if (_pendingPreloadUri != null) {
        final uri = _pendingPreloadUri!;
        final headers = _pendingPreloadHeaders;
        final bits = _pendingPreloadSourceBits;
        final rate = _pendingPreloadSourceRate;
        _pendingPreloadUri = null;
        _pendingPreloadHeaders = null;
        _pendingPreloadSourceBits = null;
        _pendingPreloadSourceRate = null;
        return openDirect(
          uri,
          httpHeaders: headers,
          autoPlay: true,
          sourceBits: bits,
          sourceRate: rate,
        );
      }
      return EngineFailure('Not preloaded');
    }

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    final gen = ++_generation;
    _isTransitioning = true;
    _crossfadeTriggered = false;

    setLoadingState();
    _beginTrackSwitch();

    final oldPlayer = _active;
    final newPlayer = _standby;
    final pauseEpoch = _pauseEpoch;
    final oldStartVol = _aIsActive ? _playerAVolume : _playerBVolume;
    final nextUri = _preloadedNextUri!;
    final nextHeaders = _preloadedNextHeaders;

    try {
      await newPlayer.setVolume(0.0);
      if (_generation != gen || _disposed) return EngineCanceled();
      try {
        if (pauseEpoch == _pauseEpoch) await newPlayer.play();
      } catch (e) {
        log('Socket dropped while idle on standby. Executing fallback re-open.',
            name: 'PlayerEngine');
        await newPlayer.open(
            Media(nextUri.toString(), httpHeaders: nextHeaders),
            play: pauseEpoch == _pauseEpoch);
      }

      if (_generation != gen || _disposed) return EngineCanceled();

      _standbyPreloaded = false;
      _preloadedNextUri = null;
      _hasMedia = true;

      _clearSourceInfo();
      _swapActivePlayer();
      _scheduleSourceInfoProbes();
      if (pauseEpoch != _pauseEpoch) {
        await newPlayer.pause();
      } else {
        _watchPlayback();
      }
      // FIX M-09: Apply EQ to the new active player immediately after swap.
      if (_eqEnabled || spatialMode != SpatialMode.off) {
        await _applyEqualizerToPlayer(_active);
      }

      if (_disposed || _generation != gen) return EngineCanceled();
      _oldPlayerFader.fade(oldPlayer, oldStartVol, 0.0, duration);
      _newPlayerFader.fade(
        newPlayer,
        0.0,
        _effectiveVolumeFor(newPlayer, _userVolume),
        duration,
      );

      _fadeCleanupTimer = Timer(duration, () async {
        if (!_disposed) {
          _oldPlayerFader.cancel();
          _newPlayerFader.cancel();
          await _stopPlayer(oldPlayer);
          if (_disposed || _generation != gen) return;
          await _setNativeVolume(oldPlayer, _userVolume).catchError((_) {});
          await _setNativeVolume(newPlayer, _userVolume).catchError((_) {});
          if (_disposed || _generation != gen) return;
          _isTransitioning = false;

          if (_pendingPreloadUri != null) {
            final uri = _pendingPreloadUri!;
            final headers = _pendingPreloadHeaders;
            final lossless = _pendingPreloadLossless;
            final wifi = _pendingPreloadWifi;
            final bits = _pendingPreloadSourceBits;
            final rate = _pendingPreloadSourceRate;
            _pendingPreloadUri = null;
            _pendingPreloadHeaders = null;
            _pendingPreloadLossless = false;
            _pendingPreloadWifi = false;
            _pendingPreloadSourceBits = null;
            _pendingPreloadSourceRate = null;
            preloadNext(
              uri,
              httpHeaders: headers,
              isLosslessOrHiRes: lossless,
              isWifi: wifi,
              sourceBits: bits,
              sourceRate: rate,
            );
          }
        }
      });

      return EngineSuccess();
    } catch (e) {
      if (_generation != gen) return EngineCanceled();
      _switchingTrack = false;
      _oldPlayerFader.cancel();
      _newPlayerFader.cancel();
      _fadeCleanupTimer?.cancel();
      _isTransitioning = false;
      _setNativeVolume(_active, _userVolume).catchError((_) {});
      _triggerEngineFailure(e.toString());
      return EngineFailure(e);
    }
  }

  void fadeOutActive(Duration duration) {
    if (_disposed) return;
    final player = _active;
    if (!player.state.playing) {
      _stopPlayer(player);
      return;
    }
    _isTransitioning = true;
    final startVol = (_aIsActive ? _playerAVolume : _playerBVolume)
        .clamp(0.0, _effectiveVolumeFor(player, _userVolume));
    _oldPlayerFader.cancel();
    _oldPlayerFader.fade(player, startVol, 0.0, duration);
    _fadeOutCleanupTimer?.cancel();
    _fadeOutCleanupTimer = Timer(duration, () {
      if (!_disposed) {
        _oldPlayerFader.cancel();
        _stopPlayer(player);
        _setNativeVolume(player, _userVolume).catchError((_) {});
        _isTransitioning = false;
      }
    });
  }

  Future<void> stop({bool keepLoadingState = false}) async {
    if (_disposed) return;
    _switchingTrack = false;
    _lastPlaybackPosition = Duration.zero;
    final gen = ++_generation;
    ++_preloadEpoch;
    _watchdog.stop();
    _nativeDiagnostics.clear();
    _clearSourceInfo();
    _playerSourceHints.clear();
    _appliedSpatialRate.clear();

    _oldPlayerFader.cancel();
    _newPlayerFader.cancel();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();

    _isTransitioning = false;
    _crossfadeTriggered = false;
    _hasMedia = false;
    _standbyPreloaded = false;
    _preloadedNextUri = null;
    _preloadedNextHeaders = null;
    _pendingPreloadUri = null;
    _pendingPreloadHeaders = null;
    _pendingPreloadSourceBits = null;
    _pendingPreloadSourceRate = null;

    if (!keepLoadingState) _suppressIdleUntilMediaLoads = false;

    _positionSubject.add(Duration.zero);
    _durationSubject.add(Duration.zero);
    _bufferedSubject.add(Duration.zero);
    _playingSubject.add(false);

    try {
      await Future.wait([_playerA.stop(), _playerB.stop()]);
      if (_disposed || gen != _generation) return;
      await Future.wait([
        _setNativeVolume(_playerA, _userVolume),
        _setNativeVolume(_playerB, _userVolume),
      ]);
    } catch (e) {
      log('Stop error: $e', name: 'PlayerEngine');
    }

    if (!_disposed && gen == _generation && !keepLoadingState) {
      _stateSubject.add(EngineState.idle);
    }
  }

  Future<void> play() async {
    if (_disposed) return;
    _watchPlayback();
    await _active.play();
  }

  Future<void> pause() async {
    if (_disposed) return;
    ++_pauseEpoch;
    _watchdog.stop();
    if (_isTransitioning || _switchingTrack) {
      // A disconnect or phone call must silence both sides of the fade.
      await Future.wait([_playerA.pause(), _playerB.pause()]);
    } else {
      await _active.pause();
    }
  }

  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final actualDuration = _active.state.duration;
    if (actualDuration <= Duration.zero) return;
    final clamped = Duration(
        milliseconds:
            position.inMilliseconds.clamp(0, actualDuration.inMilliseconds));
    _lastPlaybackPosition = clamped;
    await _active.seek(clamped);
  }

  Future<void> setVolume(double value) async {
    if (_disposed) return;
    _userVolume = value.clamp(0.0, 1.0);
    if (!_isTransitioning) {
      await Future.wait([
        _setNativeVolume(_playerA, _userVolume),
        _setNativeVolume(_playerB, _userVolume),
      ]);
    }
    _volumeSubject.add(_userVolume);
  }

  Future<void> setSpeed(double speed) async {
    if (_disposed) return;
    await _active.setRate(speed);
    _speedSubject.add(speed);
  }

  Future<void> setLoopMode(LoopMode mode) async {
    if (_disposed) return;
    _loopMode = mode;
    final mpvMode =
        mode == LoopMode.one ? PlaylistMode.single : PlaylistMode.none;
    await Future.wait(
        [_playerA.setPlaylistMode(mpvMode), _playerB.setPlaylistMode(mpvMode)]);
  }

  Future<bool> preloadNext(Uri uri,
      {Map<String, String>? httpHeaders,
      bool isLosslessOrHiRes = false,
      bool isWifi = false,
      int? sourceBits,
      int? sourceRate}) async {
    if (_disposed) return false;
    if (bypassMixer) return false;
    if (_standbyPreloaded &&
        _preloadedNextUri == uri &&
        _preloadedNextHeaders == httpHeaders) {
      return true;
    }

    final epoch = ++_preloadEpoch;
    final target = _standby;
    bool current() =>
        !_disposed &&
        epoch == _preloadEpoch &&
        identical(target, _standby) &&
        !bypassMixer;
    _standbyPreloaded = false;
    if (_isTransitioning) {
      _pendingPreloadUri = uri;
      _pendingPreloadHeaders = httpHeaders;
      _pendingPreloadLossless = isLosslessOrHiRes;
      _pendingPreloadWifi = isWifi;
      _pendingPreloadSourceBits = sourceBits;
      _pendingPreloadSourceRate = sourceRate;
      _preloadedNextUri = uri;
      _preloadedNextHeaders = httpHeaders;
      return true;
    }

    try {
      await _nativeConfiguration;
      if (!current()) return false;
      await _applyBufferProfile(
        target,
        StreamBufferProfile.forStream(
          isLosslessOrHiRes: isLosslessOrHiRes,
          isWifi: isWifi,
        ),
      );
      if (!current()) return false;
      _playerSourceHints[target] = (bits: sourceBits, rate: sourceRate);
      _appliedSpatialRate.remove(target);
      await _prepareAudio(target);
      if (!current()) return false;
      _nativeDiagnostics.remove(target);
      await target.setVolume(0);
      if (!current()) return false;
      await target.open(Media(uri.toString(), httpHeaders: httpHeaders),
          play: false);
      if (!current()) {
        if (!_disposed && bypassMixer && identical(target, _standby)) {
          await _stopPlayer(target);
        }
        return false;
      }
      _preloadedNextUri = uri;
      _preloadedNextHeaders = httpHeaders;
      _standbyPreloaded = true;
      _pendingPreloadUri = null;
      _pendingPreloadHeaders = null;
      _pendingPreloadLossless = false;
      _pendingPreloadWifi = false;
      _pendingPreloadSourceBits = null;
      _pendingPreloadSourceRate = null;
      log('Next track preloaded', name: 'PlayerEngine');
      return true;
    } catch (e) {
      if (!current()) return false;
      log('Preload failed: $e', name: 'PlayerEngine');
      _preloadedNextUri = null;
      _preloadedNextHeaders = null;
      _standbyPreloaded = false;
      return false;
    }
  }

  Future<void> clearPreload() async {
    ++_preloadEpoch;
    _preloadedNextUri = null;
    _preloadedNextHeaders = null;
    _standbyPreloaded = false;
    _pendingPreloadUri = null;
    _pendingPreloadHeaders = null;
    _pendingPreloadSourceBits = null;
    _pendingPreloadSourceRate = null;
    _playerSourceHints.remove(_standby);
    _appliedSpatialRate.remove(_standby);
    if (!_isTransitioning && !_switchingTrack) await _stopPlayer(_standby);
  }

  bool get isPreloaded => _standbyPreloaded || _pendingPreloadUri != null;

  // ── Equalizer ──────────────────────────────────────────────────────────────

  List<EqualizerBand> get equalizerBands => List.unmodifiable(_eqBands);
  bool get equalizerEnabled => _eqEnabled;

  Future<void> setEqualizerEnabled(bool enabled) async {
    _eqEnabled = enabled;
    _eqEnabledSubject.add(enabled);
    _eqApplyDebounceTimer?.cancel();
    await _applyEqualizer();
  }

  Future<void> setEqualizerBandGain(int bandIndex, double gain,
      {bool immediate = false}) async {
    if (bandIndex < 0 || bandIndex >= _eqBands.length) return;
    _eqBands[bandIndex].gain = gain.clamp(_eqMinGainDb, _eqMaxGainDb);
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    if (!_eqEnabled) return;
    if (immediate) {
      _eqApplyDebounceTimer?.cancel();
      await _applyEqualizer();
      return;
    }
    _scheduleEqualizerApply();
  }

  Future<void> setEqualizerBandGains(List<double> gains,
      {bool immediate = false}) async {
    final count =
        gains.length < _eqBands.length ? gains.length : _eqBands.length;
    for (var i = 0; i < count; i++) {
      _eqBands[i].gain = gains[i].clamp(_eqMinGainDb, _eqMaxGainDb);
    }
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    if (!_eqEnabled) return;
    if (immediate) {
      _eqApplyDebounceTimer?.cancel();
      await _applyEqualizer();
      return;
    }
    _scheduleEqualizerApply();
  }

  Future<void> resetEqualizer() async {
    for (final band in _eqBands) {
      band.gain = 0.0;
    }
    _eqBandGainsSubject
        .add(_eqBands.map((b) => b.gain).toList(growable: false));
    _eqApplyDebounceTimer?.cancel();
    await _applyEqualizer();
  }

  void _scheduleEqualizerApply() {
    if (_disposed) return;
    _eqApplyDebounceTimer?.cancel();
    _eqApplyDebounceTimer = Timer(_eqApplyDebounce, () {
      if (_disposed || !_eqEnabled) return;
      _applyEqualizer();
    });
  }

  /// FIX M-09: Applies the EQ filter with context-awareness.
  /// - During normal playback: apply to active player only.
  /// - When not transitioning: apply to both players so the standby
  ///   is ready for preload and crossfade with the correct filter.
  /// - After a crossfade completes: re-apply to the now-active player
  ///   via the post-crossfade Timer in crossfadeToPreloaded.
  Future<void> _applyEqualizer() async {
    if (_disposed) return;
    _eqPreampDbSubject.add(eqPreampDb);
    try {
      if (_isTransitioning) {
        // During crossfade, only update the new active player (post-swap).
        // The old player is fading out and will be stopped soon anyway.
        await _applyEqualizerToPlayer(_active);
      } else {
        // Outside of transition, apply to both so preloaded standby is ready.
        await Future.wait([
          _applyEqualizerToPlayer(_playerA),
          _applyEqualizerToPlayer(_playerB),
        ]);
      }
    } catch (e) {
      log('Equalizer apply error: $e', name: 'PlayerEngine');
    }
  }

  Future<void> _applyEqualizerToPlayer(Player player,
      {int? sampleRateOverride}) {
    if (_disposed) return Future<void>.value();
    final epoch = _nextEqEpoch(player);
    final previous = _eqChains[player] ?? Future<void>.value();
    bool isCurrent() => !_disposed && _eqEpochs[player] == epoch;

    final next = previous.catchError((_) {}).then((_) async {
      if (!isCurrent()) return;
      try {
        if (_passthrough.contains(player)) return;
        final platform = player.platform;
        if (_usbBitPerfectActive) {
          if (platform is NativePlayer) {
            await platform.setProperty('af', '');
            if (!isCurrent()) return;
            _appliedSpatialRate.remove(player);
          }
          if (!isCurrent()) return;
          _eqPreampDbSubject.add(0.0);
          if (!_isTransitioning &&
              (_lastAppliedPreampDb[player] ?? 0.0) != 0.0) {
            await _setNativeVolume(player, _userVolume);
          }
          return;
        }
        final gains = _eqBandGains();
        final hasActiveBand = gains.any((g) => g.abs() >= 0.05);
        final nativeRate = sampleRateOverride ??
            (identical(player, _active)
                ? _sourceInfoSubject.value?.sampleRate
                : null) ??
            _playerSourceHints[player]?.rate;
        final effect = spatialMode.filter(headRadius, sampleRate: nativeRate);
        if (platform is NativePlayer) {
          String buildEq({required bool limiter, required bool floatFormat}) =>
              _eqEnabled
                  ? buildEqualizerFilterChain(
                      gains: gains,
                      includeFilterLimiter: limiter,
                      includeFloatFormat: floatFormat,
                    )
                  : '';
          String join(String eq, String fx) =>
              [eq, fx].where((part) => part.isNotEmpty).join(',');

          final initialLimiter = usesFilterLimiter;
          final initialFloat = !_floatFormatUnavailable;
          final eq =
              buildEq(limiter: initialLimiter, floatFormat: initialFloat);
          var applied = false;
          try {
            await platform.setProperty('af', join(eq, effect));
            if (!isCurrent()) return;
            applied = true;
          } catch (firstError) {
            if (!isCurrent()) return;
            // 1. Keep EQ + limiter intact if only the spatial graph failed.
            if (effect.isNotEmpty) {
              try {
                await platform.setProperty('af', eq);
                if (!isCurrent()) return;
                log('Spatial filter unavailable: $firstError',
                    name: 'PlayerEngine');
                applied = true;
              } catch (_) {
                if (!isCurrent()) return;
              }
            }

            // 2. Retry without format=format=floatp / aformat before dropping limiter.
            if (!applied && _eqEnabled && initialFloat && hasActiveBand) {
              final eqNoFloat =
                  buildEq(limiter: initialLimiter, floatFormat: false);
              try {
                await platform.setProperty('af', join(eqNoFloat, effect));
                if (!isCurrent()) return;
                _floatFormatUnavailable = true;
                applied = true;
              } catch (noFloatError) {
                if (!isCurrent()) return;
                if (effect.isNotEmpty) {
                  try {
                    await platform.setProperty('af', eqNoFloat);
                    if (!isCurrent()) return;
                    _floatFormatUnavailable = true;
                    log('Spatial filter unavailable: $noFloatError',
                        name: 'PlayerEngine');
                    applied = true;
                  } catch (_) {
                    if (!isCurrent()) return;
                  }
                }
              }
            }

            // 3. Only disable filter limiter/volume when stripping them succeeds.
            if (!applied && initialLimiter && _eqEnabled) {
              final floatAttempts =
                  !_floatFormatUnavailable && hasActiveBand
                      ? [true, false]
                      : [false];
              for (final useFloat in floatAttempts) {
                if (!isCurrent()) return;
                final eqNoLimiter =
                    buildEq(limiter: false, floatFormat: useFloat);
                try {
                  await platform.setProperty('af', join(eqNoLimiter, effect));
                  if (!isCurrent()) return;
                  _filterLimiterUnavailable = true;
                  if (!useFloat && hasActiveBand) {
                    _floatFormatUnavailable = true;
                  }
                  applied = true;
                  break;
                } catch (limiterFallbackError) {
                  if (!isCurrent()) return;
                  if (effect.isNotEmpty) {
                    try {
                      await platform.setProperty('af', eqNoLimiter);
                      if (!isCurrent()) return;
                      _filterLimiterUnavailable = true;
                      if (!useFloat && hasActiveBand) {
                        _floatFormatUnavailable = true;
                      }
                      log('Spatial filter unavailable: $limiterFallbackError',
                          name: 'PlayerEngine');
                      applied = true;
                      break;
                    } catch (_) {
                      if (!isCurrent()) return;
                    }
                  }
                }
              }
            }

            if (!isCurrent()) return;
            if (!applied) rethrow;
          }
          if (!isCurrent()) return;
          if (nativeRate != null) {
            _appliedSpatialRate[player] = nativeRate;
          }
        }
        if (!isCurrent() || _usbBitPerfectActive) return;
        final desiredPreamp = _preampDbFor(player);
        _eqPreampDbSubject.add(eqPreampDb);
        if (!_isTransitioning && _lastAppliedPreampDb[player] != desiredPreamp) {
          await _setNativeVolume(player, _userVolume);
        }
      } catch (e) {
        log('Equalizer apply to player error: $e', name: 'PlayerEngine');
      }
    });
    _eqChains[player] = next;
    return next.whenComplete(() {
      if (identical(_eqChains[player], next)) {
        _eqChains.remove(player);
      }
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _watchdog.stop();
    ++_generation;

    _oldPlayerFader.dispose();
    _newPlayerFader.dispose();
    _fadeCleanupTimer?.cancel();
    _fadeOutCleanupTimer?.cancel();
    _eqApplyDebounceTimer?.cancel();
    _sourceInfoTimer?.cancel();
    _sourceInfoDebounceTimer?.cancel();
    _isTransitioning = false;

    for (final sub in _subs) {
      await sub.cancel();
    }

    await _nativeConfiguration;
    await _pendingEqFallback;
    await _activePlayerSubject.close();
    await Future.wait([_playerA.dispose(), _playerB.dispose()]);
    await _stateSubject.close();
    await _playingSubject.close();
    await _positionSubject.close();
    await _durationSubject.close();
    await _bufferedSubject.close();
    await _volumeSubject.close();
    await _speedSubject.close();
    await _sourceInfoSubject.close();
    await _eqPreampDbSubject.close();
    await _completionController.close();
    await _errorController.close();
    await _eqEnabledSubject.close();
    await _eqBandGainsSubject.close();
  }
}
