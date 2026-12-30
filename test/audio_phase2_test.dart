import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/backup/backup_settings_policy.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/repository/backup/backup_repository.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/screens/widgets/source_quality_badge.dart';
import 'package:Bloomee/services/player/android_spatial.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/source_audio_info.dart';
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
  SourceAudioInfo? nextRefreshInfo;
  String outputText = 'float / 96000 Hz / stereo (audiotrack)';
  Future<SourceAudioInfo?> Function()? onRefreshSourceInfo;
  Future<String> Function()? onOutputInfo;

  @override
  SourceAudioInfo? get sourceInfo => sourceSubject.value;

  @override
  Stream<SourceAudioInfo?> get sourceInfoStream => sourceSubject.stream;

  @override
  Future<SourceAudioInfo?> refreshSourceInfo() async {
    refreshCalls++;
    if (onRefreshSourceInfo != null) return onRefreshSourceInfo!();
    return nextRefreshInfo;
  }

  @override
  Future<String> outputInfo() async {
    if (onOutputInfo != null) return onOutputInfo!();
    return outputText;
  }

  Future<void> close() => sourceSubject.close();
}

class _FakeSettingsRepository implements SettingsRepository {
  final Map<String, String> strings;
  final Map<String, bool> bools;
  final List<(String key, String value)> putStrCalls = [];
  Future<void> Function(String key, String value)? onPutSettingStr;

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final btCodecRegex =
      RegExp(r'\b(AAC|SBC|LDAC|LHDC|aptX)\b', caseSensitive: false);

  const lossless = SourceAudioInfo(
    codec: 'flac',
    sampleRate: 44100,
    explicitBits: 16,
    format: 's16',
    channels: 'stereo',
    audioOutput: 'audiotrack',
  );
  const hiRes = SourceAudioInfo(
    codec: 'flac',
    bitrateBps: 3100000,
    sampleRate: 96000,
    explicitBits: 24,
    format: 's32p',
    channels: 'stereo',
    audioOutput: 'audiotrack',
  );
  const lossy = SourceAudioInfo(
    codec: 'opus',
    bitrateBps: 128000,
    sampleRate: 48000,
    format: 'floatp',
    channels: 'stereo',
    audioOutput: 'audiotrack',
  );

