import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/blocs/downloader/cubit/downloader_cubit.dart';
import 'package:Bloomee/blocs/internet_connectivity/cubit/connectivity_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/repository/bloomee/download_repository.dart';
import 'package:Bloomee/screens/widgets/source_quality_badge.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/download/rust_download_service.dart';
import 'package:Bloomee/services/player/buds_pro_3.dart';
import 'package:Bloomee/services/player/eq_dynamics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/source_audio_info.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/src/rust/api/downloader/types.dart';
import 'package:Bloomee/src/rust/api/plugin/plugin.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

class _FakeNativePlayer implements NativePlayer {
  final Map<String, String> properties = {};
  final Set<String> throwOnGet = {};
  Future<String> Function(String key, String value)? onSetProperty;
  final List<(String key, String value)> setCalls = [];

  @override
  Future<void> observeProperty(
    String property,
    Future<void> Function(String value) listener, {
    bool waitForInitialization = true,
  }) async {}

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    setCalls.add((property, value));
    final handler = onSetProperty;
    if (handler != null) {
      await handler(property, value);
    }
    properties[property] = value;
  }

  @override
  Future<String> getProperty(
    String property, {
    bool waitForInitialization = true,
  }) async {
    if (throwOnGet.contains(property)) {
      throw StateError('Property unavailable: $property');
    }
    return properties[property] ?? '';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  final _FakeNativePlayer native = _FakeNativePlayer();
  final _playing = BehaviorSubject<bool>.seeded(false);
  final _completed = BehaviorSubject<bool>.seeded(false);
  final _position = BehaviorSubject<Duration>.seeded(Duration.zero);
  final _duration =
      BehaviorSubject<Duration>.seeded(const Duration(minutes: 3));
  final _buffer = BehaviorSubject<Duration>.seeded(Duration.zero);
  final _buffering = BehaviorSubject<bool>.seeded(false);
  final _volume = BehaviorSubject<double>.seeded(100.0);
  final _audioParams =
      BehaviorSubject<AudioParams>.seeded(const AudioParams());
  final _audioBitrate = BehaviorSubject<double?>.seeded(null);
  final _error = StreamController<String>.broadcast();
  final List<double> setVolumeCalls = [];
  bool deferNextSetVolume = false;
  bool throwNextSetVolume = false;
  Completer<void>? pendingSetVolume;

  @override
  PlatformPlayer? get platform => native;

  @override
  PlayerState get state => PlayerState(
        playing: _playing.value,
        completed: _completed.value,
        position: _position.value,
        duration: _duration.value,
        buffer: _buffer.value,
        buffering: _buffering.value,
        volume: _volume.value,
        audioParams: _audioParams.value,
        audioBitrate: _audioBitrate.value,
      );

  @override
  PlayerStream get stream => PlayerStream(
        const Stream.empty(), // playlist
        _playing.stream, // playing
        _completed.stream, // completed
        _position.stream, // position
        _duration.stream, // duration
        _volume.stream, // volume
        const Stream.empty(), // rate
        const Stream.empty(), // pitch
        _buffering.stream, // buffering
        const Stream.empty(), // bufferingPercentage
        _buffer.stream, // buffer
        const Stream.empty(), // playlistMode
        const Stream.empty(), // shuffle
        _audioParams.stream, // audioParams
        const Stream.empty(), // videoParams
        _audioBitrate.stream, // audioBitrate
        const Stream.empty(), // audioDevice
        const Stream.empty(), // audioDevices
        const Stream.empty(), // track
        const Stream.empty(), // tracks
        const Stream.empty(), // width
        const Stream.empty(), // height
        const Stream.empty(), // subtitle
        const Stream.empty(), // log
        _error.stream, // error
      );

  void emitVolume(double value) => _volume.add(value);
  void emitError(String error) => _error.add(error);

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    _playing.add(play);
  }

  @override
  Future<void> play() async {
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    _playing.add(false);
  }

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls.add(volume);
    if (throwNextSetVolume) {
      throwNextSetVolume = false;
      throw StateError('setVolume failed');
    }
    if (deferNextSetVolume) {
      deferNextSetVolume = false;
      pendingSetVolume = Completer<void>();
      await pendingSetVolume!.future;
    }
    _volume.add(volume);
  }

  @override
  Future<void> dispose() async {
    await Future.wait([
      _playing.close(),
      _completed.close(),
      _position.close(),
      _duration.close(),
      _buffer.close(),
      _buffering.close(),
      _volume.close(),
      _audioParams.close(),
      _audioBitrate.close(),
      _error.close(),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BadgeEngine extends TestPlayerEngine {
  final sourceSubject = BehaviorSubject<SourceAudioInfo?>.seeded(null);
  int refreshCalls = 0;
  SourceAudioInfo? nextRefreshInfo = const SourceAudioInfo(
    codec: 'flac',
    bitrateBps: 3100000,
    sampleRate: 96000,
    format: 's32p',
    channels: 'stereo',
    explicitBits: 24,
    audioOutput: 'audiotrack',
  );

  @override
  SourceAudioInfo? get sourceInfo => sourceSubject.value;

  @override
  Stream<SourceAudioInfo?> get sourceInfoStream => sourceSubject.stream;

  @override
  Future<SourceAudioInfo?> refreshSourceInfo() async {
    refreshCalls++;
    return nextRefreshInfo;
  }

  @override
  Future<String> outputInfo() async => 'float / 96000 Hz / stereo (audiotrack)';

  Future<void> close() => sourceSubject.close();
}

class _FakeConnectivityCubit implements ConnectivityCubit {
  @override
  ConnectivityState state = ConnectivityState.connected;

  @override
  bool isUnmetered = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLibraryItemsCubit implements LibraryItemsCubit {
  @override
  void Function(Track track)? onTrackLiked;

  final _controller = StreamController<LibraryItemsState>.broadcast();
  List<Track> likedTracks = [];

  @override
  Stream<LibraryItemsState> get stream => _controller.stream;

  @override
  Future<List<Track>?> getPlaylistTracks(String playlistName) async =>
      playlistName == PlaylistDAO.likedPlaylist ? likedTracks : const [];

  @override
  Future<void> close() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDownloadRepository implements DownloadRepository {
  final Map<String, DownloadDB> records = {};
  final List<Track> downloadedTracks = [];

  @override
  Future<List<Track>> getDownloadedTracks() async => downloadedTracks;

  @override
  Future<DownloadDB?> getDownload(String mediaId) async => records[mediaId];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSettingsDao implements SettingsDAO {
  final Map<String, bool> bools = {};
  final Map<String, String> strings = {};

  @override
  Future<bool?> getSettingBool(String key, {bool? defaultValue}) async =>
      bools[key] ?? defaultValue;

  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async =>
      strings[key] ?? defaultValue;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginManager implements PluginManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePluginService implements PluginService {
  final PluginManager _manager = _FakePluginManager();
  int initializeCalls = 0;

  @override
  Future<void> initialize({String? pluginsDir}) async {
    initializeCalls++;
  }

  @override
  PluginManager get manager => _manager;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRustDownloadService implements RustDownloadService {
  final _events = StreamController<DownloadManagerEvent>.broadcast();
  bool _initialized = false;
  int initializeCalls = 0;
  bool failNextInitialize = false;
  List<DownloadTaskSnapshot> restoredSnapshots = [];
  final List<EnqueueDownloadRequest> enqueued = [];

  @override
  bool get isInitialized => _initialized;

  @override
  Stream<DownloadManagerEvent> get events => _events.stream;

  @override
  Future<void> initialize({
    required PluginManager pluginManager,
    required String stateDir,
    required String tempDir,
    int maxConcurrentTasks = 2,
  }) async {
    initializeCalls++;
    if (failNextInitialize) {
      failNextInitialize = false;
      throw StateError('temporary init failure');
    }
    _initialized = true;
  }

  @override
  Future<List<DownloadTaskSnapshot>> restoreTasks() async => restoredSnapshots;

  @override
  Future<List<DownloadTaskSnapshot>> getSnapshots() async => restoredSnapshots;

  @override
  Future<String> enqueue({required EnqueueDownloadRequest request}) async {
    enqueued.add(request);
    return 'task-${request.track.id}';
  }

  @override
  Future<void> dispose() => _events.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _track(String id, String title) => Track(
      id: id,
      title: title,
      artists: const [],
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

void main() {
  test('EQ filter order avoids integer clipping before preamp attenuation', () {
    final boost = [6.0, 4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final desktop = buildEqualizerFilterChain(
      gains: boost,
      includeFilterLimiter: true,
    );
    final fmtIdx = desktop.indexOf('aformat=sample_fmts=fltp');
    final volIdx = desktop.indexOf('volume=');
    final eqIdx = desktop.indexOf('equalizer=');
    final limIdx = desktop.indexOf('alimiter=');
    expect(fmtIdx, greaterThanOrEqualTo(0));
    expect(volIdx, greaterThan(fmtIdx));
    expect(eqIdx, greaterThan(volIdx));
    expect(limIdx, greaterThan(eqIdx));

    final androidBoost = buildEqualizerFilterChain(
      gains: boost,
      includeFilterLimiter: false,
    );
    expect(androidBoost, startsWith('format=format=floatp,lavfi=['));
    expect(androidBoost, isNot(contains('volume=')));
    expect(androidBoost, isNot(contains('alimiter')));

    final androidNoFloat = buildEqualizerFilterChain(
      gains: boost,
      includeFilterLimiter: false,
      includeFloatFormat: false,
    );
    expect(androidNoFloat, startsWith('lavfi=['));

    for (final profile in BudsPro3.values) {
      final cutOnly = buildEqualizerFilterChain(
        gains: profile.gains,
        includeFilterLimiter: false,
      );
      expect(cutOnly, startsWith('format=format=floatp,lavfi=['));
      expect(cutOnly, isNot(contains('volume=')));
      expect(cutOnly, isNot(contains('alimiter')));

      final cutOnlyNoFloat = buildEqualizerFilterChain(
        gains: profile.gains,
        includeFilterLimiter: false,
        includeFloatFormat: false,
      );
      expect(cutOnlyNoFloat, startsWith('lavfi=['));

      final desktopCutOnly = buildEqualizerFilterChain(
        gains: profile.gains,
        includeFilterLimiter: true,
      );
      expect(desktopCutOnly, contains('aformat=sample_fmts=fltp'));
      expect(desktopCutOnly, isNot(contains('volume=')));
      expect(desktopCutOnly, contains('alimiter='));
    }
  });

  test('spatial lowpass cutoffs stay below Nyquist on low sample rates', () {
    final surround8k = SpatialMode.surround.filter(88, sampleRate: 8000);
    expect(surround8k, isNot(contains('lowpass=f=6500')));
    expect(surround8k, contains('lowpass=f=3600'));
    final hp8k = SpatialMode.headphones.filter(70, sampleRate: 8000);
    expect(hp8k, contains('lowpass=f=1886'));
  });

  test('lossless selector breaks equal sample-rate ties deterministically', () {
    const cd16 = StreamSource(
      url: 'https://example.org/cd16',
      format: 'flac;bits=16;rate=44100',
      quality: Quality.lossless,
    );
    const cd24 = StreamSource(
      url: 'https://example.org/cd24',
      format: 'flac;bits=24;rate=44100',
      quality: Quality.lossless,
    );
    const hd96b32 = StreamSource(
      url: 'https://example.org/hd96b32',
      format: 'flac;bits=32;rate=96000',
      quality: Quality.lossless,
    );
    const hd96b24 = StreamSource(
      url: 'https://example.org/hd96b24',
      format: 'flac;bits=24;rate=96000',
      quality: Quality.lossless,
    );

    expect(
      StreamQualitySelector.selectPlaybackStream(
        [cd16, cd24],
        preference: AudioStreamQualityPreference.lossless,
      ),
      cd24,
    );
    expect(
      StreamQualitySelector.selectPlaybackStream(
        [hd96b32, hd96b24],
        preference: AudioStreamQualityPreference.lossless,
      ),
      hd96b24,
    );
  });

  test(
      'PlayerEngine refreshSourceInfo and outputInfo survive individual property errors',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    a.native.properties.addAll({
      'audio-codec-name': 'flac',
      'audio-params/samplerate': '96000',
      'audio-params/format': 's32p',
      'audio-params/channels': 'stereo',
      'audio-out-params/format': 'float',
      'audio-out-params/samplerate': '96000',
      'audio-out-params/channels': 'stereo',
    });
    a.native.throwOnGet.addAll(['audio-bitrate', 'current-ao']);

    await engine.openDirect(
      Uri.parse('https://example.org/hi.flac'),
      autoPlay: false,
      sourceBits: 24,
      sourceRate: 96000,
    );
    final info = await engine.refreshSourceInfo();
    expect(info, isNotNull);
    expect(info!.compactBadge, '24-bit/96 kHz FLAC');
    expect(await engine.outputInfo(), 'float / 96000 Hz / stereo');
  });

  test(
      'PlayerEngine spatial filter failure does not disable desktop soft limiter',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    for (final player in [a, b]) {
      player.native.onSetProperty = (key, value) async {
        if (key == 'af' && value.contains('asplit=')) {
          throw StateError('spatial unsupported');
        }
        return value;
      };
    }

    await engine.setSpatialMode(SpatialMode.headphones, 88);
    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(1, 6.0, immediate: true);

    expect(engine.usesFilterLimiter, isTrue);
    expect(a.native.properties['af'], contains('alimiter='));
    expect(a.native.properties['af'], contains('aformat=sample_fmts=fltp'));
    expect(a.native.properties['af'], isNot(contains('asplit=')));
  });

  test(
      'PlayerEngine retries without format=format=floatp if rejected on Android mode',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    for (final player in [a, b]) {
      player.native.onSetProperty = (key, value) async {
        if (key == 'af' && value.contains('format=format=floatp')) {
          throw StateError('format filter unsupported');
        }
        return value;
      };
    }

    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(0, 6.0, immediate: true);

    expect(a.native.properties['af'], startsWith('lavfi=[equalizer='));
    expect(a.native.properties['af'], isNot(contains('format=format=floatp')));
    expect(engine.eqPreampDb, lessThan(-5.0));
  });

  test(
      'PlayerEngine ignores stale attenuated volume echoes when disabling boosted EQ',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    await engine.setVolume(1.0);
    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(5, 6.0, immediate: true);
    final attenuated = a.setVolumeCalls.last;
    expect(attenuated, closeTo(79.43, 0.5));
    expect(engine.volume, 1.0);

    a.deferNextSetVolume = true;
    b.deferNextSetVolume = true;
    final disableFuture = engine.setEqualizerEnabled(false);
    await Future<void>.delayed(Duration.zero);
    // Simulate a late attenuated echo arriving before restore completes.
    a.emitVolume(attenuated);
    await Future<void>.delayed(Duration.zero);
    expect(engine.volume, 1.0);

    a.pendingSetVolume?.complete();
    b.pendingSetVolume?.complete();
    await disableFuture;
    expect(engine.volume, 1.0);
    expect(a.setVolumeCalls.last, 100.0);
  });

  test(
      'PlayerEngine clears previous source badge on activatePreloaded',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    a.native.properties.addAll({
      'audio-codec-name': 'opus',
      'audio-bitrate': '128000',
      'audio-params/samplerate': '48000',
    });
    await engine.openDirect(
      Uri.parse('https://example.org/a.opus'),
      autoPlay: true,
    );
    await engine.refreshSourceInfo();
    expect(engine.sourceInfo?.compactBadge, '128 kbps Opus');

    // Standby player has no metadata yet.
    expect(
      await engine.preloadNext(
        Uri.parse('https://example.org/b.flac'),
        sourceBits: 24,
        sourceRate: 96000,
      ),
      isTrue,
    );
    await engine.activatePreloaded(autoPlay: true);
    expect(engine.sourceInfo, isNull);

    b.native.properties.addAll({
      'audio-codec-name': 'flac',
      'audio-params/samplerate': '96000',
      'audio-params/format': 's32p',
    });
    final nextInfo = await engine.refreshSourceInfo();
    expect(nextInfo?.compactBadge, '24-bit/96 kHz FLAC');
  });

  test(
      'PlayerEngine preserves sourceBits and sourceRate for pending preload during crossfade',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    a.native.properties.addAll({
      'audio-codec-name': 'flac',
      'audio-params/samplerate': '96000',
      'audio-params/format': 's32p',
    });
    await engine.openDirect(
      Uri.parse('https://example.org/a.flac'),
      autoPlay: true,
      sourceBits: 24,
      sourceRate: 96000,
    );
    expect(
      await engine.preloadNext(
        Uri.parse('https://example.org/b.flac'),
        sourceBits: 16,
        sourceRate: 44100,
      ),
      isTrue,
    );
    expect(
      await engine.crossfadeToPreloaded(const Duration(milliseconds: 200)),
      isA<EngineSuccess>(),
    );
    // While fading out (player A is now standby), queueing track C must not
    // overwrite A's hint and must forward C's hint once fade completes.
    expect(
      await engine.preloadNext(
        Uri.parse('https://example.org/c.flac'),
        sourceBits: 24,
        sourceRate: 192000,
      ),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    a.native.properties.addAll({
      'audio-codec-name': 'flac',
      'audio-params/samplerate': '192000',
      'audio-params/format': 's32p',
    });
    await engine.activatePreloaded(autoPlay: true);
    final infoC = await engine.refreshSourceInfo();
    expect(infoC?.compactBadge, '24-bit/192 kHz FLAC');
  });

  test(
      'PlayerEngine applies ReplayGain with 0 dB fallback for untagged streams',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    await engine.setReplayGainMode(ReplayGainMode.track);
    for (final player in [a, b]) {
      expect(player.native.properties['replaygain'], 'track');
      expect(player.native.properties['replaygain-preamp'], '0');
      expect(player.native.properties['replaygain-clip'], 'no');
      expect(player.native.properties['replaygain-fallback'], '0');
    }

    await engine.setReplayGainMode(ReplayGainMode.album);
    for (final player in [a, b]) {
      expect(player.native.properties['replaygain'], 'album');
      expect(player.native.properties['replaygain-fallback'], '0');
    }

    await engine.setReplayGainMode(ReplayGainMode.off);
    for (final player in [a, b]) {
      expect(player.native.properties['replaygain'], 'no');
      expect(player.native.properties['replaygain-fallback'], '0');
    }
  });

  test(
      'PlayerEngine flips filter limiter unavailable only when stripping limiter succeeds',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    // First: transient failure on all af writes must NOT disable soft limiter.
    for (final player in [a, b]) {
      player.native.onSetProperty = (key, value) async {
        if (key == 'af') throw StateError('transient af error');
        return value;
      };
    }
    await engine.setSpatialMode(SpatialMode.headphones, 88);
    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(1, 6.0, immediate: true);
    expect(engine.usesFilterLimiter, isTrue);

    // Second: rejecting only alimiter succeeds without limiter while keeping spatial.
    for (final player in [a, b]) {
      player.native.onSetProperty = (key, value) async {
        if (key == 'af' && value.contains('alimiter=')) {
          throw StateError('alimiter missing');
        }
        return value;
      };
    }
    await engine.setEqualizerBandGain(1, 6.0, immediate: true);
    expect(engine.usesFilterLimiter, isFalse);
    expect(a.native.properties['af'], contains('asplit='));
    expect(a.native.properties['af'], isNot(contains('alimiter=')));
    expect(a.setVolumeCalls.last, closeTo(79.43, 0.5));
  });

  test(
      'PlayerEngine prefers decoded libmpv sample rate over stale plugin hint on EQ updates',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    await engine.setSpatialMode(SpatialMode.headphones, 88);
    await engine.openDirect(
      Uri.parse('https://example.org/track.flac'),
      autoPlay: false,
      sourceRate: 44100,
    );
    expect(a.native.properties['af'], contains('adelay=17S'));

    a.native.properties.addAll({
      'audio-codec-name': 'flac',
      'audio-params/samplerate': '96000',
      'audio-params/format': 's32p',
    });
    await engine.refreshSourceInfo();
    expect(a.native.properties['af'], contains('adelay=37S'));

    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(0, -2.0, immediate: true);
    expect(a.native.properties['af'], contains('adelay=37S'));
    expect(a.native.properties['af'], isNot(contains('adelay=17S')));
  });

  test(
      'PlayerEngine retries without format=format=floatp for cut-only EQ when rejected',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    for (final player in [a, b]) {
      player.native.onSetProperty = (key, value) async {
        if (key == 'af' && value.contains('format=format=floatp')) {
          throw StateError('format filter unsupported');
        }
        return value;
      };
    }

    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGains(BudsPro3.balanced.gains, immediate: true);

    expect(a.native.properties['af'], startsWith('lavfi=[equalizer='));
    expect(a.native.properties['af'], isNot(contains('format=format=floatp')));
    expect(engine.eqPreampDb, 0.0);
  });

  test(
      'PlayerEngine degrades filter limiter on lazy libmpv audio filter failure',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine = PlayerEngine(playerA: a, playerB: b, useFilterLimiter: true);
    addTearDown(engine.dispose);

    await engine.setEqualizerEnabled(true);
    await engine.setEqualizerBandGain(5, 6.0, immediate: true);
    expect(engine.usesFilterLimiter, isTrue);
    expect(a.native.properties['af'], contains('alimiter='));

    a.native.properties['idle-active'] = 'no';
    a.emitError('Audio filter initialized failed!');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(engine.usesFilterLimiter, isFalse);
    expect(a.native.properties['af'], startsWith('format=format=floatp,lavfi=['));
    expect(a.native.properties['af'], isNot(contains('alimiter=')));
    expect(a.setVolumeCalls.last, closeTo(79.43, 0.5));
  });

  test(
      'PlayerEngine restores preamp marker when setVolume throws so later EQ retries attenuation',
      () async {
    final a = _FakePlayer();
    final b = _FakePlayer();
    final engine =
        PlayerEngine(playerA: a, playerB: b, useFilterLimiter: false);
    addTearDown(engine.dispose);

    await engine.setEqualizerEnabled(true);
    a.throwNextSetVolume = true;
    await engine.setEqualizerBandGain(5, 6.0, immediate: true);
    // First boosted attempt threw; re-applying EQ must still retry setVolume on player A.
    final callsAfterFailure = a.setVolumeCalls.length;
    await engine.setEqualizerBandGain(5, 6.0, immediate: true);
    expect(a.setVolumeCalls.length, greaterThan(callsAfterFailure));
    expect(a.setVolumeCalls.last, closeTo(79.43, 0.5));
  });

  test(
      'native libmpv applies cut-only EQ on s16 WAV and s32 FLAC and keeps untagged ReplayGain at unity',
      () async {
    final lib = Platform.environment['MPV_TEST_LIBRARY'];
    if (lib == null) return;
    MediaKit.ensureInitialized(libmpv: lib);
    final temp = await Directory.systemTemp.createTemp('audio_sig_');
    try {
      const sampleRate = 44100;
      const frames = sampleRate;
      const dataLen = frames * 4;
      final wavBytes = Uint8List(44 + dataLen);
      final bd = ByteData.sublistView(wavBytes);
      wavBytes.setAll(0, 'RIFF'.codeUnits);
      wavBytes.setAll(8, 'WAVEfmt '.codeUnits);
      wavBytes.setAll(36, 'data'.codeUnits);
      bd.setUint32(4, 36 + dataLen, Endian.little);
      bd.setUint32(16, 16, Endian.little);
      bd.setUint16(20, 1, Endian.little);
      bd.setUint16(22, 2, Endian.little);
      bd.setUint32(24, sampleRate, Endian.little);
      bd.setUint32(28, sampleRate * 4, Endian.little);
      bd.setUint16(32, 4, Endian.little);
      bd.setUint16(34, 16, Endian.little);
      bd.setUint32(40, dataLen, Endian.little);
      for (var i = 0; i < frames; i++) {
        final s = (math.sin(2 * math.pi * 250 * i / sampleRate) * 0.5 * 32767)
            .round();
        bd.setInt16(44 + i * 4, s, Endian.little);
        bd.setInt16(44 + i * 4 + 2, s, Endian.little);
      }
      final wav = File('${temp.path}/s250.wav')..writeAsBytesSync(wavBytes);

      double readFloatRms(File f) {
        final bytes = f.readAsBytesSync();
        final view = ByteData.sublistView(bytes);
        var offset = 12;
        var dataOffset = 44;
        var sz = bytes.length - 44;
        while (offset + 8 <= bytes.length) {
          final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
          final chunkSz = view.getUint32(offset + 4, Endian.little);
          if (id == 'data') {
            dataOffset = offset + 8;
            sz = math.min(chunkSz, bytes.length - dataOffset);
            break;
          }
          offset += 8 + chunkSz;
        }
        final count = sz ~/ 4;
        var sumSq = 0.0;
        for (var i = 0; i < count; i++) {
          final v = view.getFloat32(dataOffset + i * 4, Endian.little);
          sumSq += v * v;
        }
        return math.sqrt(sumSq / count);
      }

      Future<double> renderRms(
        File input,
        String tag, {
        String af = '',
        String rg = 'no',
      }) async {
        final out = File('${temp.path}/$tag.wav');
        final p = Player();
        try {
          final native = p.platform as NativePlayer;
          await native.setProperty('ao', 'pcm');
          await native.setProperty('ao-pcm-file', out.path);
          await native.setProperty('ao-pcm-waveheader', 'yes');
          await native.setProperty('audio-format', 'float');
          await native.setProperty('replaygain', rg);
          await native.setProperty('replaygain-preamp', '0');
          await native.setProperty('replaygain-clip', 'no');
          await native.setProperty('replaygain-fallback', '0');
          if (af.isNotEmpty) await native.setProperty('af', af);
          await p.open(Media(input.uri.toString()), play: true);
          await p.stream.completed
              .firstWhere((c) => c)
              .timeout(const Duration(seconds: 5));
        } finally {
          await p.dispose();
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return readFloatRms(out);
      }

      final cutChain = buildEqualizerFilterChain(
        gains: [0.0, 0.0, 0.0, -4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        includeFilterLimiter: false,
      );
      final baseWav = await renderRms(wav, 'wav_base');
      final eqWav = await renderRms(wav, 'wav_eq', af: cutChain);
      final rgWav = await renderRms(wav, 'wav_rg', rg: 'track');
      expect(20 * math.log(eqWav / baseWav) / math.ln10, closeTo(-4.0, 0.25));
      expect(20 * math.log(rgWav / baseWav) / math.ln10, closeTo(0.0, 0.05));

      final flac24 = File('${temp.path}/s250_24.flac');
      try {
        final ff = await Process.run('ffmpeg', [
          '-y',
          '-i',
          wav.path,
          '-sample_fmt',
          's32',
          '-bits_per_raw_sample',
          '24',
          flac24.path,
        ]);
        if (ff.exitCode == 0 && await flac24.exists()) {
          final baseFlac = await renderRms(flac24, 'flac_base');
          final eqFlac = await renderRms(flac24, 'flac_eq', af: cutChain);
          expect(
            20 * math.log(eqFlac / baseFlac) / math.ln10,
            closeTo(-4.0, 0.25),
          );
        }
      } on ProcessException {
        // ffmpeg not installed on host; WAV coverage above still runs.
      }
    } finally {
      await temp.delete(recursive: true);
    }
  },
      skip: Platform.environment['MPV_TEST_LIBRARY'] == null
          ? 'Set MPV_TEST_LIBRARY to run native libmpv signal verification.'
          : false);

  testWidgets(
      'SourceQualityBadge renders Hi-Res non-compact and falls back when refresh returns null on 320x568 viewport',
      (tester) async {
    final player = TestMusicPlayer();
    final badgeEngine = _BadgeEngine();
    badgeEngine.nextRefreshInfo = null;
    badgeEngine.sourceSubject.add(
      const SourceAudioInfo(
        codec: 'flac',
        bitrateBps: 3100000,
        sampleRate: 96000,
        format: 's32p',
        channels: 'stereo',
        explicitBits: 24,
        audioOutput: 'audiotrack',
      ),
    );
    player.engine = badgeEngine;
    final cubit = BloomeePlayerCubit(player);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await cubit.close();
      await badgeEngine.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          theme: AppTheme().defaultThemeData,
          home: const Scaffold(
            body: Center(
              child: SourceQualityBadge(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('24-bit/96 kHz FLAC'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('24-bit/96 kHz FLAC'));
    await tester.pumpAndSettle();
    expect(badgeEngine.refreshCalls, 1);
    expect(find.text('Audio Signal'), findsOneWidget);
    expect(find.textContaining('Codec: FLAC (flac)'), findsOneWidget);
    expect(find.textContaining('Bit depth: 24-bit'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Audio Signal'), findsNothing);
  });

  group('DownloaderCubit auto-cache liked tracks', () {
    late Directory tempDir;
    late File downloadedFile;
    late _FakeConnectivityCubit connectivity;
    late _FakeLibraryItemsCubit library;
    late _FakeDownloadRepository downloadRepo;
    late _FakeSettingsDao settings;
    late _FakePluginService pluginService;
    late _FakeRustDownloadService rustService;
    late List<ConnectivityResult> reportedConnectivity;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('bloomee_dl_test_');
      downloadedFile = File('${tempDir.path}/existing.flac');
      await downloadedFile.writeAsBytes([1, 2, 3]);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );

      connectivity = _FakeConnectivityCubit();
      library = _FakeLibraryItemsCubit();
      downloadRepo = _FakeDownloadRepository();
      settings = _FakeSettingsDao()
        ..strings[SettingKeys.downPathSetting] = tempDir.path
        ..strings[SettingKeys.downQuality] = '320 kbps'
        ..bools[SettingKeys.autoDownloadLiked] = false
        ..bools[SettingKeys.autoDownloadWifiOnly] = true;
      pluginService = _FakePluginService();
      rustService = _FakeRustDownloadService();
      reportedConnectivity = [ConnectivityResult.wifi];
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await library.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    DownloaderCubit createCubit() => DownloaderCubit(
          connectivityCubit: connectivity,
          libraryItemsCubit: library,
          downloadRepo: downloadRepo,
          settingsDao: settings,
          pluginService: pluginService,
          downloadService: rustService,
          connectivityCheck: () async => reportedConnectivity,
        );

    test('autoCacheLikedTrack enforces disabled, local, offline, and Wi-Fi guards',
        () async {
      final cubit = createCubit();
      addTearDown(cubit.close);
      final remote = _track('jiosaavn::1', 'Remote Song');
      final local = _track('local::abc', 'Local Song');

      // Disabled by default.
      expect(await cubit.autoCacheLikedTrack(remote), isFalse);
      expect(rustService.enqueued, isEmpty);

      // Enable auto-download, local tracks are skipped.
      settings.bools[SettingKeys.autoDownloadLiked] = true;
      expect(await cubit.autoCacheLikedTrack(local), isFalse);

      // Offline blocks auto-download.
      connectivity.state = ConnectivityState.disconnected;
      expect(await cubit.autoDownloadBlockReason(), 'No internet connection.');
      expect(await cubit.autoCacheLikedTrack(remote), isFalse);

      // Mobile data with Wi-Fi only enabled blocks auto-download.
      connectivity.state = ConnectivityState.connected;
      reportedConnectivity = [ConnectivityResult.mobile];
      expect(
        await cubit.autoDownloadBlockReason(),
        'Waiting for Wi-Fi (Wi-Fi only is enabled).',
      );
      expect(await cubit.autoCacheLikedTrack(remote), isFalse);
      expect(rustService.enqueued, isEmpty);

      // Wi-Fi allows auto-download and normalizes legacy '320 kbps' -> 'High'.
      reportedConnectivity = [ConnectivityResult.wifi];
      expect(await cubit.autoCacheLikedTrack(remote), isTrue);
      expect(rustService.enqueued, hasLength(1));
      expect(rustService.enqueued.single.preferredQuality, 'High');
      expect(rustService.enqueued.single.track.id, remote.id);

      // Disabling Wi-Fi only allows mobile data and preserves 'Lossless'.
      reportedConnectivity = [ConnectivityResult.mobile];
      settings.bools[SettingKeys.autoDownloadWifiOnly] = false;
      settings.strings[SettingKeys.downQuality] = 'Lossless';
      final remote2 = _track('bex::2', 'Lossless Song');
      expect(await cubit.autoCacheLikedTrack(remote2), isTrue);
      expect(rustService.enqueued.last.preferredQuality, 'Lossless');
    });

    test('autoCacheLikedTrack skips already downloaded and restored queued tracks',
        () async {
      settings.bools[SettingKeys.autoDownloadLiked] = true;
      downloadRepo.records['jiosaavn::done'] = DownloadDB(
        fileName: 'existing.flac',
        filePath: tempDir.path,
        lastDownloaded: DateTime.now(),
        mediaId: 'jiosaavn::done',
      );
      rustService.restoredSnapshots = [
        DownloadTaskSnapshot(
          taskId: 'restored-1',
          track: _track('jiosaavn::queued', 'Queued Song'),
          fileName: 'queued.flac',
          targetPath: '',
          tempPath: '',
          state: DownloadTaskState.downloading,
          progress: 0.4,
          bytesDownloaded: BigInt.from(1024),
        ),
      ];

      final cubit = createCubit();
      addTearDown(cubit.close);
      await Future<void>.delayed(Duration.zero);

      expect(
        await cubit.autoCacheLikedTrack(_track('jiosaavn::done', 'Done')),
        isFalse,
      );
      expect(
        await cubit.autoCacheLikedTrack(_track('jiosaavn::queued', 'Queued')),
        isFalse,
      );
      expect(rustService.enqueued, isEmpty);
    });

    test('syncLikedDownloads skips blocked mobile data and queues only eligible tracks',
        () async {
      final local = _track('local::1', 'Local');
      final done = _track('bex::done', 'Done');
      final queued = _track('bex::queued', 'Queued');
      final todo1 = _track('jiosaavn::todo1', 'Todo 1');
      final todo2 = _track('bex::todo2', 'Todo 2');
      library.likedTracks = [local, done, queued, todo1, todo2];
      downloadRepo.records[done.id] = DownloadDB(
        fileName: 'existing.flac',
        filePath: tempDir.path,
        lastDownloaded: DateTime.now(),
        mediaId: done.id,
      );
      rustService.restoredSnapshots = [
        DownloadTaskSnapshot(
          taskId: 'restored-q',
          track: queued,
          fileName: 'q.flac',
          targetPath: '',
          tempPath: '',
          state: DownloadTaskState.queued,
          progress: 0.0,
          bytesDownloaded: BigInt.zero,
        ),
      ];
      settings.strings[SettingKeys.downQuality] = 'Hi-Res';
      reportedConnectivity = [ConnectivityResult.mobile];

      final cubit = createCubit();
      addTearDown(cubit.close);

      // Blocked on mobile data when Wi-Fi only is enabled.
      expect(await cubit.syncLikedDownloads(), 0);
      expect(rustService.enqueued, isEmpty);

      // ignoreWifiOnly overrides mobile-data restriction.
      expect(await cubit.syncLikedDownloads(ignoreWifiOnly: true), 2);
      expect(
        rustService.enqueued.map((r) => r.track.id).toList(),
        [todo1.id, todo2.id],
      );
      expect(
        rustService.enqueued.every((r) => r.preferredQuality == 'Hi-Res'),
        isTrue,
      );
    });

    test('close clears onTrackLiked only when DownloaderCubit still owns it',
        () async {
      final cubit = createCubit();
      expect(library.onTrackLiked, isNotNull);
      await cubit.close();
      expect(library.onTrackLiked, isNull);

      final cubit2 = createCubit();
      void custom(Track _) {}
      library.onTrackLiked = custom;
      await cubit2.close();
      expect(library.onTrackLiked, same(custom));
    });

    test(
        'autoCacheLikedTrack and syncLikedDownloads deduplicate before async taskUpdated events arrive',
        () async {
      settings.bools[SettingKeys.autoDownloadLiked] = true;
      final cubit = createCubit();
      addTearDown(cubit.close);

      final dup = _track('jiosaavn::dup', 'Duplicate Song');
      // Concurrent calls before enqueue returns.
      final concurrent = await Future.wait([
        cubit.autoCacheLikedTrack(dup),
        cubit.autoCacheLikedTrack(dup),
      ]);
      expect(concurrent.where((ok) => ok), hasLength(1));
      // Sequential immediate call with zero taskUpdated events emitted.
      expect(await cubit.autoCacheLikedTrack(dup), isFalse);
      expect(rustService.enqueued, hasLength(1));

      // Duplicate track IDs inside Liked playlist enqueue only once.
      final todo = _track('bex::once', 'Once Song');
      library.likedTracks = [dup, todo, todo];
      expect(await cubit.syncLikedDownloads(), 1);
      expect(
        rustService.enqueued.map((r) => r.track.id).toList(),
        [dup.id, todo.id],
      );
    });

    test('blocked syncLikedDownloads does not initialize download service',
        () async {
      rustService.failNextInitialize = true;
      reportedConnectivity = [ConnectivityResult.mobile];
      final cubit = createCubit();
      addTearDown(cubit.close);
      await Future<void>.delayed(Duration.zero);
      final callsAfterFailedWarmup = rustService.initializeCalls;

      expect(await cubit.syncLikedDownloads(), 0);
      expect(rustService.initializeCalls, callsAfterFailedWarmup);
    });
  });

  testWidgets('SourceQualityBadge renders and opens dialog on 320x568 viewport',
      (tester) async {
    final player = TestMusicPlayer();
    final badgeEngine = _BadgeEngine();
    badgeEngine.sourceSubject.add(
      const SourceAudioInfo(
        codec: 'opus',
        bitrateBps: 128000,
        sampleRate: 48000,
        format: 'floatp',
        channels: 'stereo',
        audioOutput: 'audiotrack',
      ),
    );
    player.engine = badgeEngine;
    final cubit = BloomeePlayerCubit(player);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await cubit.close();
      await badgeEngine.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: MaterialApp(
          theme: AppTheme().defaultThemeData,
          home: const Scaffold(
            body: Center(
              child: SourceQualityBadge(compact: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('128 kbps Opus'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('128 kbps Opus'));
    await tester.pumpAndSettle();
    expect(badgeEngine.refreshCalls, 1);
    expect(find.text('Audio Signal'), findsOneWidget);
    expect(find.textContaining('Codec: FLAC (flac)'), findsOneWidget);
    expect(find.textContaining('Bitrate: 3100 kbps'), findsOneWidget);
    expect(find.textContaining('Bit depth: 24-bit'), findsOneWidget);
    expect(find.textContaining('Sample rate: 96 kHz (96000 Hz)'), findsOneWidget);
    expect(find.textContaining('Output backend: audiotrack'), findsOneWidget);
    expect(find.textContaining('float / 96000 Hz / stereo (audiotrack)'),
        findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Audio Signal'), findsNothing);
  });
}
