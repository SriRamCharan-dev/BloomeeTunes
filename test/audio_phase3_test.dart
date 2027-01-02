import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/backup/backup_settings_policy.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/repository/backup/backup_repository.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/services/player/android_spatial.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

class _FakeNativePlayer implements NativePlayer {
  final Map<String, String> properties = {};
  final List<(String key, String value)> setCalls = [];
  Future<void> Function(String property, String value)? onSetProperty;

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
  Future<void> Function(Playable playable, bool play)? onOpen;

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

  @override
  SpatialMode get spatialMode => _spatialMode;

  @override
  set spatialMode(SpatialMode value) => _spatialMode = value;

  @override
  int get headRadius => _headRadius;

  @override
  set headRadius(int value) => _headRadius = value;
}

class _RecordingMusicPlayer extends TestMusicPlayer {
  final List<(ReplayGainFallbackLevel level, bool persist)> fallbackCalls = [];

  _RecordingMusicPlayer() {
    engine = _RecordingEngine();
  }

  @override
  Future<void> configureReplayGainFallback(
    ReplayGainFallbackLevel level, {
    bool persist = true,
  }) async {
    fallbackCalls.add((level, persist));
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spatialChannel = MethodChannel('ls.bloomee/spatial');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(spatialChannel, null);
    AndroidSpatial.setUsbBitPerfectChangedListener(null);
  });

  group('Phase 3 — UsbBitPerfectStatus & AndroidSpatial channel', () {
    test('handles null, corrupt types, and enforces honest active invariants',
        () {
      expect(
        UsbBitPerfectStatus.fromMap(null),
        UsbBitPerfectStatus.unsupported,
      );
      expect(
        UsbBitPerfectStatus.fromMap({
          'apiSupported': 'yes',
          'deviceConnected': 1,
          'supported': true,
          'active': true,
          'deviceId': '42',
          'deviceName': 99,
          'sampleRate': '48000',
          'encoding': 2,
          'supportedSampleRates': ['bad', -1, 0, 96000, 44100, 96000],
          'supportedEncodings': [123, '', '  '],
          'reason': 77,
        }),
        UsbBitPerfectStatus.unsupported,
      );

      final malformedActive = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': false,
        'active': true,
        'sampleRate': 48000,
        'encoding': 'pcm_24bit_packed',
      });
      expect(malformedActive.isEngaged, isFalse);
      expect(malformedActive.active, isFalse);
      expect(malformedActive.sampleRate, isNull);
      expect(malformedActive.encoding, isNull);

      final disconnectedActive = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': false,
        'supported': true,
        'active': true,
      });
      expect(disconnectedActive.isEngaged, isFalse);
      expect(disconnectedActive.supported, isFalse);
    });

    test('sanitizes device name, dedupes/sorts sample rates, formats copy', () {
      const baseCases = [
        (
          UsbBitPerfectStatus(apiSupported: false),
          'Requires Android 14 (API 34) or newer',
        ),
        (
          UsbBitPerfectStatus(
            apiSupported: true,
            reason: 'permission_denied',
          ),
          'Audio mixer permission unavailable',
        ),
        (
          UsbBitPerfectStatus(apiSupported: true, deviceConnected: false),
          'No bit-perfect USB DAC detected',
        ),
        (
          UsbBitPerfectStatus(
            apiSupported: true,
            deviceConnected: true,
            supported: false,
            reason: 'hal_unsupported',
          ),
          "Not supported by this device's audio HAL",
        ),
        (
          UsbBitPerfectStatus(
            apiSupported: true,
            deviceConnected: true,
            supported: true,
            active: false,
            reason: 'set_failed',
          ),
          'USB DAC refused bit-perfect mode',
        ),
        (
          UsbBitPerfectStatus(
            apiSupported: true,
            deviceConnected: true,
            supported: true,
            active: false,
          ),
          'USB DAC ready · Bit-perfect off',
        ),
      ];
      for (final (status, expected) in baseCases) {
        expect(status.statusLabel, expected);
      }

      final parsed = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'deviceId': 7,
        'deviceName': '\x1B[31mFiiO\x00 KA13\n  DAC\x1B[0m',
        'sampleRate': 44100,
        'encoding': 'PCM_24BIT_PACKED',
        'supportedSampleRates': [192000, 48000, 44100, 48000, 0, -48000, 96000],
        'supportedEncodings': ['PCM_24BIT_PACKED', 'pcm_16bit', 'pcm_24bit_packed'],
      });
      expect(parsed.isEngaged, isTrue);
      expect(parsed.deviceName, 'FiiO KA13 DAC');
      expect(parsed.supportedSampleRates, [44100, 48000, 96000, 192000]);
      expect(parsed.supportedEncodings, ['pcm_24bit_packed', 'pcm_16bit']);
      expect(
        parsed.statusLabel,
        'Active at 44.1 kHz (24-bit PCM) · FiiO KA13 DAC',
      );

      final parsedEqual = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'active': true,
        'deviceId': 7,
        'deviceName': 'FiiO KA13 DAC',
        'sampleRate': 44100,
        'encoding': 'pcm_24bit_packed',
        'supportedSampleRates': [44100, 48000, 96000, 192000],
        'supportedEncodings': ['pcm_24bit_packed', 'pcm_16bit'],
      });
      expect(parsed, equals(parsedEqual));
      expect(parsed.hashCode, equals(parsedEqual.hashCode));

      for (final (rate, enc, snippet) in [
        (48000, 'pcm_16bit', 'Active at 48 kHz (16-bit PCM)'),
        (96000, 'pcm_32bit', 'Active at 96 kHz (32-bit PCM)'),
        (192000, 'pcm_float', 'Active at 192 kHz (32-bit float)'),
      ]) {
        final s = UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: true,
          sampleRate: rate,
          encoding: enc,
        );
        expect(s.statusLabel, snippet);
      }
    });

    test('MethodChannel sends payloads and degrades safely on exceptions',
        () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(spatialChannel, (call) async {
        calls.add(call);
        if (call.method == 'usbBitPerfectStatus') {
          return {
            'apiSupported': true,
            'deviceConnected': true,
            'supported': true,
            'active': false,
            'deviceId': 12,
            'deviceName': 'USB DAC',
          };
        }
        if (call.method == 'setUsbBitPerfect') {
          return {
            'apiSupported': true,
            'deviceConnected': true,
            'supported': true,
            'active': true,
            'deviceId': 12,
            'deviceName': 'USB DAC',
            'sampleRate': 48000,
            'encoding': 'pcm_24bit_packed',
          };
        }
        return null;
      });

      final status = await AndroidSpatial.usbBitPerfectStatus();
      expect(status.deviceConnected, isTrue);
      expect(status.isEngaged, isFalse);

      final engaged = await AndroidSpatial.setUsbBitPerfect(
        enabled: true,
        sampleRate: 48000,
        channels: 2,
        encoding: 'PCM_24BIT_PACKED',
      );
      expect(engaged.isEngaged, isTrue);
      expect(calls.last.method, 'setUsbBitPerfect');
      expect(calls.last.arguments, {
        'enabled': true,
        'sampleRate': 48000,
        'channels': 2,
        'encoding': 'pcm_24bit_packed',
      });

      messenger.setMockMethodCallHandler(
        spatialChannel,
        (_) async => throw PlatformException(code: 'HAL_ERR'),
      );
      expect(
        await AndroidSpatial.usbBitPerfectStatus(),
        UsbBitPerfectStatus.unsupported,
      );
      expect(
        await AndroidSpatial.setUsbBitPerfect(enabled: true),
        UsbBitPerfectStatus.unsupported,
      );

      messenger.setMockMethodCallHandler(
        spatialChannel,
        (_) async => throw MissingPluginException('missing'),
      );
      expect(
        await AndroidSpatial.usbBitPerfectStatus(),
        UsbBitPerfectStatus.unsupported,
      );

      messenger.setMockMethodCallHandler(
        spatialChannel,
        (_) async => 'not-a-map',
      );
      expect(
        await AndroidSpatial.setUsbBitPerfect(enabled: false),
        UsbBitPerfectStatus.unsupported,
      );
    });

    test('usbBitPerfectChanged listener receives valid pushes and detaches',
        () async {
      final received = <UsbBitPerfectStatus>[];
      AndroidSpatial.setUsbBitPerfectChangedListener(received.add);

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', {
            'apiSupported': true,
            'deviceConnected': true,
            'supported': true,
            'active': true,
            'deviceId': 9,
            'sampleRate': 96000,
            'encoding': 'pcm_24bit_packed',
          }),
        ),
        (_) {},
      );
      // Malformed push is ignored safely.
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', 'bad-payload'),
        ),
        (_) {},
      );
      expect(received, hasLength(1));
      expect(received.single.isEngaged, isTrue);
      expect(received.single.sampleRate, 96000);

      AndroidSpatial.setUsbBitPerfectChangedListener(null);
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', {
            'apiSupported': true,
            'deviceConnected': false,
          }),
        ),
        (_) {},
      );
      expect(received, hasLength(1));
    });
  });

  group('Phase 3 — Backup policy, SettingsState & SettingsCubit', () {
    test('BackupSettingsPolicy validates usbBitPerfect as boolean only', () {
      expect(BackupSettingsPolicy.supports(SettingKeys.usbBitPerfect), isTrue);
      expect(
        BackupSettingsPolicy.booleanKeys,
        contains(SettingKeys.usbBitPerfect),
      );
      expect(BackupSettingsPolicy.valid(SettingKeys.usbBitPerfect, true), isTrue);
      expect(
        BackupSettingsPolicy.valid(SettingKeys.usbBitPerfect, false),
        isTrue,
      );
      expect(
        BackupSettingsPolicy.valid(SettingKeys.usbBitPerfect, 'true'),
        isFalse,
      );
      expect(BackupSettingsPolicy.valid(SettingKeys.usbBitPerfect, 1), isFalse);
      expect(
        BackupSettingsPolicy.valid(SettingKeys.usbBitPerfect, null),
        isFalse,
      );
    });

    test('SettingsInitial defaults usbBitPerfect false and copyWith/props work',
        () {
      final initial = SettingsInitial();
      expect(initial.usbBitPerfect, isFalse);

      final updated = initial.copyWith(usbBitPerfect: true);
      expect(updated.usbBitPerfect, isTrue);
      expect(updated, isNot(equals(initial)));
      expect(updated.props, contains(true));
    });

    test('SettingsCubit loads index [33] and serializes rapid toggles',
        () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
        bools: {SettingKeys.usbBitPerfect: true},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);

      final ready = await cubit.stream.firstWhere((s) => s.settingsReady);
      expect(ready.usbBitPerfect, isTrue);
      repo.putBoolCalls.clear();

      final enteredFirst = Completer<void>();
      final releaseFirst = Completer<void>();
      var stalled = false;
      repo.onPutSettingBool = (key, value) async {
        if (!stalled && key == SettingKeys.usbBitPerfect && value == false) {
          stalled = true;
          enteredFirst.complete();
          await releaseFirst.future;
        }
      };

      final f1 = cubit.setUsbBitPerfect(false);
      await enteredFirst.future;
      final f2 = cubit.setUsbBitPerfect(true);
      final f3 = cubit.setUsbBitPerfect(false);
      final f4 = cubit.setUsbBitPerfect(true);

      releaseFirst.complete();
      await Future.wait([f1, f2, f3, f4]);

      expect(cubit.state.usbBitPerfect, isTrue);
      expect(repo.bools[SettingKeys.usbBitPerfect], isTrue);
      expect(
        repo.putBoolCalls
            .where((e) => e.$1 == SettingKeys.usbBitPerfect)
            .map((e) => e.$2)
            .toList(),
        [false, true],
      );
    });

    test('SettingsCubit defaults null stored usbBitPerfect to false', () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);

      final ready = await cubit.stream.firstWhere((s) => s.settingsReady);
      expect(ready.usbBitPerfect, isFalse);
    });

    test('setUsbBitPerfect surfaces latest error and swallows superseded error',
        () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.settingsReady);

      final gate = Completer<void>();
      var callCount = 0;
      repo.onPutSettingBool = (key, value) async {
        callCount++;
        if (callCount == 1) {
          await gate.future;
          throw StateError('superseded boom');
        }
        throw StateError('latest boom');
      };

      final superseded = cubit.setUsbBitPerfect(true);
      await Future<void>.delayed(Duration.zero);
      final latest = cubit.setUsbBitPerfect(false);
      gate.complete();

      await expectLater(superseded, completes);
      await expectLater(latest, throwsA(isA<StateError>()));
      expect(cubit.state.usbBitPerfect, isFalse);
    });

    test(
        'setReplayGainFallback surfaces latest error, ignores superseded, and survives close() mid-write',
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
      var callCount = 0;
      repo.onPutSettingStr = (key, value) async {
        if (key != SettingKeys.replayGainFallback) return;
        callCount++;
        if (callCount == 1) {
          await gate.future;
          throw StateError('superseded rg error');
        }
        if (callCount == 2) {
          throw StateError('latest rg error');
        }
        await gate.future;
      };

      final fSuperseded = cubit.setReplayGainFallback('quiet');
      await Future<void>.delayed(Duration.zero);
      final fLatest = cubit.setReplayGainFallback('balanced');
      gate.complete();

      await expectLater(fSuperseded, completes);
      await expectLater(fLatest, throwsA(isA<StateError>()));
      expect(cubit.state.replayGainFallback, ReplayGainFallbackValues.off);

      final closeGate = Completer<void>();
      repo.onPutSettingStr = (key, value) async {
        if (key == SettingKeys.replayGainFallback) {
          await closeGate.future;
        }
      };
      final midWrite = cubit.setReplayGainFallback('quiet');
      await Future<void>.delayed(Duration.zero);
      await cubit.close();
      closeGate.complete();
      await expectLater(midWrite, completes);
    });
  });

  group('Phase 3 — PlayerEngine bypass decision & invariants', () {
    test('shouldBypassAudioProcessing covers all 8 input combinations', () {
      for (final mode in [SpatialMode.off, SpatialMode.hdmi]) {
        for (final passthrough in [false, true]) {
          for (final usbActive in [false, true]) {
            expect(
              shouldBypassAudioProcessing(
                spatialMode: mode,
                playerInPassthrough: passthrough,
                usbBitPerfectActive: usbActive,
              ),
              mode == SpatialMode.hdmi || passthrough || usbActive,
              reason: 'mode=$mode passthrough=$passthrough usb=$usbActive',
            );
          }
        }
      }
    });

    test(
        'USB bit-perfect inactive keeps DSP active; active clears af/preamp/RG/crossfade/preload and restores on deactivate',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      addTearDown(engine.dispose);

      // Configure saved EQ (boosted so softvol preamp is negative), RG, and crossfade.
      engine.crossfadeDuration = const Duration(seconds: 4);
      await engine.setReplayGainMode(ReplayGainMode.track);
      await engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      await engine.setEqualizerBandGain(0, 6.0, immediate: true);
      await engine.setEqualizerEnabled(true);

      // Inactive USB bit-perfect keeps full DSP path engaged.
      expect(engine.usbBitPerfectActive, isFalse);
      expect(engine.bypassMixer, isFalse);
      expect(engine.crossfadeDuration, const Duration(seconds: 4));
      expect(engine.eqPreampDb, lessThan(0.0));
      final savedPreamp = engine.eqPreampDb;
      final savedAfA = a.native.properties['af'] ?? '';
      expect(savedAfA, isNotEmpty);
      expect(a.native.properties['replaygain'], 'track');
      expect(a.native.properties['replaygain-fallback'], '-6');
      expect(b.native.properties['replaygain'], 'track');
      expect(b.native.properties['replaygain-fallback'], '-6');
      final savedVolA = a.state.volume;
      expect(savedVolA, lessThan(100.0));

      // Preload standby before engaging bit-perfect.
      final preloadedBefore = await engine.preloadNext(
        Uri.parse('https://example.com/next.flac'),
      );
      expect(preloadedBefore, isTrue);
      expect(engine.isPreloaded, isTrue);

      final stopCallsBefore = b.stopCalls;
      await engine.setUsbBitPerfectActive(true);

      expect(engine.usbBitPerfectActive, isTrue);
      expect(engine.bypassMixer, isTrue);
      expect(engine.crossfadeDuration, Duration.zero);
      expect(engine.eqPreampDb, 0.0);
      expect(engine.isPreloaded, isFalse);
      expect(b.stopCalls, greaterThan(stopCallsBefore));
      expect(a.native.properties['af'], '');
      expect(b.native.properties['af'], '');
      expect(a.state.volume, closeTo(100.0, 0.01));
      expect(b.state.volume, closeTo(100.0, 0.01));
      expect(a.native.properties['replaygain'], 'no');
      expect(a.native.properties['replaygain-fallback'], '0');
      expect(b.native.properties['replaygain'], 'no');
      expect(b.native.properties['replaygain-fallback'], '0');
      expect(
        await engine.preloadNext(Uri.parse('https://example.com/after.flac')),
        isFalse,
      );

      // Editing EQ while bit-perfect stays bypassed in native output.
      await engine.setEqualizerBandGain(1, 9.0, immediate: true);
      expect(a.native.properties['af'], '');
      expect(b.native.properties['af'], '');
      expect(engine.eqPreampDb, 0.0);
      expect(a.state.volume, closeTo(100.0, 0.01));

      // Deactivating restores saved DSP, preamp, ReplayGain, crossfade, and preload.
      await engine.setUsbBitPerfectActive(false);

      expect(engine.usbBitPerfectActive, isFalse);
      expect(engine.bypassMixer, isFalse);
      expect(engine.crossfadeDuration, const Duration(seconds: 4));
      expect(engine.eqPreampDb, lessThanOrEqualTo(savedPreamp));
      expect(a.native.properties['af'], isNotEmpty);
      expect(b.native.properties['af'], isNotEmpty);
      expect(a.state.volume, lessThan(100.0));
      expect(b.state.volume, lessThan(100.0));
      expect(a.native.properties['replaygain'], 'track');
      expect(a.native.properties['replaygain-fallback'], '-6');
      expect(b.native.properties['replaygain'], 'track');
      expect(b.native.properties['replaygain-fallback'], '-6');
      expect(
        await engine.preloadNext(Uri.parse('https://example.com/restored.flac')),
        isTrue,
      );
    });

    test('setUsbBitPerfectActive is a safe no-op after dispose', () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      await engine.dispose();
      await engine.setUsbBitPerfectActive(true);
      expect(engine.usbBitPerfectActive, isFalse);
    });
  });

  group('Phase 3 — UsbBitPerfectControls widget (320×700 & 390×844)', () {
    final statusCases = [
      (
        'api_unsupported',
        const UsbBitPerfectStatus(apiSupported: false),
        'Requires Android 14 (API 34) or newer',
      ),
      (
        'no_usb_dac',
        const UsbBitPerfectStatus(apiSupported: true, deviceConnected: false),
        'No bit-perfect USB DAC detected',
      ),
      (
        'hal_unsupported',
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: false,
          reason: 'hal_unsupported',
        ),
        "Not supported by this device's audio HAL",
      ),
      (
        'permission_denied',
        const UsbBitPerfectStatus(
          apiSupported: true,
          reason: 'permission_denied',
        ),
        'Audio mixer permission unavailable',
      ),
      (
        'set_failed',
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: false,
          reason: 'set_failed',
        ),
        'USB DAC refused bit-perfect mode',
      ),
      (
        'ready',
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: false,
          deviceName: 'Portable USB DAC',
        ),
        'USB DAC ready (Portable USB DAC) · Bit-perfect off',
      ),
      (
        'active_long_name',
        const UsbBitPerfectStatus(
          apiSupported: true,
          deviceConnected: true,
          supported: true,
          active: true,
          deviceName:
              'Reference Studio Portable USB-C Balanced DAC Amplifier Pro!!',
          sampleRate: 192000,
          encoding: 'pcm_32bit',
        ),
        'Active at 192 kHz (32-bit PCM) · Reference Studio Portable USB-C Balanced DAC Amplifier Pro!!',
      ),
    ];

    for (final size in [const Size(320, 700), const Size(390, 844)]) {
      testWidgets(
          'renders all status states without overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final subject = BehaviorSubject<UsbBitPerfectStatus>.seeded(
          statusCases.first.$2,
        );
        addTearDown(subject.close);

        var toggledTo = <bool>[];
        var refreshCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme().defaultThemeData,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingCard(
                  children: [
                    UsbBitPerfectControls(
                      enabled: false,
                      statusStream: subject.stream,
                      initialStatus: subject.value,
                      onToggle: toggledTo.add,
                      onRefresh: () => refreshCount++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        for (final (name, status, expectedLabel) in statusCases) {
          subject.add(status);
          await tester.pumpAndSettle();
          expect(
            find.text(expectedLabel),
            findsOneWidget,
            reason: 'Missing label for $name at $size',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'Layout exception for $name at $size',
          );
        }

        final refreshFinder = find.byTooltip('Refresh USB DAC status');
        await tester.ensureVisible(refreshFinder);
        await tester.pumpAndSettle();
        await tester.tap(refreshFinder);
        await tester.pumpAndSettle();
        expect(refreshCount, 1);

        final toggleFinder = find.descendant(
          of: find.byType(SettingToggleTile),
          matching: find.byType(GestureDetector),
        );
        await tester.ensureVisible(toggleFinder);
        await tester.pumpAndSettle();
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(toggledTo, [true]);
      });
    }
  });

  group('Phase 2 follow-up — PlayerSettings replayGainFallback single-writer',
      () {
    testWidgets(
        'superseded tap applies winning cubit state with persist: false',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _FakeSettingsRepository(strings: {
        SettingKeys.downPathSetting: '/tmp/dl',
        SettingKeys.replayGainMode: ReplayGainValues.track,
        SettingKeys.replayGainFallback: ReplayGainFallbackValues.balanced,
      });
      final settingsCubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(settingsCubit.close);
      await settingsCubit.stream.firstWhere((s) => s.settingsReady);
      repo.putStrCalls.clear();

      final quietGate = Completer<void>();
      final quietEntered = Completer<void>();
      repo.onPutSettingStr = (key, value) async {
        if (key == SettingKeys.replayGainFallback &&
            value == ReplayGainFallbackValues.quiet) {
          quietEntered.complete();
          await quietGate.future;
        }
      };

      final player = _RecordingMusicPlayer();
      addTearDown(player.closeStreams);
      final playerCubit = _FakePlayerCubit(player);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsCubit>.value(value: settingsCubit),
            BlocProvider<BloomeePlayerCubit>.value(value: playerCubit),
          ],
          child: MaterialApp(
            theme: AppTheme().defaultThemeData,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const PlayerSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Untagged track fallback'),
        200,
      );
      await tester.pumpAndSettle();

      // Tap 1: Quiet (-6 dB) stalls inside SettingsCubit's repo write.
      await tester.tap(find.text(ReplayGainFallbackLevel.quiet.label));
      await quietEntered.future;

      // Tap 2: Off (0 dB) supersedes Tap 1.
      await tester.tap(find.text(ReplayGainFallbackLevel.off.label));
      quietGate.complete();
      await tester.pumpAndSettle();

      expect(settingsCubit.state.replayGainFallback, ReplayGainFallbackValues.off);
      expect(repo.strings[SettingKeys.replayGainFallback],
          ReplayGainFallbackValues.off);
      expect(player.fallbackCalls, isNotEmpty);
      expect(
        player.fallbackCalls.every((c) => !c.$2),
        isTrue,
        reason: 'PlayerSettings must pass persist: false to avoid double writes',
      );
      expect(
        player.fallbackCalls.any((c) => c.$1 == ReplayGainFallbackLevel.quiet),
        isFalse,
        reason: 'Superseded tap must never apply stale quiet',
      );
      expect(
        player.fallbackCalls.last.$1,
        ReplayGainFallbackLevel.off,
        reason: 'Player must settle on winning cubit state off',
      );
    });

    testWidgets(
        'unmounting PlayerSettings mid-write still applies replayGainFallback (DISPOSE MID-AWAIT RG)',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _FakeSettingsRepository(strings: {
        SettingKeys.downPathSetting: '/tmp/dl',
        SettingKeys.replayGainMode: ReplayGainValues.track,
        SettingKeys.replayGainFallback: ReplayGainFallbackValues.balanced,
      });
      final settingsCubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(settingsCubit.close);
      await settingsCubit.stream.firstWhere((s) => s.settingsReady);
      repo.putStrCalls.clear();

      final quietGate = Completer<void>();
      final quietEntered = Completer<void>();
      repo.onPutSettingStr = (key, value) async {
        if (key == SettingKeys.replayGainFallback &&
            value == ReplayGainFallbackValues.quiet) {
          quietEntered.complete();
          await quietGate.future;
        }
      };

      final player = _RecordingMusicPlayer();
      addTearDown(player.closeStreams);
      final playerCubit = _FakePlayerCubit(player);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsCubit>.value(value: settingsCubit),
            BlocProvider<BloomeePlayerCubit>.value(value: playerCubit),
          ],
          child: MaterialApp(
            theme: AppTheme().defaultThemeData,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const PlayerSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Untagged track fallback'),
        200,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(ReplayGainFallbackLevel.quiet.label));
      await quietEntered.future;

      // Unmount PlayerSettings before the repository write completes.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      quietGate.complete();
      await tester.pumpAndSettle();

      expect(settingsCubit.state.replayGainFallback,
          ReplayGainFallbackValues.quiet);
      expect(repo.strings[SettingKeys.replayGainFallback],
          ReplayGainFallbackValues.quiet);
      expect(player.fallbackCalls, [(ReplayGainFallbackLevel.quiet, false)]);
    });
  });

  group('Phase 3 Iteration 2 — regression tests', () {
    test(
        'AudioRouteInfo sanitizes BiDi/zero-width/C1/OSC escapes and clamps to 128 chars',
        () {
      final info = AudioRouteInfo.fromMap({
        'kind': 'usb',
        'name':
            '\x1B]0;evil-title\x07\x1B]2;st-title\x1B\\DAC\u202Egpj.exe\u202C\u200F\u2066TEST\u2069\u200B\x85\x9B31m',
      });
      expect(info.name, isNotNull);
      expect(info.name, isNot(contains('evil-title')));
      expect(info.name, isNot(contains('st-title')));
      expect(info.name, isNot(contains('\u202E')));
      expect(info.name, isNot(contains('\u202C')));
      expect(info.name, isNot(contains('\u200F')));
      expect(info.name, isNot(contains('\u2066')));
      expect(info.name, isNot(contains('\u2069')));
      expect(info.name, isNot(contains('\u200B')));
      expect(info.name, isNot(contains('\x85')));
      expect(info.name, isNot(contains('\x9B')));
      expect(info.name, 'DACgpj.exeTEST 31m');

      final longName = 'A' * 500;
      final clamped = AudioRouteInfo.fromMap({'kind': 'usb', 'name': longName});
      expect(clamped.name, hasLength(128));

      // Verify clamping does not split a UTF-16 surrogate pair at index 127.
      final withEmojiBoundary = '${'B' * 127}\u{1F3A7}tail';
      final emojiClamped =
          AudioRouteInfo.fromMap({'kind': 'usb', 'name': withEmojiBoundary});
      expect(emojiClamped.name, hasLength(127));
      expect(emojiClamped.name, 'B' * 127);

      final usbClamped = UsbBitPerfectStatus.fromMap({
        'apiSupported': true,
        'deviceConnected': true,
        'supported': true,
        'deviceName': 'D' * 10000,
      });
      expect(usbClamped.deviceName, hasLength(128));
    });

    test('usbBitPerfectChanged ignores malformed maps missing bool apiSupported',
        () async {
      final received = <UsbBitPerfectStatus>[];
      AndroidSpatial.setUsbBitPerfectChangedListener(received.add);

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', {1: 'bad'}),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', {'apiSupported': 'yes'}),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        spatialChannel.name,
        codec.encodeMethodCall(
          const MethodCall('usbBitPerfectChanged', {'deviceConnected': true}),
        ),
        (_) {},
      );
      expect(received, isEmpty);
    });

    test('SettingsCubit.setUsbBitPerfect survives close() mid-write', () async {
      final repo = _FakeSettingsRepository(
        strings: {SettingKeys.downPathSetting: '/tmp/dl'},
      );
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      await cubit.stream.firstWhere((s) => s.settingsReady);

      final closeGate = Completer<void>();
      repo.onPutSettingBool = (key, value) async {
        if (key == SettingKeys.usbBitPerfect) {
          await closeGate.future;
        }
      };
      final midWrite = cubit.setUsbBitPerfect(true);
      await Future<void>.delayed(Duration.zero);
      await cubit.close();
      closeGate.complete();
      await expectLater(midWrite, completes);
    });

    test(
        'REPRO A: true -> false -> true with delayed af=eq converges on bit-perfect bypass',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      addTearDown(engine.dispose);

      final preampEvents = <double>[];
      final sub = engine.eqPreampDbStream.listen(preampEvents.add);
      addTearDown(sub.cancel);

      await engine.setEqualizerBandGain(0, 8.0, immediate: true);
      await engine.setEqualizerEnabled(true);
      await engine.setUsbBitPerfectActive(true);
      expect(engine.usbBitPerfectActive, isTrue);
      expect(a.native.properties['af'], '');
      expect(a.state.volume, closeTo(100.0, 0.01));

      final enteredEq = Completer<void>();
      final releaseEq = Completer<void>();
      var stalled = false;
      a.native.onSetProperty = (key, value) async {
        if (!stalled && key == 'af' && value.isNotEmpty) {
          stalled = true;
          enteredEq.complete();
          await releaseEq.future;
        }
      };

      final disableFuture = engine.setUsbBitPerfectActive(false);
      await enteredEq.future;
      final reenableFuture = engine.setUsbBitPerfectActive(true);
      releaseEq.complete();
      await Future.wait([disableFuture, reenableFuture]);

      expect(engine.usbBitPerfectActive, isTrue);
      expect(a.native.properties['af'], '');
      expect(b.native.properties['af'], '');
      expect(a.state.volume, closeTo(100.0, 0.01));
      expect(engine.eqPreampDb, 0.0);
      expect(preampEvents.last, 0.0);
    });

    test(
        'REPRO B: false -> true -> false with delayed af="" converges on active EQ and preamp',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      addTearDown(engine.dispose);

      final preampEvents = <double>[];
      final sub = engine.eqPreampDbStream.listen(preampEvents.add);
      addTearDown(sub.cancel);

      await engine.setEqualizerBandGain(0, 8.0, immediate: true);
      await engine.setEqualizerEnabled(true);
      final expectedVol = a.state.volume;
      final expectedPreamp = engine.eqPreampDb;
      expect(expectedPreamp, lessThan(0.0));
      expect(expectedVol, lessThan(100.0));

      final enteredClear = Completer<void>();
      final releaseClear = Completer<void>();
      var stalled = false;
      a.native.onSetProperty = (key, value) async {
        if (!stalled && key == 'af' && value.isEmpty) {
          stalled = true;
          enteredClear.complete();
          await releaseClear.future;
        }
      };

      final enableFuture = engine.setUsbBitPerfectActive(true);
      await enteredClear.future;
      final disableFuture = engine.setUsbBitPerfectActive(false);
      releaseClear.complete();
      await Future.wait([enableFuture, disableFuture]);

      expect(engine.usbBitPerfectActive, isFalse);
      expect(a.native.properties['af'], contains('equalizer='));
      expect(b.native.properties['af'], contains('equalizer='));
      expect(engine.eqPreampDb, expectedPreamp);
      expect(preampEvents.last, expectedPreamp);
      expect(a.state.volume, closeTo(expectedVol, 0.01));
    });

    for (final fade in [true, false]) {
      test('pending Wi-Fi lossless preload keeps buffer during rapid skip fade=$fade', () async {
        final a = _FakePlayer();
        final b = _FakePlayer();
        final engine = PlayerEngine(playerA: a, playerB: b);
        addTearDown(engine.dispose);
        const duration = Duration(seconds: 2);
        await engine.openDirect(Uri.parse('https://example.com/a'));
        await engine.preloadNext(Uri.parse('https://example.com/b'));
        expect(await engine.crossfadeToPreloaded(duration), isA<EngineSuccess>());
        expect(await engine.preloadNext(Uri.parse('https://example.com/c'),
            isWifi: true, isLosslessOrHiRes: true), isTrue);
        final result = fade
            ? await engine.crossfadeToPreloaded(duration)
            : await engine.activatePreloaded();
        expect(result, isA<EngineSuccess>());
        expect(b.native.properties['demuxer-max-bytes'], '25165824');
        expect(b.native.properties['cache-secs'], '45');
      });
    }

    test(
        'REPRO C: setUsbBitPerfectActive(true) mid-crossfade cancels fade, clears af on both players, stops outgoing player, and restores userVolume',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      addTearDown(engine.dispose);

      engine.crossfadeDuration = const Duration(milliseconds: 250);
      await engine.setEqualizerBandGain(0, 6.0, immediate: true);
      await engine.setEqualizerEnabled(true);
      await engine.openDirect(
        Uri.parse('https://example.com/a.flac'),
        autoPlay: true,
      );
      expect(
        await engine.preloadNext(Uri.parse('https://example.com/b.flac')),
        isTrue,
      );

      final result = await engine.crossfadeToPreloaded(
        const Duration(milliseconds: 250),
      );
      expect(result, isA<EngineSuccess>());
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final stopsBefore = a.stopCalls;
      await engine.setUsbBitPerfectActive(true);

      expect(engine.usbBitPerfectActive, isTrue);
      expect(a.native.properties['af'], '');
      expect(b.native.properties['af'], '');
      expect(a.stopCalls, greaterThan(stopsBefore));
      expect(b.state.volume, closeTo(100.0, 0.01));
      expect(a.state.volume, closeTo(100.0, 0.01));

      final stopsAfterCancel = a.stopCalls;
      await Future<void>.delayed(const Duration(milliseconds: 320));
      expect(a.stopCalls, stopsAfterCancel);
      expect(b.state.volume, closeTo(100.0, 0.01));

      // Confirms _isTransitioning settled to false (setVolume updates native immediately).
      await engine.setVolume(0.5);
      expect(b.state.volume, closeTo(50.0, 0.01));
    });

    test(
        'REPRO D: preloadNext stops standby player if bypassMixer engages during open()',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: false,
      );
      addTearDown(engine.dispose);

      final openEntered = Completer<void>();
      final releaseOpen = Completer<void>();
      b.onOpen = (_, __) async {
        openEntered.complete();
        await releaseOpen.future;
      };

      final preloadFuture = engine.preloadNext(
        Uri.parse('https://example.com/next.flac'),
      );
      await openEntered.future;

      await engine.setUsbBitPerfectActive(true);
      final stopsWhileOpen = b.stopCalls;
      releaseOpen.complete();

      expect(await preloadFuture, isFalse);
      expect(engine.isPreloaded, isFalse);
      expect(b.stopCalls, greaterThan(stopsWhileOpen));
    });

    for (final size in [const Size(320, 700), const Size(390, 844)]) {
      for (final scale in [1.6, 2.0]) {
        testWidgets(
            'UsbBitPerfectControls enabled=true renders without overflow at ${size.width.toInt()}x${size.height.toInt()} textScaler=$scale',
            (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final subject = BehaviorSubject<UsbBitPerfectStatus>.seeded(
            const UsbBitPerfectStatus(
              apiSupported: true,
              deviceConnected: true,
              supported: true,
              active: true,
              deviceName:
                  'Reference Studio Portable USB-C Balanced DAC Amplifier Pro!!',
              sampleRate: 192000,
              encoding: 'pcm_32bit',
            ),
          );
          addTearDown(subject.close);

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(scale),
              ),
              child: MaterialApp(
                theme: AppTheme().defaultThemeData,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: SettingCard(
                      children: [
                        UsbBitPerfectControls(
                          enabled: true,
                          statusStream: subject.stream,
                          initialStatus: subject.value,
                          onToggle: (_) {},
                          onRefresh: () {},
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
            tester.getSize(find.byTooltip('Refresh USB DAC status')).width,
            greaterThanOrEqualTo(48.0),
          );
          expect(
            tester.getSize(find.byTooltip('Refresh USB DAC status')).height,
            greaterThanOrEqualTo(48.0),
          );
        });
      }
    }
  });
}
