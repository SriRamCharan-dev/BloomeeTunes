import 'dart:io';
import 'dart:typed_data';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/buds_pro_3.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer, Player;
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Buds Pro 3 presets are identifiable, editable and cut-only', () {
    for (final profile in BudsPro3.values) {
      expect(profile.gains, hasLength(10));
      expect(profile.gains, everyElement(inInclusiveRange(-4.0, 0.0)));
      expect(BudsPro3.match(profile.gains), profile);
      final edited = [...profile.gains]..[0] = 1;
      expect(BudsPro3.match(edited), isNull);
    }
    expect(BudsPro3.match(List.filled(10, 0)), isNull);
  });
  final library = Platform.environment['MPV_TEST_LIBRARY'];
  test('native graph, HDMI guards and reset on ordinary playback', () async {
    MediaKit.ensureInitialized(libmpv: library);
    final a = Player();
    final b = Player();
    final engine = PlayerEngine(playerA: a, playerB: b);
    final temp = await Directory.systemTemp.createTemp('spatial');
    try {
      // One second of silent 48 kHz stereo PCM.
      final bytes = Uint8List(44 + 192000);
      final data = ByteData.sublistView(bytes);
      bytes.setAll(0, 'RIFF'.codeUnits);
      bytes.setAll(8, 'WAVEfmt '.codeUnits);
      bytes.setAll(36, 'data'.codeUnits);
      for (final entry in {
        4: bytes.length - 8,
        16: 16,
        24: 48000,
        28: 192000,
        40: 192000
      }.entries) {
        data.setUint32(entry.key, entry.value, Endian.little);
      }
      for (final entry in {20: 1, 22: 2, 32: 4, 34: 16}.entries) {
        data.setUint16(entry.key, entry.value, Endian.little);
      }
      final wav =
          await File.fromUri(temp.uri.resolve('test.wav')).writeAsBytes(bytes);
      // A pending preload must never reappear after a clear or stop.
      final stale = engine.preloadNext(wav.uri);
      await engine.clearPreload();
      expect(await stale, isFalse);
      expect(engine.isPreloaded, isFalse);
      final native = a.platform as NativePlayer;
      await engine.setSpatialMode(SpatialMode.headphones, 88);
      await engine.setEqualizerEnabled(true);
      await engine.setEqualizerBandGain(3, -1, immediate: true);
      for (final player in [a, b]) {
        final af = await (player.platform as NativePlayer).getProperty('af');
        expect(af, contains('equalizer'));
        expect(af, contains('adelay'));
      }
      await engine.setSpatialMode(SpatialMode.off, 88);
      for (final profile in BudsPro3.values) {
        await engine.setEqualizerBandGains(profile.gains, immediate: true);
        final af = await native.getProperty('af');
        expect(af, contains('equalizer'));
        expect(af, isNot(contains('adelay')));
        expect(
            BudsPro3.match(engine.equalizerBands.map((b) => b.gain).toList()),
            profile);
      }
      await engine.setEqualizerEnabled(false);
      expect(await native.getProperty('af'), isEmpty);
      await engine.setEqualizerEnabled(true);
      engine.crossfadeDuration = const Duration(seconds: 2);
      await engine.setSpatialMode(SpatialMode.hdmi, 88);
      expect(engine.crossfadeDuration, Duration.zero);
      expect(await engine.preloadNext(wav.uri), isFalse);
      await engine.openDirect(wav.uri, autoPlay: false, atmos: true);
      expect(await native.getProperty('audio-spdif'), contains('eac3'));
      expect(await native.getProperty('af'), isEmpty);
      await engine.stop();
      await engine.setSpatialMode(SpatialMode.off, 88);
      final result = await engine.openDirect(wav.uri, autoPlay: false);
      expect(result, isA<EngineSuccess>());
      expect(await native.getProperty('audio-spdif'), isEmpty);
      expect(await native.getProperty('af'), contains('equalizer'));
      expect(engine.crossfadeDuration.inSeconds, 2);

      // Emulate a headset disconnect while two local players overlap.
      await engine.setVolume(0);
      await engine.play();
      expect(await engine.preloadNext(wav.uri), isTrue);
      expect(
          await engine.crossfadeToPreloaded(const Duration(milliseconds: 450)),
          isA<EngineSuccess>());
      await engine.pause();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(a.state.playing, isFalse);
      expect(b.state.playing, isFalse);

      // Switching immediately must cancel the outstanding fade cleanup.
      await engine.stop();
      expect(await engine.openDirect(wav.uri, autoPlay: false),
          isA<EngineSuccess>());
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(engine.playing, isFalse);
      expect(engine.isPreloaded, isFalse);
    } finally {
      await engine.dispose();
      await temp.delete(recursive: true);
    }
  },
      skip: library == null
          ? 'Set MPV_TEST_LIBRARY to a full libmpv build.'
          : false);

  const high = StreamSource(
      url: 'https://example.org/high', format: 'aac', quality: Quality.high);
  const cd = StreamSource(
      url: 'https://example.org/cd', format: 'flac', quality: Quality.lossless);
  const hd = StreamSource(
      url: 'https://example.org/hd',
      format: 'flac;bits=24;rate=96000',
      quality: Quality.lossless);
  const spatial = StreamSource(
      url: 'https://example.org/spatial',
      format: 'ec-3;atmos=true;channels=6',
      quality: Quality.high);
  const pref = AudioStreamQualityPreference.hiRes;
  test('settings round trip and old bitrates still work', () {
    for (final quality in AudioStreamQualityPreference.values) {
      expect(AudioStreamQualityPreferenceX.fromStored(quality.label), quality);
    }
    expect(AudioStreamQualityPreferenceX.fromStored('320 kbps'),
        AudioStreamQualityPreference.high);
    expect(SpatialMode.restore('hdmi', android: false), SpatialMode.off);
    expect(SpatialMode.restore('android', android: false), SpatialMode.off);
    expect(SpatialMode.restore('android', android: true), SpatialMode.android);
  });
  test('resolution requires lossless and explicit depth and rate', () {
    final expired = StreamSource(
        url: hd.url,
        format: hd.format,
        quality: Quality.lossless,
        expiresAt: BigInt.zero);
    final fake =
        StreamSource(url: hd.url, format: hd.format, quality: Quality.high);
    expect(
        StreamQualitySelector.selectPlaybackStream([cd, hd], preference: pref),
        hd);
    expect(
        StreamQualitySelector.selectPlaybackStream([hd, cd],
            preference: AudioStreamQualityPreference.lossless),
        cd);
    expect(
        StreamQualitySelector.selectPlaybackStream([expired, fake, cd],
            preference: pref),
        cd);
    expect(
        StreamQualitySelector.selectPlaybackStream([expired, high],
            preference: pref),
        high);
    expect(
        StreamQualitySelector.selectPlaybackStream([expired], preference: pref),
        isNull);
    expect(
        StreamQualitySelector.selectPlaybackStream([high, cd],
            preference: AudioStreamQualityPreference.high),
        cd);
  });
  test('only explicitly signalled formats take route priority', () {
    const plain = StreamSource(
        url: 'https://example.org/atmos',
        format: 'eac3',
        quality: Quality.high);
    expect(StreamQualitySelector.isAtmos(plain), isFalse);
    expect(
        StreamQualitySelector.selectPlaybackStream([plain, hd, spatial],
            preference: pref),
        hd);
    expect(
        StreamQualitySelector.selectPlaybackStream([plain, hd, spatial],
            preference: pref, preferAtmos: true),
        spatial);
    expect(
        StreamQualitySelector.selectPlaybackStream([plain, hd, spatial],
            preference: pref, preferSurround: true),
        spatial);
  });
  test('DSP is bounded and off for native and bitstream paths', () {
    for (final mode in [
      SpatialMode.off,
      SpatialMode.hdmi,
      SpatialMode.android
    ]) {
      expect(mode.filter(88), isEmpty);
    }
    expect(SpatialMode.headphones.filter(0), SpatialMode.headphones.filter(70));
    expect(SpatialMode.headphones.filter(88), contains('adelay=18S'));
    expect(SpatialMode.surround.filter(88), contains('[room]'));
  });
}
