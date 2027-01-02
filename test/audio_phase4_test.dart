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
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

class _FakeNativePlayer implements NativePlayer {
  final Map<String, String> properties = {};
  final List<(String key, String value)> setCalls = [];
  Future<void> Function(String property, String value)? onSetProperty;
  String Function(String property)? onGetProperty;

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
    if (onSetProperty != null) {
      await onSetProperty!(property, value);
    }
    properties[property] = value;
  }

  @override
  Future<String> getProperty(
    String property, {
    bool waitForInitialization = true,
  }) async {
    if (onGetProperty != null) {
      return onGetProperty!(property);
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
  int stopCalls = 0;
  final List<String> openedUris = [];
  Future<void> Function(Playable playable, bool play)? onOpen;

  void emitDiagnostic(String message) => _error.add(message);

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
        const Stream.empty(),
        _playing.stream,
        _completed.stream,
        _position.stream,
        _duration.stream,
        _volume.stream,
        const Stream.empty(),
        const Stream.empty(),
        _buffering.stream,
        const Stream.empty(),
        _buffer.stream,
        const Stream.empty(),
        const Stream.empty(),
        _audioParams.stream,
        const Stream.empty(),
        _audioBitrate.stream,
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        const Stream.empty(),
        _error.stream,
      );

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    if (playable is Media) {
      openedUris.add(playable.uri);
    }
    if (onOpen != null) {
      await onOpen!(playable, play);
    }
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
    stopCalls++;
    _playing.add(false);
  }

  @override
  Future<void> setVolume(double volume) async {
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

class _FakeSettingsRepository implements SettingsRepository {
  final Map<String, String> strings;
  final Map<String, bool> bools;
  final List<(String key, String value)> putStrCalls = [];
  final List<(String key, bool value)> putBoolCalls = [];
  Future<void> Function(String key, String value)? onPutSettingStr;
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
    putStrCalls.add((key, value));
    if (onPutSettingStr != null) {
      await onPutSettingStr!(key, value);
    }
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

class _RecordingEngine extends TestPlayerEngine {
  SpatialMode _spatialMode = SpatialMode.off;
  int _headRadius = 88;
  final BehaviorSubject<DesktopExclusiveStatus> _exclusive =
      BehaviorSubject.seeded(DesktopExclusiveStatus.off);

  @override
  SpatialMode get spatialMode => _spatialMode;

  @override
  set spatialMode(SpatialMode value) => _spatialMode = value;

  @override
  int get headRadius => _headRadius;

  @override
  set headRadius(int value) => _headRadius = value;

  @override
  DesktopExclusiveStatus get desktopExclusiveStatus => _exclusive.value;

  @override
  Stream<DesktopExclusiveStatus> get desktopExclusiveStatusStream =>
      _exclusive.stream;

  void emitExclusive(DesktopExclusiveStatus status) => _exclusive.add(status);

  Future<void> closeExclusive() => _exclusive.close();
}

class _RecordingMusicPlayer extends TestMusicPlayer {
  final List<(bool enabled, bool persist)> autoGaplessCalls = [];
  final List<(ResamplerQuality quality, bool persist)> resamplerCalls = [];
  final List<(bool enabled, bool persist)> exclusiveCalls = [];
  final _RecordingEngine recordingEngine = _RecordingEngine();

  _RecordingMusicPlayer() {
    engine = recordingEngine;
  }

  @override
  Future<void> configureAutoGapless(
    bool enabled, {
    bool persist = false,
  }) async {
    autoGaplessCalls.add((enabled, persist));
  }

  @override
  Future<void> configureResamplerQuality(
    ResamplerQuality quality, {
    bool persist = false,
  }) async {
    resamplerCalls.add((quality, persist));
  }

  @override
  Future<bool> configureDesktopAudioExclusive(
    bool enabled, {
    bool persist = false,
  }) async {
    exclusiveCalls.add((enabled, persist));
    recordingEngine.emitExclusive(
      DesktopExclusiveStatus(requested: enabled, engaged: enabled),
    );
    return enabled;
  }

  @override
  Future<void> closeStreams() async {
    await recordingEngine.closeExclusive();
    await super.closeStreams();
  }
}

class _FakePlayerCubit extends Cubit<BloomeePlayerState>
    implements BloomeePlayerCubit {
  @override
  final _RecordingMusicPlayer bloomeePlayer;

  _FakePlayerCubit(this.bloomeePlayer) : super(BloomeePlayerInitial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _track({
  required String id,
  String title = 'Track',
  List<String> artists = const [],
  AlbumSummary? album,
}) =>
    Track(
      id: id,
      title: title,
      artists: [
        for (final name in artists) ArtistSummary(id: 'a_$name', name: name),
      ],
      album: album,
      thumbnail: const Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );

AlbumSummary _album({
  required String id,
  required String title,
  List<String> artists = const [],
}) =>
    AlbumSummary(
      id: id,
      title: title,
      artists: [
        for (final name in artists) ArtistSummary(id: 'aa_$name', name: name),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 4 — Album-aware Auto-Gapless helpers', () {
    test('matches exact album.id within same plugin and rejects cross-plugin collisions',
        () {
      final a = _track(
        id: 'ytmusic::t1',
        album: _album(id: 'ytmusic::alb_42', title: 'Side A'),
      );
      final b = _track(
        id: 'ytmusic::t2',
        album: _album(id: 'ytmusic::alb_42', title: 'Side A'),
      );
      expect(isSameAlbumTransition(a, b), isTrue);

      // Numeric IDs scoped to different track plugins must NOT collide.
      final p1 = _track(
        id: 'ytmusic::t1',
        album: _album(id: '123', title: 'Live'),
      );
      final p2 = _track(
        id: 'jiosaavn::t2',
        album: _album(id: '123', title: 'Live'),
      );
      expect(isSameAlbumTransition(p1, p2), isFalse);

      // Same plain numeric album.id on the same plugin matches.
      final p1Next = _track(
        id: 'ytmusic::t2',
        album: _album(id: '123', title: 'Live'),
      );
      expect(isSameAlbumTransition(p1, p1Next), isTrue);

      // Composite album IDs with empty localId are rejected.
      final emptyLocal1 = _track(
        id: 'ytmusic::t1',
        album: _album(id: 'ytmusic::  ', title: 'Live'),
      );
      final emptyLocal2 = _track(
        id: 'ytmusic::t2',
        album: _album(id: 'ytmusic::  ', title: 'Live'),
      );
      expect(isSameAlbumTransition(emptyLocal1, emptyLocal2), isFalse);

      // Malformed composite album IDs with empty pluginId ('::123') must not
      // match across plugins, mixed prefixes, or unprefixed tracks.
      final emptyPluginYt = _track(
        id: 'ytmusic::t1',
        album: _album(id: '::123', title: 'Live'),
      );
      final emptyPluginJio = _track(
        id: 'jiosaavn::t2',
        album: _album(id: '::123', title: 'Live'),
      );
      final emptyPluginPlain1 = _track(
        id: 'plain_t1',
        album: _album(id: '::123', title: 'Live'),
      );
      final emptyPluginPlain2 = _track(
        id: 'plain_t2',
        album: _album(id: '::123', title: 'Live'),
      );
      final emptyPluginYt2 = _track(
        id: 'ytmusic::t2',
        album: _album(id: '::123', title: 'Live'),
      );
      expect(isSameAlbumTransition(emptyPluginYt, emptyPluginJio), isFalse);
      expect(isSameAlbumTransition(emptyPluginYt, emptyPluginPlain2), isFalse);
      expect(
        isSameAlbumTransition(emptyPluginPlain1, emptyPluginPlain2),
        isFalse,
      );
      expect(isSameAlbumTransition(emptyPluginYt, emptyPluginYt2), isTrue);

      // Mixed prefixed/unprefixed track IDs sharing plain album.id are rejected.
      final mixedPlain = _track(
        id: 'plain_t2',
        album: _album(id: '123', title: 'Live'),
      );
      expect(isSameAlbumTransition(p1, mixedPlain), isFalse);

      // Distinct album IDs do not match even if titles & artists match.
      final stdEd = _track(
        id: 'ytmusic::t1',
        artists: const ['Pink Floyd'],
        album: _album(id: 'ytmusic::std', title: 'Animals'),
      );
      final dlxEd = _track(
        id: 'ytmusic::t2',
        artists: const ['Pink Floyd'],
        album: _album(id: 'ytmusic::dlx', title: 'Animals'),
      );
      expect(isSameAlbumTransition(stdEd, dlxEd), isFalse);
    });

    test('falls back to normalized title + overlapping artist and guards Greatest Hits',
        () {
      final queen1 = _track(
        id: 'local::1',
        artists: const ['Queen'],
        album: _album(id: '', title: '  Greatest Hits  '),
      );
      final queen2 = _track(
        id: 'local::2',
        album: _album(
          id: '',
          title: 'greatest hits',
          artists: const [' queen '],
        ),
      );
      final abba = _track(
        id: 'local::3',
        artists: const ['ABBA'],
        album: _album(id: '', title: 'Greatest Hits'),
      );
      expect(isSameAlbumTransition(queen1, queen2), isTrue);
      expect(isSameAlbumTransition(queen1, abba), isFalse);

      // Missing artist overlap on fallback returns false.
      final noArtist = _track(
        id: 'local::4',
        album: _album(id: '', title: 'Greatest Hits'),
      );
      expect(isSameAlbumTransition(queen1, noArtist), isFalse);

      // Generic 'Various Artists' must not cause unrelated Greatest Hits collisions.
      final va1 = _track(
        id: 'local::5',
        album: _album(
          id: '',
          title: 'Greatest Hits',
          artists: const ['Various Artists'],
        ),
      );
      final va2 = _track(
        id: 'local::6',
        album: _album(
          id: '',
          title: 'Greatest Hits',
          artists: const ['various artists'],
        ),
      );
      final vaQueen = _track(
        id: 'local::7',
        artists: const ['Queen'],
        album: _album(
          id: '',
          title: 'Greatest Hits',
          artists: const ['Various Artists'],
        ),
      );
      final vaAbba = _track(
        id: 'local::8',
        artists: const ['ABBA'],
        album: _album(
          id: '',
          title: 'Greatest Hits',
          artists: const ['Various Artists'],
        ),
      );
      expect(isSameAlbumTransition(va1, va2), isFalse);
      expect(isSameAlbumTransition(vaQueen, vaAbba), isFalse);
    });

    test('rejects null/empty albums, loop-one, and honors autoGapless/shuffle',
        () {
      final noAlbum = _track(id: 't1');
      final blankAlbum = _track(
        id: 't2',
        album: _album(id: '   ', title: '   '),
      );
      final a1 = _track(
        id: 'yt::1',
        album: _album(id: 'yt::a', title: 'Dark Side'),
      );
      final a2 = _track(
        id: 'yt::2',
        album: _album(id: 'yt::a', title: 'Dark Side'),
      );
      final b1 = _track(
        id: 'yt::3',
        album: _album(id: 'yt::b', title: 'Wish You Were Here'),
      );

      expect(isSameAlbumTransition(null, a2), isFalse);
      expect(isSameAlbumTransition(a1, null), isFalse);
      expect(isSameAlbumTransition(noAlbum, blankAlbum), isFalse);
      expect(isSameAlbumTransition(blankAlbum, noAlbum), isFalse);
      expect(isSameAlbumTransition(a1, a1), isFalse); // loop-one

      expect(
        shouldSuppressCrossfadeForAlbum(
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: a2,
        ),
        isTrue,
      );
      expect(
        shouldSuppressCrossfadeForAlbum(
          autoGapless: true,
          shuffleEnabled: true,
          current: a1,
          next: a2,
        ),
        isFalse,
      );
      expect(
        shouldSuppressCrossfadeForAlbum(
          autoGapless: false,
          shuffleEnabled: false,
          current: a1,
          next: a2,
        ),
        isFalse,
      );
      expect(
        shouldSuppressCrossfadeForAlbum(
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: b1,
        ),
        isFalse,
      );
    });

    test('both BloomeeMusicPlayer crossfade trigger helpers suppress same-album transitions',
        () {
      final a1 = _track(
        id: 'yt::1',
        album: _album(id: 'yt::album1', title: 'Random Access Memories'),
      );
      final a2 = _track(
        id: 'yt::2',
        album: _album(id: 'yt::album1', title: 'Random Access Memories'),
      );
      final other = _track(
        id: 'yt::3',
        album: _album(id: 'yt::album2', title: 'Discovery'),
      );

      // Site 1: canStartCrossfade
      expect(
        BloomeeMusicPlayer.canStartCrossfadeForQueue(
          playRequested: true,
          isLoadingTrack: false,
          canActivateNext: true,
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: a2,
        ),
        isFalse,
      );
      expect(
        BloomeeMusicPlayer.canStartCrossfadeForQueue(
          playRequested: true,
          isLoadingTrack: false,
          canActivateNext: true,
          autoGapless: true,
          shuffleEnabled: true,
          current: a1,
          next: a2,
        ),
        isTrue,
      );
      expect(
        BloomeeMusicPlayer.canStartCrossfadeForQueue(
          playRequested: true,
          isLoadingTrack: false,
          canActivateNext: true,
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: other,
        ),
        isTrue,
      );

      // Site 2: _doPlay transition decision
      expect(
        BloomeeMusicPlayer.canCrossfadeTransition(
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: a2,
          hasFadeSource: true,
          crossfadeDuration: const Duration(seconds: 3),
          playRequested: true,
        ),
        isFalse,
      );
      expect(
        BloomeeMusicPlayer.canCrossfadeTransition(
          autoGapless: true,
          shuffleEnabled: true,
          current: a1,
          next: a2,
          hasFadeSource: true,
          crossfadeDuration: const Duration(seconds: 3),
          playRequested: true,
        ),
        isTrue,
      );
      expect(
        BloomeeMusicPlayer.canCrossfadeTransition(
          autoGapless: true,
          shuffleEnabled: false,
          current: a1,
          next: other,
          hasFadeSource: true,
          crossfadeDuration: const Duration(seconds: 3),
          playRequested: true,
        ),
        isTrue,
      );
      expect(
        BloomeeMusicPlayer.canCrossfadeTransition(
          autoGapless: false,
          shuffleEnabled: false,
          current: a1,
          next: a2,
          hasFadeSource: true,
          crossfadeDuration: Duration.zero,
          playRequested: true,
        ),
        isFalse,
      );
    });
  });

  group('Phase 4 — ResamplerQuality & gapless-audio isolation', () {
    test('standard default leaves resampler properties untouched and sets gapless-audio=yes',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);
      await Future<void>.delayed(Duration.zero);

      expect(a.native.properties['gapless-audio'], 'yes');
      expect(b.native.properties['gapless-audio'], 'yes');
      expect(
        a.native.setCalls.any((c) => c.$1.contains('resample') || c.$1 == 'audio-swresample-o'),
        isFalse,
      );
      expect(a.native.properties['network-timeout'], '15');
      expect(a.native.properties['replaygain'], 'no');
    });

    test('failed gapless-audio or resampler writes never skip network-timeout, stream-lavf-o, or ReplayGain',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      for (final p in [a, b]) {
        p.native.onSetProperty = (key, value) async {
          if (key == 'gapless-audio' ||
              key == 'audio-resample-filter-size' ||
              key == 'audio-resample-cutoff') {
            throw StateError('Unsupported option: $key');
          }
        };
      }
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: false,
        initialResamplerQuality: ResamplerQuality.high,
      );
      addTearDown(engine.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      for (final p in [a, b]) {
        expect(p.native.properties['network-timeout'], '15');
        expect(
          p.native.properties['stream-lavf-o'],
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
        );
        expect(p.native.properties['replaygain'], 'no');
        expect(p.native.properties['replaygain-fallback'], '0');
      }
    });

    test('Android never writes resampler=soxr even when ResamplerQuality.soxr is requested',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: false,
      );
      addTearDown(engine.dispose);

      await engine.setResamplerQuality(ResamplerQuality.soxr);

      expect(engine.effectiveResamplerQuality, ResamplerQuality.high);
      for (final p in [a, b]) {
        expect(
          p.native.setCalls.any((c) => c.$2.contains('soxr')),
          isFalse,
        );
        expect(p.native.properties['audio-resample-filter-size'], '32');
        expect(p.native.properties['audio-resample-cutoff'], '0.95');
      }
    });

    test('desktop soxr writes option, degrades once on lazy diagnostic error, and keeps playback alive',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      await engine.setResamplerQuality(ResamplerQuality.soxr);
      expect(
        a.native.properties['audio-swresample-o'],
        'resampler=soxr,precision=20',
      );
      expect(
        b.native.properties['audio-swresample-o'],
        'resampler=soxr,precision=20',
      );

      final result = await engine.openDirect(
        Uri.parse('https://example.com/track.flac'),
      );
      expect(result, isA<EngineSuccess>());
      a.native.properties['idle-active'] = 'no';

      // Emit lazy libsoxr error; engine must fall back cleanly ONCE without failing playback.
      a.emitDiagnostic('Option audio-swresample-o: soxr resampler unavailable');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(engine.soxrUnavailable, isTrue);
      expect(engine.effectiveResamplerQuality, ResamplerQuality.high);
      expect(engine.state, isNot(EngineState.error));
      expect(a.native.properties['audio-swresample-o'], '');
      expect(a.native.properties['audio-resample-filter-size'], '32');
      expect(a.native.properties['audio-resample-cutoff'], '0.95');
      expect(b.native.properties['audio-swresample-o'], '');
      expect(b.native.properties['audio-resample-filter-size'], '32');
      expect(b.native.properties['audio-resample-cutoff'], '0.95');

      // A second diagnostic must not re-run the fallback.
      final callsBefore = a.native.setCalls.length;
      a.emitDiagnostic('soxr error again');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a.native.setCalls.length, callsBefore);

      // Switching back down to standard restores original values.
      await engine.setResamplerQuality(ResamplerQuality.standard);
      expect(a.native.properties['audio-resample-filter-size'], '16');
      expect(a.native.properties['audio-resample-cutoff'], '0');
    });

    test('desktop soxr immediate setProperty failure falls back cleanly to high',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      for (final p in [a, b]) {
        p.native.onSetProperty = (key, value) async {
          if (key == 'audio-swresample-o' && value.contains('soxr')) {
            throw StateError('no libsoxr');
          }
        };
      }
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      await engine.setResamplerQuality(ResamplerQuality.soxr);
      expect(engine.soxrUnavailable, isTrue);
      expect(engine.effectiveResamplerQuality, ResamplerQuality.high);
      expect(a.native.properties['audio-swresample-o'], '');
      expect(a.native.properties['audio-resample-filter-size'], '32');
      expect(a.native.properties['audio-resample-cutoff'], '0.95');
    });

    test('post-configuration concurrent soxr failure on one deck falls back both decks to high',
        () async {
      // Ordering 1: playerA throws immediately while playerB's async write is in flight.
      final a1 = _FakePlayer();
      final b1 = _FakePlayer();
      final engine1 = PlayerEngine(
        playerA: a1,
        playerB: b1,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine1.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a1.native.properties['gapless-audio'], 'yes');
      expect(b1.native.properties['replaygain'], 'no');

      final b1Entered = Completer<void>();
      final b1Release = Completer<void>();
      a1.native.onSetProperty = (key, value) async {
        if (key == 'audio-swresample-o' && value.contains('soxr')) {
          await b1Entered.future;
          throw StateError('libsoxr missing on deck A');
        }
      };
      b1.native.onSetProperty = (key, value) async {
        if (key == 'audio-swresample-o' && value.contains('soxr')) {
          b1Entered.complete();
          await b1Release.future;
        }
      };

      final req1 = engine1.setResamplerQuality(ResamplerQuality.soxr);
      await b1Entered.future;
      await Future<void>.delayed(Duration.zero);
      b1Release.complete();
      await req1;

      expect(engine1.soxrUnavailable, isTrue);
      expect(engine1.effectiveResamplerQuality, ResamplerQuality.high);
      for (final p in [a1, b1]) {
        expect(p.native.properties['audio-swresample-o'], '');
        expect(p.native.properties['audio-resample-filter-size'], '32');
        expect(p.native.properties['audio-resample-cutoff'], '0.95');
      }

      // Ordering 2: playerB succeeds and completes before playerA throws.
      final a2 = _FakePlayer();
      final b2 = _FakePlayer();
      final engine2 = PlayerEngine(
        playerA: a2,
        playerB: b2,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine2.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a2.native.properties['gapless-audio'], 'yes');
      expect(b2.native.properties['replaygain'], 'no');

      final b2Done = Completer<void>();
      a2.native.onSetProperty = (key, value) async {
        if (key == 'audio-swresample-o' && value.contains('soxr')) {
          await b2Done.future;
          throw StateError('libsoxr missing on deck A');
        }
      };
      b2.native.onSetProperty = (key, value) async {
        if (key == 'audio-swresample-o' && value.contains('soxr')) {
          b2Done.complete();
        }
      };

      await engine2.setResamplerQuality(ResamplerQuality.soxr);
      expect(engine2.soxrUnavailable, isTrue);
      expect(engine2.effectiveResamplerQuality, ResamplerQuality.high);
      for (final p in [a2, b2]) {
        expect(p.native.properties['audio-swresample-o'], '');
        expect(p.native.properties['audio-resample-filter-size'], '32');
        expect(p.native.properties['audio-resample-cutoff'], '0.95');
      }
    });
  });

  group('Phase 4 — Desktop audio-exclusive & double-toggle fix', () {
    test('forces standby no before active yes, suspends preload & crossfade, and cancels active fade',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final events = <String>[];
      a.native.onSetProperty = (k, v) async {
        if (k == 'audio-exclusive') events.add('A:$v');
      };
      b.native.onSetProperty = (k, v) async {
        if (k == 'audio-exclusive') events.add('B:$v');
      };

      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      engine.crossfadeDuration = const Duration(milliseconds: 250);
      await engine.openDirect(Uri.parse('https://example.com/a.flac'));
      expect(
        await engine.preloadNext(Uri.parse('https://example.com/b.flac')),
        isTrue,
      );

      final result = await engine.crossfadeToPreloaded(
        const Duration(milliseconds: 250),
      );
      expect(result, isA<EngineSuccess>());
      // After swap, B is now _active and A is _standby.
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final stopsBefore = a.stopCalls;
      events.clear();
      final engaged = await engine.setDesktopAudioExclusive(true);

      expect(engaged, isTrue);
      expect(engine.isDesktopAudioExclusiveEngaged, isTrue);
      expect(engine.desktopExclusiveStatus.engaged, isTrue);
      expect(events, ['A:no', 'B:yes']);
      expect(a.stopCalls, greaterThan(stopsBefore));
      expect(engine.crossfadeDuration, Duration.zero);
      expect(engine.suspendsPreload, isTrue);
      expect(
        await engine.preloadNext(Uri.parse('https://example.com/c.flac')),
        isFalse,
      );
      expect(b.state.volume, closeTo(100.0, 0.01));
    });

    test('HDMI reset() preserves audio-exclusive=yes on desktop active deck and no on standby',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      expect(await engine.setDesktopAudioExclusive(true), isTrue);
      expect(a.native.properties['audio-exclusive'], 'yes');
      expect(b.native.properties['audio-exclusive'], 'no');

      // Enter HDMI passthrough on active deck.
      await engine.setSpatialMode(SpatialMode.hdmi, 88);
      await engine.openDirect(
        Uri.parse('https://example.com/atmos.ec3'),
        atmos: true,
      );
      expect(a.native.properties['audio-spdif'], 'eac3,truehd');
      expect(a.native.properties['audio-exclusive'], 'yes');

      // Leave HDMI passthrough -> reset() must restore 'yes' once (not clobber to 'no').
      a.native.setCalls.clear();
      await engine.setSpatialMode(SpatialMode.off, 88);
      await engine.openDirect(Uri.parse('https://example.com/stereo.flac'));
      expect(a.native.properties['audio-spdif'], '');
      expect(a.native.properties['audio-exclusive'], 'yes');
      expect(b.native.properties['audio-exclusive'], 'no');
      expect(
        a.native.setCalls
            .where((c) => c.$1 == 'audio-exclusive' && c.$2 == 'yes')
            .length,
        1,
      );
    });

    test('error setting audio-exclusive=yes falls back cleanly to no without breaking playback',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      a.native.onSetProperty = (key, value) async {
        if (key == 'audio-exclusive' && value == 'yes') {
          throw StateError('PipeWire rejected exclusive lock');
        }
      };

      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      final engaged = await engine.setDesktopAudioExclusive(true);
      expect(engaged, isFalse);
      expect(engine.isDesktopAudioExclusiveEngaged, isFalse);
      expect(a.native.properties['audio-exclusive'], 'no');
      expect(engine.desktopExclusiveStatus.requested, isTrue);
      expect(engine.desktopExclusiveStatus.engaged, isFalse);
      expect(engine.desktopExclusiveStatus.errorMessage, isNotNull);

      final openResult =
          await engine.openDirect(Uri.parse('https://example.com/song.flac'));
      expect(openResult, isA<EngineSuccess>());
      expect(engine.state, isNot(EngineState.error));
    });

    test('Android ignores desktop audio-exclusive toggle', () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: false,
      );
      addTearDown(engine.dispose);

      final engaged = await engine.setDesktopAudioExclusive(true);
      expect(engaged, isFalse);
      expect(engine.isDesktopAudioExclusiveEngaged, isFalse);
      expect(engine.suspendsPreload, isFalse);
      expect(
        a.native.setCalls.any((c) => c.$1 == 'audio-exclusive'),
        isFalse,
      );
      expect(
        b.native.setCalls.any((c) => c.$1 == 'audio-exclusive'),
        isFalse,
      );
    });

    test('double-toggle (true -> false) during stalled standby open() stops stale standby deck',
        () async {
      // Case 1: USB bit-perfect true -> false double-toggle.
      final a1 = _FakePlayer();
      final b1 = _FakePlayer();
      final engine1 = PlayerEngine(
        playerA: a1,
        playerB: b1,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine1.dispose);

      final openEntered1 = Completer<void>();
      final releaseOpen1 = Completer<void>();
      b1.onOpen = (_, __) async {
        openEntered1.complete();
        await releaseOpen1.future;
      };

      final preloadFuture1 = engine1.preloadNext(
        Uri.parse('https://example.com/stale-usb.flac'),
      );
      await openEntered1.future;

      await engine1.setUsbBitPerfectActive(true);
      await engine1.setUsbBitPerfectActive(false);
      expect(engine1.bypassMixer, isFalse);

      final stopsBeforeRelease1 = b1.stopCalls;
      releaseOpen1.complete();

      expect(await preloadFuture1, isFalse);
      expect(engine1.isPreloaded, isFalse);
      expect(b1.stopCalls, greaterThan(stopsBeforeRelease1));

      // Case 2: Desktop exclusive true -> false double-toggle.
      final a2 = _FakePlayer();
      final b2 = _FakePlayer();
      final engine2 = PlayerEngine(
        playerA: a2,
        playerB: b2,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine2.dispose);

      final openEntered2 = Completer<void>();
      final releaseOpen2 = Completer<void>();
      b2.onOpen = (_, __) async {
        openEntered2.complete();
        await releaseOpen2.future;
      };

      final preloadFuture2 = engine2.preloadNext(
        Uri.parse('https://example.com/stale-excl.flac'),
      );
      await openEntered2.future;

      await engine2.setDesktopAudioExclusive(true);
      await engine2.setDesktopAudioExclusive(false);
      expect(engine2.suspendsPreload, isFalse);

      final stopsBeforeRelease2 = b2.stopCalls;
      releaseOpen2.complete();

      expect(await preloadFuture2, isFalse);
      expect(engine2.isPreloaded, isFalse);
      expect(b2.stopCalls, greaterThan(stopsBeforeRelease2));

      // Case 3: A newer preloadNext on the same standby deck is NOT stopped.
      final a3 = _FakePlayer();
      final b3 = _FakePlayer();
      final engine3 = PlayerEngine(
        playerA: a3,
        playerB: b3,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine3.dispose);

      final firstEntered = Completer<void>();
      final releaseFirst = Completer<void>();
      var callCount = 0;
      b3.onOpen = (_, __) async {
        callCount++;
        if (callCount == 1) {
          firstEntered.complete();
          await releaseFirst.future;
        }
      };

      final first = engine3.preloadNext(Uri.parse('https://example.com/1.flac'));
      await firstEntered.future;
      final second =
          await engine3.preloadNext(Uri.parse('https://example.com/2.flac'));
      expect(second, isTrue);

      final stopsBeforeFirstEnds = b3.stopCalls;
      releaseFirst.complete();
      expect(await first, isFalse);
      expect(b3.stopCalls, stopsBeforeFirstEnds);
      expect(engine3.isPreloaded, isTrue);
    });

    test('PROBE A: toggle OFF while _applyDesiredAudioExclusive awaits standby no never re-engages active',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      expect(await engine.setDesktopAudioExclusive(true), isTrue);
      expect(a.native.properties['audio-exclusive'], 'yes');
      expect(b.native.properties['audio-exclusive'], 'no');

      final standbyEntered = Completer<void>();
      final releaseStandby = Completer<void>();
      var gated = false;
      b.native.onSetProperty = (key, value) async {
        if (key == 'audio-exclusive' && value == 'no' && !gated) {
          gated = true;
          standbyEntered.complete();
          await releaseStandby.future;
        }
      };

      final statuses = <DesktopExclusiveStatus>[];
      final sub = engine.desktopExclusiveStatusStream.listen(statuses.add);
      addTearDown(sub.cancel);

      final openFuture =
          engine.openDirect(Uri.parse('https://example.com/probe-a.flac'));
      await standbyEntered.future;

      expect(await engine.setDesktopAudioExclusive(false), isFalse);
      await Future<void>.delayed(Duration.zero);
      statuses.clear();

      releaseStandby.complete();
      await openFuture;
      await Future<void>.delayed(Duration.zero);

      expect(a.native.properties['audio-exclusive'], isNot('yes'));
      expect(a.native.properties['audio-exclusive'], 'no');
      expect(engine.desktopExclusiveStatus.requested, isFalse);
      expect(engine.desktopExclusiveStatus.engaged, isFalse);
      expect(engine.desktopExclusiveStatus.errorMessage, isNull);
      expect(engine.isDesktopAudioExclusiveEngaged, isFalse);
      expect(engine.suspendsPreload, isFalse);
      expect(statuses, isEmpty);
    });

    test('PROBE A2: active exclusive yes error after toggle OFF does not emit stale error',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      expect(await engine.setDesktopAudioExclusive(true), isTrue);

      final activeEntered = Completer<void>();
      final releaseActive = Completer<void>();
      a.native.onSetProperty = (key, value) async {
        if (key == 'audio-exclusive' && value == 'yes') {
          activeEntered.complete();
          await releaseActive.future;
          throw StateError('stale active exclusive error');
        }
      };

      final statuses = <DesktopExclusiveStatus>[];
      final sub = engine.desktopExclusiveStatusStream.listen(statuses.add);
      addTearDown(sub.cancel);

      final openFuture =
          engine.openDirect(Uri.parse('https://example.com/probe-a2.flac'));
      await activeEntered.future;

      expect(await engine.setDesktopAudioExclusive(false), isFalse);
      await Future<void>.delayed(Duration.zero);
      statuses.clear();

      releaseActive.complete();
      await openFuture;
      await Future<void>.delayed(Duration.zero);

      expect(a.native.properties['audio-exclusive'], isNot('yes'));
      expect(engine.desktopExclusiveStatus.requested, isFalse);
      expect(engine.desktopExclusiveStatus.engaged, isFalse);
      expect(engine.desktopExclusiveStatus.errorMessage, isNull);
      expect(statuses, isEmpty);
    });

    test('toggle OFF mid-setProperty(audio-exclusive, yes) reverts yes back to no and keeps status off',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
        isDesktopPlatform: true,
      );
      addTearDown(engine.dispose);

      expect(await engine.setDesktopAudioExclusive(true), isTrue);

      final activeEntered = Completer<void>();
      final releaseActive = Completer<void>();
      a.native.onSetProperty = (key, value) async {
        if (key == 'audio-exclusive' && value == 'yes') {
          activeEntered.complete();
          await releaseActive.future;
        }
      };

      final statuses = <DesktopExclusiveStatus>[];
      final sub = engine.desktopExclusiveStatusStream.listen(statuses.add);
      addTearDown(sub.cancel);

      final openFuture =
          engine.openDirect(Uri.parse('https://example.com/mid-yes.flac'));
      await activeEntered.future;

      expect(await engine.setDesktopAudioExclusive(false), isFalse);
      await Future<void>.delayed(Duration.zero);
      statuses.clear();

      releaseActive.complete();
      await openFuture;
      await Future<void>.delayed(Duration.zero);

      expect(a.native.properties['audio-exclusive'], 'no');
      final lastExclusiveCall =
          a.native.setCalls.lastWhere((c) => c.$1 == 'audio-exclusive');
      expect(lastExclusiveCall.$2, 'no');
      expect(engine.desktopExclusiveStatus, DesktopExclusiveStatus.off);
      expect(engine.isDesktopAudioExclusiveEngaged, isFalse);
      expect(engine.suspendsPreload, isFalse);
      expect(statuses, isEmpty);
    });
  });

  group('Phase 4 — BackupSettingsPolicy & SettingsCubit', () {
    test('BackupSettingsPolicy supports and validates Phase 4 keys', () {
      expect(BackupSettingsPolicy.supports(SettingKeys.autoGapless), isTrue);
      expect(
        BackupSettingsPolicy.supports(SettingKeys.resamplerQuality),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.supports(SettingKeys.desktopAudioExclusive),
        isTrue,
      );

      expect(BackupSettingsPolicy.valid(SettingKeys.autoGapless, true), isTrue);
      expect(
        BackupSettingsPolicy.valid(SettingKeys.autoGapless, 'yes'),
        isFalse,
      );
      expect(
        BackupSettingsPolicy.valid(SettingKeys.desktopAudioExclusive, false),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.valid(SettingKeys.desktopAudioExclusive, 1),
        isFalse,
      );
      for (final validVal in [
        ResamplerQualityValues.standard,
        ResamplerQualityValues.high,
        ResamplerQualityValues.soxr,
      ]) {
        expect(
          BackupSettingsPolicy.valid(SettingKeys.resamplerQuality, validVal),
          isTrue,
        );
      }
      expect(
        BackupSettingsPolicy.valid(SettingKeys.resamplerQuality, 'ultra'),
        isFalse,
      );
    });

    test('SettingsCubit loads defaults, normalizes invalid resamplerQuality, and keeps ReplayGainFallbackLevel.off',
        () async {
      final repo = _FakeSettingsRepository(
        strings: {
          SettingKeys.downPathSetting: '/tmp/dl',
          SettingKeys.resamplerQuality: 'bogus',
        },
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.settingsReady);

      expect(cubit.state.autoGapless, isFalse);
      expect(cubit.state.resamplerQuality, ResamplerQualityValues.standard);
      expect(cubit.state.desktopAudioExclusive, isFalse);
      expect(cubit.state.replayGainFallback, ReplayGainFallbackValues.off);
      expect(ReplayGainFallbackLevel.fromStored(cubit.state.replayGainFallback),
          ReplayGainFallbackLevel.off);
    });

    test('SettingsCubit single-writer setters serialize writes and survive close() mid-write',
        () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      await cubit.stream.firstWhere((s) => s.settingsReady);

      final gate = Completer<void>();
      final entered = Completer<void>();
      repo.onPutSettingStr = (key, value) async {
        if (key == SettingKeys.resamplerQuality &&
            value == ResamplerQualityValues.high) {
          entered.complete();
          await gate.future;
        }
      };

      final firstWrite = cubit.setResamplerQuality(ResamplerQualityValues.high);
      await entered.future;
      final secondWrite = cubit.setResamplerQuality(ResamplerQualityValues.soxr);
      gate.complete();
      await Future.wait([firstWrite, secondWrite]);

      expect(cubit.state.resamplerQuality, ResamplerQualityValues.soxr);
      expect(repo.strings[SettingKeys.resamplerQuality],
          ResamplerQualityValues.soxr);

      final closeGate = Completer<void>();
      repo.onPutSettingBool = (key, value) async {
        if (key == SettingKeys.autoGapless ||
            key == SettingKeys.desktopAudioExclusive) {
          await closeGate.future;
        }
      };
      final gaplessMid = cubit.setAutoGapless(true);
      final exclusiveMid = cubit.setDesktopAudioExclusive(true);
      await Future<void>.delayed(Duration.zero);
      await cubit.close();
      closeGate.complete();
      await expectLater(Future.wait([gaplessMid, exclusiveMid]), completes);
    });
  });

  group('Phase 4 — Widget tests (320×700 & 390×844, textScaler 1.6)', () {
    for (final size in [const Size(320, 700), const Size(390, 844)]) {
      testWidgets(
        'DesktopExclusiveControls renders off/engaged/error cleanly at ${size.width.toInt()}x${size.height.toInt()} textScaler=1.6',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final statusSubject = BehaviorSubject<DesktopExclusiveStatus>.seeded(
            DesktopExclusiveStatus.off,
          );
          addTearDown(statusSubject.close);
          final toggles = <bool>[];

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.6),
              ),
              child: MaterialApp(
                theme: AppTheme().defaultThemeData,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: SettingCard(
                      children: [
                        DesktopExclusiveControls(
                          enabled: false,
                          statusStream: statusSubject.stream,
                          initialStatus: statusSubject.value,
                          onToggle: toggles.add,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.textContaining('Mutes other apps while active'),
            findsOneWidget,
          );
          expect(
            find.textContaining('EQ and ReplayGain remain active unless turned off'),
            findsOneWidget,
          );

          final tapSize = tester.getSize(find.byType(BloomeeSwitch));
          expect(tapSize.width, greaterThanOrEqualTo(48.0));
          expect(
            tester.getSize(find.byType(InkWell)).height,
            greaterThanOrEqualTo(48.0),
          );
          await tester.tap(find.text('Exclusive audio output (Desktop)'));
          expect(toggles, [true]);

          statusSubject.add(
            const DesktopExclusiveStatus(requested: true, engaged: true),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.textContaining('Exclusive audio active'), findsOneWidget);

          statusSubject.add(
            const DesktopExclusiveStatus(
              requested: true,
              engaged: false,
              errorMessage:
                  'Exclusive output unavailable on this audio backend; using shared mixer.',
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.textContaining('Exclusive output unavailable'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'PlayerSettings Resampler & Auto-gapless controls render without overflow at ${size.width.toInt()}x${size.height.toInt()} textScaler=1.6',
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

          final player = _RecordingMusicPlayer();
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

          await tester.scrollUntilVisible(
            find.text('Resampling quality'),
            200,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Resampling quality'), findsOneWidget);

          final resamplerRow = find.ancestor(
            of: find.text('Resampling quality'),
            matching: find.byType(SettingQualityChipRow),
          );
          final resamplerHigh = find.descendant(
            of: resamplerRow,
            matching: find.text(ResamplerQuality.high.label),
          );
          await tester.ensureVisible(resamplerHigh);
          await tester.pumpAndSettle();
          await tester.tap(resamplerHigh);
          await tester.pumpAndSettle();
          expect(settingsCubit.state.resamplerQuality,
              ResamplerQualityValues.high);
          expect(
            player.resamplerCalls.last,
            (ResamplerQuality.high, false),
          );

          await tester.scrollUntilVisible(
            find.text('Exclusive audio output (Desktop)'),
            200,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final exclusiveTitle = find.descendant(
            of: find.byType(DesktopExclusiveControls),
            matching: find.text('Exclusive audio output (Desktop)'),
          );
          await tester.ensureVisible(exclusiveTitle);
          await tester.pumpAndSettle();
          await tester.tap(exclusiveTitle);
          await tester.pumpAndSettle();
          expect(settingsCubit.state.desktopAudioExclusive, isTrue);
          expect(player.exclusiveCalls.last, (true, false));

          await tester.scrollUntilVisible(
            find.text('Auto-gapless for albums'),
            200,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Auto-gapless for albums'), findsOneWidget);

          final gaplessTile = find.ancestor(
            of: find.text('Auto-gapless for albums'),
            matching: find.byType(SettingToggleTile),
          );
          final gaplessSwitch = find.descendant(
            of: gaplessTile,
            matching: find.byType(BloomeeSwitch),
          );
          await tester.ensureVisible(gaplessSwitch);
          await tester.pumpAndSettle();
          await tester.tap(gaplessSwitch);
          await tester.pumpAndSettle();
          expect(settingsCubit.state.autoGapless, isTrue);
          expect(player.autoGaplessCalls.last, (true, false));
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
