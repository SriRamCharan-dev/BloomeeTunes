import 'dart:io';
import 'dart:typed_data';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/backup/backup_settings_policy.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/player/eq_dynamics.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/buds_pro_3.dart';
import 'package:Bloomee/services/player/source_audio_info.dart';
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
        high);
  });
  test(
      'smart lossless and hi-res selection handles untagged and hi-res fallback',
      () {
    const hd192 = StreamSource(
      url: 'https://example.org/hd192',
      format: 'flac;bits=24;rate=192000',
      quality: Quality.lossless,
    );
    const cd16 = StreamSource(
      url: 'https://example.org/cd16',
      format: 'flac;bits=16;rate=44100',
      quality: Quality.lossless,
    );
    const bitsOnly = StreamSource(
      url: 'https://example.org/bits-only',
      format: 'flac;bits=24',
      quality: Quality.lossless,
    );
    const rateOnly = StreamSource(
      url: 'https://example.org/rate-only',
      format: 'flac;rate=96000',
      quality: Quality.lossless,
    );
    // Lossless accepts untagged Quality.lossless over high lossy.
    expect(
      StreamQualitySelector.selectPlaybackStream([high, cd],
          preference: AudioStreamQualityPreference.lossless),
      cd,
    );
    // Lossless prefers explicit CD rate over untagged when both exist.
    expect(
      StreamQualitySelector.selectPlaybackStream([cd, cd16, hd],
          preference: AudioStreamQualityPreference.lossless),
      cd16,
    );
    // Lossless does not skip Hi-Res when only Hi-Res + lossy exist; picks
    // the lowest-rate Hi-Res option to stay lossless cleanly.
    expect(
      StreamQualitySelector.selectPlaybackStream([hd192, hd, high],
          preference: AudioStreamQualityPreference.lossless),
      hd,
    );
    // Hi-Res prefers highest explicit >=24-bit and >48 kHz.
    expect(
      StreamQualitySelector.selectPlaybackStream([cd, hd, hd192],
          preference: AudioStreamQualityPreference.hiRes),
      hd192,
    );
    // Hi-Res falls back to untagged or partial-metadata lossless over lossy.
    expect(
      StreamQualitySelector.selectPlaybackStream([high, cd],
          preference: AudioStreamQualityPreference.hiRes),
      cd,
    );
    expect(
      StreamQualitySelector.selectPlaybackStream([high, bitsOnly],
          preference: AudioStreamQualityPreference.hiRes),
      bitsOnly,
    );
    expect(
      StreamQualitySelector.selectPlaybackStream([high, rateOnly],
          preference: AudioStreamQualityPreference.hiRes),
      rateOnly,
    );
    expect(StreamQualitySelector.parseResolution(hd), (24, 96000));
    expect(StreamQualitySelector.parseResolution(cd), (0, 0));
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
    expect(SpatialMode.headphones.filter(88), isNot(contains('aresample')));
    expect(SpatialMode.headphones.filter(88, sampleRate: 44100),
        contains('adelay=17S'));
    expect(SpatialMode.headphones.filter(88, sampleRate: 44100),
        isNot(contains('aresample')));
    expect(SpatialMode.headphones.filter(88, sampleRate: 96000),
        contains('adelay=37S'));
    expect(SpatialMode.headphones.filter(88, sampleRate: 96000),
        isNot(contains('aresample')));
    expect(SpatialMode.headphones.filter(88, sampleRate: 0),
        contains('adelay=18S'));
    expect(SpatialMode.headphones.filter(88, sampleRate: -44100),
        contains('adelay=18S'));
    expect(SpatialMode.surround.filter(88), contains('[room]'));
    expect(SpatialMode.surround.filter(88, sampleRate: 96000),
        isNot(contains('aresample')));
  });
  test(
      'EQ auto-preamp and soft limiter prevent clipping without cutting flat curves',
      () {
    expect(computeAutoPreampDb(List.filled(10, 0.0)), 0.0);
    for (final profile in BudsPro3.values) {
      expect(computeAutoPreampDb(profile.gains), 0.0);
      final chainNoLimiter = buildEqualizerFilterChain(
        gains: profile.gains,
        includeFilterLimiter: false,
      );
      expect(chainNoLimiter, contains('equalizer='));
      expect(chainNoLimiter, isNot(contains('alimiter')));
      expect(chainNoLimiter, isNot(contains('volume=')));
    }
    expect(
      buildEqualizerFilterChain(
        gains: List.filled(10, 0.0),
        includeFilterLimiter: true,
      ),
      isEmpty,
    );

    final singleBoost = [0.0, 0.0, 0.0, 0.0, 0.0, 6.0, 0.0, 0.0, 0.0, 0.0];
    final singlePreamp = computeAutoPreampDb(singleBoost);
    expect(singlePreamp, closeTo(-6.0, 0.1));
    expect(preampVolumeMultiplier(-6.0), closeTo(0.7943, 0.001));
    expect(preampVolumeMultiplier(0.0), 1.0);

    final bassBoost = [6.0, 5.0, 4.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    final bassPreamp = computeAutoPreampDb(bassBoost);
    expect(bassPreamp, lessThan(-6.0));
    final desktopChain = buildEqualizerFilterChain(
      gains: bassBoost,
      includeFilterLimiter: true,
    );
    expect(desktopChain, contains('volume='));
    expect(
      desktopChain,
      contains('alimiter=limit=0.95:attack=5:release=50:level=disabled'),
    );
    final androidChain = buildEqualizerFilterChain(
      gains: bassBoost,
      includeFilterLimiter: false,
    );
    expect(androidChain, isNot(contains('volume=')));
    expect(androidChain, isNot(contains('alimiter')));
  });
  test('SourceAudioInfo formats lossy, lossless, and hi-res streams honestly',
      () {
    expect(SourceAudioInfo.parse(), isNull);
    expect(
      SourceAudioInfo.parse(codec: '', bitrate: '0', sampleRate: ''),
      isNull,
    );

    final opus = SourceAudioInfo.parse(
      codec: 'opus',
      bitrate: '128000.0',
      sampleRate: '48000',
      format: 'floatp',
      channels: 'stereo',
      audioOutput: 'audiotrack',
    )!;
    expect(opus.isLossless, isFalse);
    expect(opus.bitDepth, isNull);
    expect(opus.compactBadge, '128 kbps Opus');
    expect(opus.detailSummary, contains('Output backend: audiotrack'));

    final aac = SourceAudioInfo.parse(
      codec: 'aac',
      bitrate: '320000',
      sampleRate: '44100',
      format: 'fltp',
    )!;
    expect(aac.compactBadge, '320 kbps AAC');
    expect(aac.sampleRateLabel, '44.1 kHz');

    final flacCd = SourceAudioInfo.parse(
      codec: 'flac',
      bitrate: '850000',
      sampleRate: '44100',
      format: 's16p',
    )!;
    expect(flacCd.isLossless, isTrue);
    expect(flacCd.isHiRes, isFalse);
    expect(flacCd.compactBadge, '16-bit/44.1 kHz FLAC');

    final flacHiResHint = SourceAudioInfo.parse(
      codec: 'flac',
      bitrate: '3100000',
      sampleRate: '96000',
      format: 's32p',
      explicitBits: 24,
    )!;
    expect(flacHiResHint.isHiRes, isTrue);
    expect(flacHiResHint.compactBadge, '24-bit/96 kHz FLAC');

    // Without explicit bits metadata, FFmpeg's s32p output for FLAC is ambiguous.
    final flacUnknownDepth = SourceAudioInfo.parse(
      codec: 'flac',
      sampleRate: '96000',
      format: 's32p',
    )!;
    expect(flacUnknownDepth.bitDepth, isNull);
    expect(flacUnknownDepth.compactBadge, 'FLAC · 96 kHz');
  });
  test('ReplayGain, Android AO, and auto-download settings validate cleanly',
      () {
    expect(ReplayGainMode.fromStored('track'), ReplayGainMode.track);
    expect(ReplayGainMode.fromStored('album'), ReplayGainMode.album);
    expect(ReplayGainMode.fromStored('invalid'), ReplayGainMode.off);
    expect(AndroidAudioOutput.fromStored('audiotrack'),
        AndroidAudioOutput.audioTrack);
    expect(
        AndroidAudioOutput.fromStored('opensles'), AndroidAudioOutput.openSles);
    expect(AndroidAudioOutput.fromStored('unknown'),
        AndroidAudioOutput.audioTrack);
    expect(BackupSettingsPolicy.valid(SettingKeys.replayGainMode, 'track'),
        isTrue);
    expect(BackupSettingsPolicy.valid(SettingKeys.replayGainMode, 'loud'),
        isFalse);
    expect(
        BackupSettingsPolicy.valid(
            SettingKeys.androidAudioOutput, 'audiotrack'),
        isTrue);
    expect(BackupSettingsPolicy.valid(SettingKeys.androidAudioOutput, 'aaudio'),
        isFalse);
    expect(BackupSettingsPolicy.valid(SettingKeys.autoDownloadLiked, true),
        isTrue);
    expect(BackupSettingsPolicy.valid(SettingKeys.autoDownloadWifiOnly, false),
        isTrue);
  });
}