  group('Phase 2 — AudioRouteInfo & AndroidSpatial.audioRoute', () {
    const channel = MethodChannel('ls.bloomee/spatial');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('fromMap handles null, empty, casing, whitespace, and unknown kinds',
        () {
      final fromNull = AudioRouteInfo.fromMap(null);
      expect(fromNull.kind, AudioRouteKind.unknown);
      expect(fromNull.name, isNull);
      expect(fromNull.isLossyWireless, isFalse);
      expect(fromNull.label, 'Unavailable');

      final fromEmpty = AudioRouteInfo.fromMap(const {});
      expect(fromEmpty.kind, AudioRouteKind.unknown);
      expect(fromEmpty.name, isNull);
      expect(fromEmpty.isLossyWireless, isFalse);
      expect(fromEmpty.label, 'Unavailable');

      final btNamed = AudioRouteInfo.fromMap(
        const {'kind': 'bluetooth', 'name': ' OnePlus Buds Pro 3 '},
      );
      expect(btNamed.kind, AudioRouteKind.bluetooth);
      expect(btNamed.name, 'OnePlus Buds Pro 3');
      expect(btNamed.isLossyWireless, isTrue);
      expect(btNamed.label, 'Bluetooth (OnePlus Buds Pro 3)');
      expect(btNamed.label, isNot(matches(btCodecRegex)));

      final btUpperNull = AudioRouteInfo.fromMap(
        const {'kind': 'BLUETOOTH', 'name': null},
      );
      expect(btUpperNull.kind, AudioRouteKind.bluetooth);
      expect(btUpperNull.name, isNull);
      expect(btUpperNull.isLossyWireless, isTrue);
      expect(btUpperNull.label, 'Bluetooth audio');
      expect(btUpperNull.label, isNot(matches(btCodecRegex)));

      final btBlank = AudioRouteInfo.fromMap(
        const {'kind': 'bluetooth', 'name': '   '},
      );
      expect(btBlank.kind, AudioRouteKind.bluetooth);
      expect(btBlank.name, isNull);
      expect(btBlank.label, 'Bluetooth audio');
      expect(btBlank.label, isNot(matches(btCodecRegex)));

      // Dart AudioRouteKind.fromKey does not recognize 'ble'; native
      // MainActivity.kt maps Android BLE device types to 'bluetooth'.
      final ble = AudioRouteInfo.fromMap(
        const {'kind': 'ble', 'name': 'LE Buds'},
      );
      expect(ble.kind, AudioRouteKind.unknown);
      expect(ble.isLossyWireless, isFalse);
      expect(ble.label, 'Unavailable');

      final usbNamed = AudioRouteInfo.fromMap(
        const {'kind': 'usb', 'name': 'FiiO KA13'},
      );
      expect(usbNamed.kind, AudioRouteKind.usb);
      expect(usbNamed.name, 'FiiO KA13');
      expect(usbNamed.isLossyWireless, isFalse);
      expect(usbNamed.label, 'USB DAC (FiiO KA13)');

      final usbUnnamed = AudioRouteInfo.fromMap(const {'kind': 'usb'});
      expect(usbUnnamed.kind, AudioRouteKind.usb);
      expect(usbUnnamed.isLossyWireless, isFalse);
      expect(usbUnnamed.label, 'USB audio');

      final wiredNamed = AudioRouteInfo.fromMap(
        const {'kind': 'wired', 'name': 'HD 600'},
      );
      expect(wiredNamed.kind, AudioRouteKind.wired);
      expect(wiredNamed.isLossyWireless, isFalse);
      expect(wiredNamed.label, 'Wired (HD 600)');

      final wiredUnnamed = AudioRouteInfo.fromMap(
        const {'kind': 'wired', 'name': null},
      );
      expect(wiredUnnamed.kind, AudioRouteKind.wired);
      expect(wiredUnnamed.label, 'Wired headphones');

      final speaker = AudioRouteInfo.fromMap(
        const {'kind': 'speaker', 'name': 'Pixel'},
      );
      expect(speaker.kind, AudioRouteKind.speaker);
      expect(speaker.isLossyWireless, isFalse);
      expect(speaker.label, 'Built-in speaker');

      final hdmi = AudioRouteInfo.fromMap(
        const {'kind': 'hdmi', 'name': 'AVR'},
      );
      expect(hdmi.kind, AudioRouteKind.unknown);
      expect(hdmi.isLossyWireless, isFalse);
      expect(hdmi.label, 'Unavailable');
    });

    test('fromMap ignores malformed non-String values without throwing', () {
      final bothBad = AudioRouteInfo.fromMap(const {'kind': 123, 'name': 456});
      expect(bothBad.kind, AudioRouteKind.unknown);
      expect(bothBad.name, isNull);
      expect(bothBad.label, 'Unavailable');

      final badName = AudioRouteInfo.fromMap(
        const {'kind': 'bluetooth', 'name': 789},
      );
      expect(badName.kind, AudioRouteKind.bluetooth);
      expect(badName.name, isNull);
      expect(badName.label, 'Bluetooth audio');

      final badContainers = AudioRouteInfo.fromMap(
        const {'kind': true, 'name': ['a']},
      );
      expect(badContainers.kind, AudioRouteKind.unknown);
      expect(badContainers.name, isNull);
    });

    test('AndroidSpatial.audioRoute parses channel payloads and failures',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'audioRoute');
        return {'kind': 'bluetooth', 'name': 'OnePlus Buds Pro 3'};
      });
      final bt = await AndroidSpatial.audioRoute();
      expect(bt.kind, AudioRouteKind.bluetooth);
      expect(bt.name, 'OnePlus Buds Pro 3');
      expect(bt.label, 'Bluetooth (OnePlus Buds Pro 3)');
      expect(bt.label, isNot(matches(btCodecRegex)));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);
      final empty = await AndroidSpatial.audioRoute();
      expect(empty.kind, AudioRouteKind.unknown);
      expect(empty.name, isNull);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'err', message: 'boom');
      });
      final platformErr = await AndroidSpatial.audioRoute();
      expect(platformErr.kind, AudioRouteKind.unknown);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final missing = await AndroidSpatial.audioRoute();
      expect(missing.kind, AudioRouteKind.unknown);
    });

    test('fromMap strips control chars, newlines, and ANSI escapes', () {
      final dirty = AudioRouteInfo.fromMap(const {
        'kind': 'bluetooth',
        'name': 'Buds\n\nWireless note\nFake line\r\x00\x07\x1b[31m',
      });
      expect(dirty.kind, AudioRouteKind.bluetooth);
      expect(dirty.name, isNotNull);
      expect(dirty.name, isNot(contains('\n')));
      expect(dirty.name, isNot(contains('\r')));
      expect(dirty.name, isNot(contains('\x00')));
      expect(dirty.name, isNot(contains('\x07')));
      expect(dirty.name, isNot(contains('\x1b')));
      expect(dirty.name, isNot(contains('[31m')));
      expect(dirty.name, 'Buds Wireless note Fake line');
      expect(dirty.label, 'Bluetooth (Buds Wireless note Fake line)');

      final dirtyUsb = AudioRouteInfo.fromMap(const {
        'kind': 'usb',
        'name': 'FiiO\tKA13\nDAC',
      });
      expect(dirtyUsb.label, 'USB DAC (FiiO KA13 DAC)');

      final onlyControl = AudioRouteInfo.fromMap(const {
        'kind': 'wired',
        'name': '\n\r\x00\x07\x1b[31m\x7f',
      });
      expect(onlyControl.name, isNull);
      expect(onlyControl.label, 'Wired headphones');
    });

    test('AndroidSpatial.audioRoute handles non-Map payloads and corrupt bytes',
        () async {
      for (final payload in const <Object?>[
        'bluetooth',
        42,
        true,
        ['bluetooth'],
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => payload);
        final route = await AndroidSpatial.audioRoute();
        expect(route, AudioRouteInfo.unknown);
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
        channel.name,
        (_) async => ByteData.sublistView(Uint8List.fromList([0xFF, 0x01, 0x02])),
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(channel.name, null);
      });
      final corrupt = await AndroidSpatial.audioRoute();
      expect(corrupt, AudioRouteInfo.unknown);
    });
  });

  group('Phase 2 — ReplayGainFallbackLevel & BackupSettingsPolicy', () {
    test('enum keys, labels, dB values, and fromStored parsing', () {
      expect(ReplayGainFallbackLevel.off.key, ReplayGainFallbackValues.off);
      expect(ReplayGainFallbackLevel.off.label, 'Off (0 dB)');
      expect(ReplayGainFallbackLevel.off.db, 0);

      expect(
        ReplayGainFallbackLevel.balanced.key,
        ReplayGainFallbackValues.balanced,
      );
      expect(ReplayGainFallbackLevel.balanced.label, 'Balanced (-3 dB)');
      expect(ReplayGainFallbackLevel.balanced.db, -3);

      expect(ReplayGainFallbackLevel.quiet.key, ReplayGainFallbackValues.quiet);
      expect(ReplayGainFallbackLevel.quiet.label, 'Quiet (-6 dB)');
      expect(ReplayGainFallbackLevel.quiet.db, -6);

      expect(
        ReplayGainFallbackLevel.fromStored('off'),
        ReplayGainFallbackLevel.off,
      );
      expect(
        ReplayGainFallbackLevel.fromStored('balanced'),
        ReplayGainFallbackLevel.balanced,
      );
      expect(
        ReplayGainFallbackLevel.fromStored('quiet'),
        ReplayGainFallbackLevel.quiet,
      );
      expect(
        ReplayGainFallbackLevel.fromStored(' QUIET '),
        ReplayGainFallbackLevel.quiet,
      );
      expect(
        ReplayGainFallbackLevel.fromStored('Balanced'),
        ReplayGainFallbackLevel.balanced,
      );
      expect(
        ReplayGainFallbackLevel.fromStored(null),
        ReplayGainFallbackLevel.off,
      );
      expect(
        ReplayGainFallbackLevel.fromStored(''),
        ReplayGainFallbackLevel.off,
      );
      expect(
        ReplayGainFallbackLevel.fromStored('invalid'),
        ReplayGainFallbackLevel.off,
      );
      expect(
        ReplayGainFallbackLevel.fromStored('-3'),
        ReplayGainFallbackLevel.off,
      );
    });

    test('BackupSettingsPolicy supports and validates replayGainFallback', () {
      expect(
        BackupSettingsPolicy.supports(SettingKeys.replayGainFallback),
        isTrue,
      );
      for (final valid in [
        ReplayGainFallbackValues.off,
        ReplayGainFallbackValues.balanced,
        ReplayGainFallbackValues.quiet,
      ]) {
        expect(
          BackupSettingsPolicy.valid(SettingKeys.replayGainFallback, valid),
          isTrue,
        );
      }
      for (final invalid in [
        'OFF',
        '-3',
        'loud',
        '',
        null,
        0,
        true,
      ]) {
        expect(
          BackupSettingsPolicy.valid(SettingKeys.replayGainFallback, invalid),
          isFalse,
        );
      }
    });
  });

  group('Phase 2 — buildSignalPathSummary', () {
    test('warns on lossless and hi-res over Bluetooth', () {
      final losslessBt = buildSignalPathSummary(
        source: lossless,
        output: 'float / 48000 Hz / stereo (audiotrack)',
        route: const AudioRouteInfo(
          kind: AudioRouteKind.bluetooth,
          name: 'OnePlus Buds Pro 3',
        ),
        networkLabel: 'Mobile Data',
      );
      expect(losslessBt, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
      expect(losslessBt, contains('Network\nMobile Data'));
      expect(
        losslessBt,
        contains('Wireless note\nBluetooth re-encodes lossless audio lossy'),
      );

      final hiResBt = buildSignalPathSummary(
        source: hiRes,
        output: 'float / 96000 Hz / stereo (audiotrack)',
        route: const AudioRouteInfo(kind: AudioRouteKind.bluetooth),
        networkLabel: 'Wi-Fi',
      );
      expect(hiResBt, contains('Output route\nBluetooth audio'));
      expect(hiResBt, contains('Network\nWi-Fi'));
      expect(hiResBt, contains('Wireless note\n'));
    });

    test('omits wireless warning for lossy Bluetooth and wired/USB/speaker', () {
      final lossyBt = buildSignalPathSummary(
        source: lossy,
        output: 'float / 48000 Hz / stereo (audiotrack)',
        route: const AudioRouteInfo(
          kind: AudioRouteKind.bluetooth,
          name: 'OnePlus Buds Pro 3',
        ),
        networkLabel: 'Mobile Data',
      );
      expect(lossyBt, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
      expect(lossyBt, contains('Network\nMobile Data'));
      expect(lossyBt, isNot(contains('Wireless note')));

      for (final (route, expectedLabel) in const [
        (
          AudioRouteInfo(kind: AudioRouteKind.usb, name: 'FiiO KA13'),
          'USB DAC (FiiO KA13)',
        ),
        (
          AudioRouteInfo(kind: AudioRouteKind.wired),
          'Wired headphones',
        ),
        (
          AudioRouteInfo(kind: AudioRouteKind.speaker),
          'Built-in speaker',
        ),
      ]) {
        for (final stream in const [lossless, hiRes]) {
          final text = buildSignalPathSummary(
            source: stream,
            output: 'float / 96000 Hz / stereo (audiotrack)',
            route: route,
            networkLabel: 'Wi-Fi',
          );
          expect(text, contains('Output route\n$expectedLabel'));
          expect(text, isNot(contains('Wireless note')));
        }
      }
    });

    test('omits unknown route and null/empty/whitespace network', () {
      for (final network in const [null, '', '   ', '\t\n']) {
        final summary = buildSignalPathSummary(
          source: lossless,
          output: 'float / 44100 Hz / stereo (audiotrack)',
          route: AudioRouteInfo.unknown,
          networkLabel: network,
        );
        expect(summary, contains('Source (pre-mixer)'));
        expect(summary, contains('Post-mixer output'));
        expect(summary, isNot(contains('Output route')));
        expect(summary, isNot(contains('Network')));
        expect(summary, isNot(contains('Wireless note')));
      }

      final trimmed = buildSignalPathSummary(
        source: lossless,
        output: 'float / 44100 Hz / stereo (audiotrack)',
        route: AudioRouteInfo.unknown,
        networkLabel: '  Wi-Fi  ',
      );
      expect(trimmed, contains('Network\nWi-Fi'));
      expect(trimmed, isNot(contains('Network\n  Wi-Fi')));
    });
  });

  group('Phase 2 — PlayerEngine.setReplayGainFallback', () {
    test('defaults to off (0 dB) and applies fallback dB only when enabled',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: true,
      );
      addTearDown(engine.dispose);

      expect(engine.replayGainFallback, ReplayGainFallbackLevel.off);
      expect(engine.replayGainFallback.db, 0);

      await engine.setReplayGainMode(ReplayGainMode.track);
      await engine.setReplayGainFallback(ReplayGainFallbackLevel.balanced);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'track');
        expect(player.native.properties['replaygain-preamp'], '0');
        expect(player.native.properties['replaygain-clip'], 'no');
        expect(player.native.properties['replaygain-fallback'], '-3');
      }

      await engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain-fallback'], '-6');
      }

      await engine.setReplayGainFallback(ReplayGainFallbackLevel.off);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain-fallback'], '0');
      }

      // While ReplayGain mode is off, setting fallback preserves memory state
      // while keeping native replaygain-fallback forced to '0'.
      await engine.setReplayGainMode(ReplayGainMode.off);
      await engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      expect(engine.replayGainFallback, ReplayGainFallbackLevel.quiet);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'no');
        expect(player.native.properties['replaygain-fallback'], '0');
      }

      // off -> track -> album -> off -> track re-applies -6 dB when active.
      await engine.setReplayGainMode(ReplayGainMode.track);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'track');
        expect(player.native.properties['replaygain-fallback'], '-6');
      }

      await engine.setReplayGainMode(ReplayGainMode.album);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'album');
        expect(player.native.properties['replaygain-fallback'], '-6');
      }

      await engine.setReplayGainMode(ReplayGainMode.off);
      expect(engine.replayGainFallback, ReplayGainFallbackLevel.quiet);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'no');
        expect(player.native.properties['replaygain-fallback'], '0');
      }

      await engine.setReplayGainMode(ReplayGainMode.track);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'track');
        expect(player.native.properties['replaygain-fallback'], '-6');
      }
    });

    test('RACE A: slow off cannot overwrite later track + quiet on A or B',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: true,
      );
      addTearDown(engine.dispose);

      // Wait for initial native configuration to finish.
      await engine.setReplayGainMode(ReplayGainMode.off);

      final slowOffEntered = Completer<void>();
      final slowOff = Completer<void>();
      var stalledOnce = false;
      a.native.onSetProperty = (key, value) async {
        if (!stalledOnce && key == 'replaygain' && value == 'no') {
          stalledOnce = true;
          slowOffEntered.complete();
          await slowOff.future;
        }
      };

      final fOff = engine.setReplayGainMode(ReplayGainMode.off);
      await slowOffEntered.future;

      final fTrack = engine.setReplayGainMode(ReplayGainMode.track);
      final fQuiet =
          engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);

      slowOff.complete();
      await Future.wait([fOff, fTrack, fQuiet]);

      expect(engine.replayGainMode, ReplayGainMode.track);
      expect(engine.replayGainFallback, ReplayGainFallbackLevel.quiet);
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'track');
        expect(player.native.properties['replaygain-fallback'], '-6');
      }
    });

    test('RACE B: slow quiet cannot leave -6 when mode switches to off',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: true,
      );
      addTearDown(engine.dispose);

      await engine.setReplayGainMode(ReplayGainMode.track);

      // Phase 1: stall mid-write on replaygain-clip; epoch guard skips -6.
      final clipEntered = Completer<void>();
      final slowClip = Completer<void>();
      var clipStalled = false;
      a.native.onSetProperty = (key, value) async {
        if (!clipStalled && key == 'replaygain-clip' && value == 'no') {
          clipStalled = true;
          clipEntered.complete();
          await slowClip.future;
        }
      };

      final fQuiet1 =
          engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      await clipEntered.future;
      final callsBeforeOff = a.native.setCalls.length;
      final fOff1 = engine.setReplayGainMode(ReplayGainMode.off);

      slowClip.complete();
      await Future.wait([fQuiet1, fOff1]);

      expect(
        a.native.setCalls.sublist(callsBeforeOff),
        isNot(contains(('replaygain-fallback', '-6'))),
      );
      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'no');
        expect(player.native.properties['replaygain-fallback'], '0');
      }

      // Phase 2: stall on replaygain-fallback itself; serialization restores 0.
      await engine.setReplayGainFallback(ReplayGainFallbackLevel.off);
      await engine.setReplayGainMode(ReplayGainMode.track);
      final fbEntered = Completer<void>();
      final slowFb = Completer<void>();
      var fbStalled = false;
      a.native.onSetProperty = (key, value) async {
        if (!fbStalled && key == 'replaygain-fallback' && value == '-6') {
          fbStalled = true;
          fbEntered.complete();
          await slowFb.future;
        }
      };

      final fQuiet2 =
          engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      await fbEntered.future;
      final fOff2 = engine.setReplayGainMode(ReplayGainMode.off);

      slowFb.complete();
      await Future.wait([fQuiet2, fOff2]);

      for (final player in [a, b]) {
        expect(player.native.properties['replaygain'], 'no');
        expect(player.native.properties['replaygain-fallback'], '0');
      }
    });

    test(
        'RACE C: passthrough openDirect keeps A at no/0 while B tracks -6',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: true,
      );
      addTearDown(engine.dispose);

      await engine.setSpatialMode(SpatialMode.hdmi, 88);
      await engine.setReplayGainMode(ReplayGainMode.track);

      final clipEntered = Completer<void>();
      final slowClip = Completer<void>();
      var stalledOnce = false;
      a.native.onSetProperty = (key, value) async {
        if (!stalledOnce && key == 'replaygain-clip' && value == 'no') {
          stalledOnce = true;
          clipEntered.complete();
          await slowClip.future;
        }
      };

      final fQuiet =
          engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      await clipEntered.future;

      final fOpen = engine.openDirect(
        Uri.parse('https://example.com/atmos.mp4'),
        autoPlay: false,
        atmos: true,
      );
      await Future<void>.delayed(Duration.zero);

      slowClip.complete();
      final results = await Future.wait<Object?>([fQuiet, fOpen]);
      expect(results[1], isA<EngineSuccess>());

      expect(a.native.properties['audio-spdif'], 'eac3,truehd');
      expect(a.native.properties['replaygain'], 'no');
      expect(a.native.properties['replaygain-fallback'], '0');
      expect(b.native.properties['replaygain'], 'track');
      expect(b.native.properties['replaygain-fallback'], '-6');
    });

    test('setReplayGainFallback and setReplayGainMode are no-ops after dispose',
        () async {
      final a = _FakePlayer();
      final b = _FakePlayer();
      final engine = PlayerEngine(
        playerA: a,
        playerB: b,
        useFilterLimiter: true,
      );

      await engine.setReplayGainMode(ReplayGainMode.track);
      await engine.dispose();

      final callsA = a.native.setCalls.length;
      final callsB = b.native.setCalls.length;

      await engine.setReplayGainFallback(ReplayGainFallbackLevel.quiet);
      await engine.setReplayGainMode(ReplayGainMode.album);

      expect(a.native.setCalls.length, callsA);
      expect(b.native.setCalls.length, callsB);
      expect(engine.replayGainFallback, ReplayGainFallbackLevel.off);
      expect(engine.replayGainMode, ReplayGainMode.track);
    });
  });

  group('Phase 2 — SourceQualityBadge details dialog', () {
    Future<String> openBadgeDialog(
      WidgetTester tester, {
      required Size viewport,
      required SourceAudioInfo source,
      required Future<AudioRouteInfo> Function() routeProvider,
      required Future<String?> Function() networkLabelProvider,
      SourceAudioInfo? nextRefreshInfo,
    }) async {
      final player = TestMusicPlayer();
      final badgeEngine = _BadgeEngine()
        ..nextRefreshInfo = nextRefreshInfo
        ..sourceSubject.add(source);
      player.engine = badgeEngine;
      final cubit = BloomeePlayerCubit(player);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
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
            home: Scaffold(
              body: Center(
                child: SourceQualityBadge(
                  routeProvider: routeProvider,
                  networkLabelProvider: networkLabelProvider,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(source.compactBadge), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(source.compactBadge));
      await tester.pumpAndSettle();
      expect(find.text('Audio Signal'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final summaryFinder = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Source (pre-mixer)'),
      );
      expect(summaryFinder, findsOneWidget);
      final text = tester.widget<Text>(summaryFinder).data!;

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Audio Signal'), findsNothing);
      expect(tester.takeException(), isNull);
      return text;
    }

    for (final size in const [Size(390, 844), Size(320, 700)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      testWidgets('Hi-Res FLAC over Bluetooth shows warning at $label',
          (tester) async {
        final summary = await openBadgeDialog(
          tester,
          viewport: size,
          source: hiRes,
          nextRefreshInfo: hiRes,
          routeProvider: () async => const AudioRouteInfo(
            kind: AudioRouteKind.bluetooth,
            name: 'OnePlus Buds Pro 3',
          ),
          networkLabelProvider: () async => 'Mobile Data',
        );
        expect(summary, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
        expect(summary, contains('Network\nMobile Data'));
        expect(summary, contains('Wireless note'));

        final lines = summary.split('\n');
        final routeLineIndex = lines.indexOf('Output route');
        expect(routeLineIndex, greaterThanOrEqualTo(0));
        expect(lines[routeLineIndex + 1], isNot(matches(btCodecRegex)));
      });

      testWidgets('Lossy Opus over Bluetooth omits warning at $label',
          (tester) async {
        final summary = await openBadgeDialog(
          tester,
          viewport: size,
          source: lossy,
          nextRefreshInfo: null,
          routeProvider: () async => const AudioRouteInfo(
            kind: AudioRouteKind.bluetooth,
            name: 'OnePlus Buds Pro 3',
          ),
          networkLabelProvider: () async => 'Wi-Fi',
        );
        expect(summary, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
        expect(summary, contains('Network\nWi-Fi'));
        expect(summary, isNot(contains('Wireless note')));
      });

      testWidgets('Hi-Res FLAC over USB DAC omits warning at $label',
          (tester) async {
        final summary = await openBadgeDialog(
          tester,
          viewport: size,
          source: hiRes,
          routeProvider: () async => const AudioRouteInfo(
            kind: AudioRouteKind.usb,
            name: 'FiiO KA13',
          ),
          networkLabelProvider: () async => 'Wi-Fi',
        );
        expect(summary, contains('Output route\nUSB DAC (FiiO KA13)'));
        expect(summary, contains('Network\nWi-Fi'));
        expect(summary, isNot(contains('Wireless note')));
      });

      testWidgets('Hi-Res FLAC over wired with null network at $label',
          (tester) async {
        final summary = await openBadgeDialog(
          tester,
          viewport: size,
          source: hiRes,
          routeProvider: () async =>
              const AudioRouteInfo(kind: AudioRouteKind.wired),
          networkLabelProvider: () async => null,
        );
        expect(summary, contains('Output route\nWired headphones'));
        expect(summary, isNot(contains('Network\n')));
        expect(summary, isNot(contains('Wireless note')));
      });

      testWidgets('routeProvider throwing falls back gracefully at $label',
          (tester) async {
        final summary = await openBadgeDialog(
          tester,
          viewport: size,
          source: hiRes,
          routeProvider: () async => throw StateError('route boom'),
          networkLabelProvider: () async => 'Wi-Fi',
        );
        expect(summary, isNot(contains('Output route')));
        expect(summary, contains('Network\nWi-Fi'));
        expect(summary, isNot(contains('Wireless note')));
      });
    }

    testWidgets('networkLabelProvider throwing sync or async is handled safely',
        (tester) async {
      final syncSummary = await openBadgeDialog(
        tester,
        viewport: const Size(320, 700),
        source: hiRes,
        routeProvider: () async => const AudioRouteInfo(
          kind: AudioRouteKind.bluetooth,
          name: 'OnePlus Buds Pro 3',
        ),
        networkLabelProvider: () => throw StateError('sync net boom'),
      );
      expect(syncSummary, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
      expect(syncSummary, isNot(contains('Network')));
      expect(syncSummary, contains('Wireless note'));

      final asyncSummary = await openBadgeDialog(
        tester,
        viewport: const Size(320, 700),
        source: hiRes,
        routeProvider: () async => const AudioRouteInfo(
          kind: AudioRouteKind.bluetooth,
          name: 'OnePlus Buds Pro 3',
        ),
        networkLabelProvider: () async => throw StateError('async net boom'),
      );
      expect(asyncSummary, contains('Output route\nBluetooth (OnePlus Buds Pro 3)'));
      expect(asyncSummary, isNot(contains('Network')));
      expect(asyncSummary, contains('Wireless note'));
    });

    testWidgets(
        'unmounting during pending refreshSourceInfo skips providers with 0 errors',
        (tester) async {
      final refreshCompleter = Completer<SourceAudioInfo?>();
      var routeCalls = 0;
      var netCalls = 0;
      final player = TestMusicPlayer();
      final badgeEngine = _BadgeEngine()
        ..sourceSubject.add(hiRes)
        ..onRefreshSourceInfo = () => refreshCompleter.future;
      player.engine = badgeEngine;
      final cubit = BloomeePlayerCubit(player);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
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
            home: Scaffold(
              body: Center(
                child: SourceQualityBadge(
                  routeProvider: () {
                    routeCalls++;
                    return Future.value(AudioRouteInfo.unknown);
                  },
                  networkLabelProvider: () {
                    netCalls++;
                    throw StateError('unattached network boom');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(hiRes.compactBadge));
      await tester.pump();

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      refreshCompleter.complete(hiRes);
      await tester.pumpAndSettle();

      expect(routeCalls, 0);
      expect(netCalls, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('engine.outputInfo throwing shows Output unavailable',
        (tester) async {
      final player = TestMusicPlayer();
      final badgeEngine = _BadgeEngine()
        ..sourceSubject.add(hiRes)
        ..onOutputInfo = () async => throw StateError('outputInfo boom');
      player.engine = badgeEngine;
      final cubit = BloomeePlayerCubit(player);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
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
            home: Scaffold(
              body: Center(
                child: SourceQualityBadge(
                  routeProvider: () async => const AudioRouteInfo(
                    kind: AudioRouteKind.wired,
                  ),
                  networkLabelProvider: () async => 'Wi-Fi',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(hiRes.compactBadge));
      await tester.pumpAndSettle();

      expect(find.text('Audio Signal'), findsOneWidget);
      final summaryFinder = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Source (pre-mixer)'),
      );
      final text = tester.widget<Text>(summaryFinder).data!;
      expect(text, contains('Post-mixer output\nOutput unavailable'));
      expect(text, contains('Output route\nWired headphones'));
      expect(text, contains('Network\nWi-Fi'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('pending Completer futures resolve late cleanly at 320x700',
        (tester) async {
      final routeCompleter = Completer<AudioRouteInfo>();
      final netCompleter = Completer<String?>();
      final player = TestMusicPlayer();
      final badgeEngine = _BadgeEngine()..sourceSubject.add(hiRes);
      player.engine = badgeEngine;
      final cubit = BloomeePlayerCubit(player);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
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
            home: Scaffold(
              body: Center(
                child: SourceQualityBadge(
                  routeProvider: () => routeCompleter.future,
                  networkLabelProvider: () => netCompleter.future,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(hiRes.compactBadge));
      await tester.pumpAndSettle();

      Finder summaryFinder() => find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('Source (pre-mixer)'),
          );

      final initialText = tester.widget<Text>(summaryFinder()).data!;
      expect(initialText, isNot(contains('Output route')));
      expect(initialText, isNot(contains('Network')));
      expect(initialText, isNot(contains('Wireless note')));
      expect(tester.takeException(), isNull);

      const longBtName =
          'OnePlus Buds Pro 3 Very Long Name Edition Wireless Headphones';
      routeCompleter.complete(
        const AudioRouteInfo(
          kind: AudioRouteKind.bluetooth,
          name: longBtName,
        ),
      );
      await tester.pumpAndSettle();

      final afterRoute = tester.widget<Text>(summaryFinder()).data!;
      expect(afterRoute, contains('Output route\nBluetooth ($longBtName)'));
      expect(afterRoute, isNot(contains('Network')));
      expect(afterRoute, contains('Wireless note'));
      expect(tester.takeException(), isNull);

      netCompleter.complete('Mobile Data');
      await tester.pumpAndSettle();

      final finalText = tester.widget<Text>(summaryFinder()).data!;
      expect(finalText, contains('Output route\nBluetooth ($longBtName)'));
      expect(finalText, contains('Network\nMobile Data'));
      expect(finalText, contains('Wireless note'));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'closing dialog mid-flight then rejecting both futures stays clean',
        (tester) async {
      final routeCompleter = Completer<AudioRouteInfo>();
      final netCompleter = Completer<String?>();
      final player = TestMusicPlayer();
      final badgeEngine = _BadgeEngine()..sourceSubject.add(hiRes);
      player.engine = badgeEngine;
      final cubit = BloomeePlayerCubit(player);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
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
            home: Scaffold(
              body: Center(
                child: SourceQualityBadge(
                  routeProvider: () => routeCompleter.future,
                  networkLabelProvider: () => netCompleter.future,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(hiRes.compactBadge));
      await tester.pumpAndSettle();
      expect(find.text('Audio Signal'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Audio Signal'), findsNothing);

      routeCompleter.completeError(StateError('late route boom'));
      netCompleter.completeError(StateError('late network boom'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 2 — SettingsState & SettingsCubit replayGainFallback', () {
    test('SettingsInitial defaults and copyWith update replayGainFallback', () {
      final initial = SettingsInitial();
      expect(initial.replayGainFallback, ReplayGainFallbackValues.off);

      final updated = initial.copyWith(
        replayGainFallback: ReplayGainFallbackValues.quiet,
      );
      expect(updated.replayGainFallback, ReplayGainFallbackValues.quiet);
      expect(updated, isNot(equals(initial)));
      expect(updated.replayGainMode, initial.replayGainMode);
    });

    test('SettingsCubit normalizes invalid stored value to off', () async {
      final repo = _FakeSettingsRepository(strings: {
        SettingKeys.downPathSetting: '/tmp/dl',
        SettingKeys.replayGainFallback: 'loud',
      });
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);

      final ready = await cubit.stream.firstWhere((s) => s.settingsReady);
      expect(ready.replayGainFallback, ReplayGainFallbackValues.off);
    });

    test('SettingsCubit normalizes stored casing/whitespace and persists writes',
        () async {
      final repo = _FakeSettingsRepository(strings: {
        SettingKeys.downPathSetting: '/tmp/dl',
        SettingKeys.replayGainFallback: ' Quiet ',
      });
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);

      final ready = await cubit.stream.firstWhere((s) => s.settingsReady);
      expect(ready.replayGainFallback, ReplayGainFallbackValues.quiet);

      await cubit.setReplayGainFallback('BALANCED');
      expect(
        cubit.state.replayGainFallback,
        ReplayGainFallbackValues.balanced,
      );
      expect(
        repo.strings[SettingKeys.replayGainFallback],
        ReplayGainFallbackValues.balanced,
      );

      await cubit.setReplayGainFallback('bogus');
      expect(cubit.state.replayGainFallback, ReplayGainFallbackValues.off);
      expect(
        repo.strings[SettingKeys.replayGainFallback],
        ReplayGainFallbackValues.off,
      );
    });

    test(
        'RACE D: slow quiet then fast off settles on off in state and repo',
        () async {
      final repo = _FakeSettingsRepository(strings: {
        SettingKeys.downPathSetting: '/tmp/dl',
      });
      final cubit = SettingsCubit(
        repo,
        backupRepository: _FakeBackupRepository(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.settingsReady);
      repo.putStrCalls.clear();

      final quietEntered = Completer<void>();
      final quietRelease = Completer<void>();
      var stalledOnce = false;
      repo.onPutSettingStr = (key, value) async {
        if (!stalledOnce &&
            key == SettingKeys.replayGainFallback &&
            value == ReplayGainFallbackValues.quiet) {
          stalledOnce = true;
          quietEntered.complete();
          await quietRelease.future;
        }
      };

      final fQuiet = cubit.setReplayGainFallback('quiet');
      await quietEntered.future;
      final fBalanced = cubit.setReplayGainFallback('balanced');
      final fOff = cubit.setReplayGainFallback('off');

      quietRelease.complete();
      await Future.wait([fQuiet, fBalanced, fOff]);

      expect(cubit.state.replayGainFallback, ReplayGainFallbackValues.off);
      expect(
        repo.strings[SettingKeys.replayGainFallback],
        ReplayGainFallbackValues.off,
      );
      expect(
        repo.putStrCalls
            .where((entry) => entry.$1 == SettingKeys.replayGainFallback)
            .map((entry) => entry.$2)
            .toList(),
        [
          ReplayGainFallbackValues.quiet,
          ReplayGainFallbackValues.off,
        ],
      );
    });
  });
}
