import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:flutter_test/flutter_test.dart';

StreamSource _s(
  String id,
  Quality quality,
  String format, {
  BigInt? expiresAt,
}) =>
    StreamSource(
      url: 'https://example.org/$id',
      quality: quality,
      format: format,
      expiresAt: expiresAt,
    );

void main() {
  group('Phase 1 — StreamQualitySelector', () {
    test('High prefers lossy Quality.high before Quality.lossless', () {
      final highOpus = _s('high', Quality.high, 'opus;rate=48000;kbps=256');
      final flac = _s('flac', Quality.lossless, 'flac;bits=16;rate=44100');

      expect(
        StreamQualitySelector.selectPlaybackStream(
          [flac, highOpus],
          preference: AudioStreamQualityPreference.high,
        ),
        highOpus,
      );

      // Still falls back to lossless if no lossy tiers exist.
      expect(
        StreamQualitySelector.selectPlaybackStream(
          [flac],
          preference: AudioStreamQualityPreference.high,
        ),
        flac,
      );
    });

    test('ranks lossy codecs inside the same Quality tier (Opus 48k > Vorbis > AAC > MP3)',
        () {
      final mp3 = _s('mp3', Quality.high, 'mp3;kbps=320');
      final aac = _s('aac', Quality.high, 'mp4a;kbps=256');
      final vorbis = _s('ogg', Quality.high, 'vorbis;kbps=320');
      final opus44 = _s('opus44', Quality.high, 'opus;rate=44100;kbps=160');
      final opus48 = _s('opus48', Quality.high, 'opus;rate=48000;kbps=160');

      expect(
        StreamQualitySelector.selectPlaybackStream(
          [mp3, aac, vorbis, opus44, opus48],
          preference: AudioStreamQualityPreference.high,
        ),
        opus48,
      );
      expect(
        StreamQualitySelector.selectPlaybackStream(
          [mp3, aac, vorbis],
          preference: AudioStreamQualityPreference.high,
        ),
        vorbis,
      );
      expect(
        StreamQualitySelector.selectPlaybackStream(
          [mp3, aac],
          preference: AudioStreamQualityPreference.high,
        ),
        aac,
      );
    });

    test('parses explicit bitrate metadata and prefers higher bitrate within identical codec',
        () {
      final opus128 = _s('128', Quality.medium, 'opus;rate=48000;kbps=128');
      final opus160 = _s('160', Quality.medium, 'opus;rate=48000;bps=160000');
      final opus256 = _s('256', Quality.high, 'opus;rate=48000;bitrate=256');

      expect(StreamQualitySelector.parseFormatBitrateBps(opus128), 128000);
      expect(StreamQualitySelector.parseFormatBitrateBps(opus160), 160000);
      expect(StreamQualitySelector.parseFormatBitrateBps(opus256), 256000);
      expect(
        StreamQualitySelector.parseFormatBitrateBps(
          _s('plain', Quality.high, 'opus'),
        ),
        0,
      );
      expect(
        StreamQualitySelector.selectPlaybackStream(
          [opus128, opus160],
          preference: AudioStreamQualityPreference.medium,
        ),
        opus160,
      );
    });
  });

  group('Phase 1 — resolveNetworkStreamQuality', () {
    test('picks Wi-Fi vs Mobile Data profile and falls back cleanly to legacy quality', () {
      expect(
        resolveNetworkStreamQuality(
          wifiQuality: 'Lossless',
          mobileQuality: 'Medium',
          legacyQuality: 'High',
          route: NetworkRouteType.wifi,
        ),
        AudioStreamQualityPreference.lossless,
      );
      expect(
        resolveNetworkStreamQuality(
          wifiQuality: 'Lossless',
          mobileQuality: 'Medium',
          legacyQuality: 'High',
          route: NetworkRouteType.mobile,
        ),
        AudioStreamQualityPreference.medium,
      );
      expect(
        resolveNetworkStreamQuality(
          wifiQuality: null,
          mobileQuality: '',
          legacyQuality: 'Low',
          route: NetworkRouteType.mobile,
        ),
        AudioStreamQualityPreference.low,
      );
      expect(
        resolveNetworkStreamQuality(
          wifiQuality: 'Hi-Res',
          mobileQuality: 'Low',
          legacyQuality: 'High',
          route: NetworkRouteType.other,
        ),
        AudioStreamQualityPreference.high,
      );
    });
  });

  group('Phase 1 — StreamBufferProfile', () {
    test('scales demuxer buffers for lossy vs lossless on mobile and Wi-Fi', () {
      final lossyWifi = StreamBufferProfile.forStream(
        isLosslessOrHiRes: false,
        isWifi: true,
      );
      final lossyMobile = StreamBufferProfile.forStream(
        isLosslessOrHiRes: false,
        isWifi: false,
      );
      final losslessMobile = StreamBufferProfile.forStream(
        isLosslessOrHiRes: true,
        isWifi: false,
      );
      final losslessWifi = StreamBufferProfile.forStream(
        isLosslessOrHiRes: true,
        isWifi: true,
      );

      expect(lossyWifi, StreamBufferProfile.lossy);
      expect(lossyMobile, StreamBufferProfile.lossy);
      expect(lossyWifi.maxBytes, 4 * 1024 * 1024);
      expect(losslessMobile.maxBytes, 12 * 1024 * 1024);
      expect(losslessMobile.cacheSecs, 30);
      expect(losslessWifi.maxBytes, 24 * 1024 * 1024);
      expect(losslessWifi.cacheSecs, 45);
    });
  });
}
