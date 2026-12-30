import 'package:Bloomee/core/models/exported.dart';
import 'package:flutter/foundation.dart';

enum AudioStreamQualityPreference {
  low,
  medium,
  high,
  lossless,
  hiRes,
}

enum NetworkRouteType {
  wifi,
  mobile,
  other,
}

/// Adaptive libmpv demuxer/cache profile tuned per stream class & network type.
@immutable
class StreamBufferProfile {
  final int maxBytes;
  final int maxBackBytes;
  final int cacheSecs;
  final int readaheadSecs;

  const StreamBufferProfile({
    required this.maxBytes,
    required this.maxBackBytes,
    required this.cacheSecs,
    required this.readaheadSecs,
  });

  static const lossy = StreamBufferProfile(
    maxBytes: 4 * 1024 * 1024,
    maxBackBytes: 1024 * 1024,
    cacheSecs: 20,
    readaheadSecs: 20,
  );

  static const losslessMobile = StreamBufferProfile(
    maxBytes: 12 * 1024 * 1024,
    maxBackBytes: 2 * 1024 * 1024,
    cacheSecs: 30,
    readaheadSecs: 30,
  );

  static const losslessWifi = StreamBufferProfile(
    maxBytes: 24 * 1024 * 1024,
    maxBackBytes: 4 * 1024 * 1024,
    cacheSecs: 45,
    readaheadSecs: 45,
  );

  static StreamBufferProfile forStream({
    required bool isLosslessOrHiRes,
    required bool isWifi,
  }) {
    if (!isLosslessOrHiRes) return lossy;
    return isWifi ? losslessWifi : losslessMobile;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StreamBufferProfile &&
          other.maxBytes == maxBytes &&
          other.maxBackBytes == maxBackBytes &&
          other.cacheSecs == cacheSecs &&
          other.readaheadSecs == readaheadSecs;

  @override
  int get hashCode =>
      Object.hash(maxBytes, maxBackBytes, cacheSecs, readaheadSecs);
}

extension AudioStreamQualityPreferenceX on AudioStreamQualityPreference {
  String get label {
    switch (this) {
      case AudioStreamQualityPreference.low:
        return 'Low';
      case AudioStreamQualityPreference.medium:
        return 'Medium';
      case AudioStreamQualityPreference.high:
        return 'High';
      case AudioStreamQualityPreference.lossless:
        return 'Lossless';
      case AudioStreamQualityPreference.hiRes:
        return 'Hi-Res';
    }
  }

  static AudioStreamQualityPreference fromStored(String? value) {
    switch (normalizeStoredStreamQualityLabel(value)) {
      case 'Low':
        return AudioStreamQualityPreference.low;
      case 'Lossless':
        return AudioStreamQualityPreference.lossless;
      case 'Hi-Res':
        return AudioStreamQualityPreference.hiRes;
      case 'High':
        return AudioStreamQualityPreference.high;
      default:
        return AudioStreamQualityPreference.medium;
    }
  }
}

String normalizeStoredStreamQualityLabel(
  String? value, {
  String fallback = 'Medium',
}) {
  final normalized = value?.trim().toLowerCase();
  switch (normalized) {
    case 'low':
    case '96 kbps':
    case '96kbps':
    case '64 kbps':
    case '64kbps':
      return AudioStreamQualityPreference.low.label;
    case 'medium':
    case '160 kbps':
    case '160kbps':
    case '128 kbps':
    case '128kbps':
      return AudioStreamQualityPreference.medium.label;
    case 'lossless':
      return AudioStreamQualityPreference.lossless.label;
    case 'hi-res':
      return AudioStreamQualityPreference.hiRes.label;
    case 'high':
    case '320 kbps':
    case '320kbps':
    case '256 kbps':
    case '256kbps':
      return AudioStreamQualityPreference.high.label;
    default:
      return fallback;
  }
}

/// Resolves the active streaming preference from separate Wi-Fi / Mobile
/// settings while staying backward-compatible with legacy [legacyQuality].
AudioStreamQualityPreference resolveNetworkStreamQuality({
  required String? wifiQuality,
  required String? mobileQuality,
  required String? legacyQuality,
  required NetworkRouteType route,
}) {
  final legacyNorm = normalizeStoredStreamQualityLabel(
    legacyQuality,
    fallback: AudioStreamQualityPreference.high.label,
  );
  final selectedLabel = switch (route) {
    NetworkRouteType.wifi =>
      wifiQuality != null && wifiQuality.trim().isNotEmpty
          ? normalizeStoredStreamQualityLabel(wifiQuality, fallback: legacyNorm)
          : legacyNorm,
    NetworkRouteType.mobile =>
      mobileQuality != null && mobileQuality.trim().isNotEmpty
          ? normalizeStoredStreamQualityLabel(mobileQuality,
              fallback: legacyNorm)
          : legacyNorm,
    NetworkRouteType.other => legacyNorm,
  };
  return AudioStreamQualityPreferenceX.fromStored(selectedLabel);
}

Map<String, String>? streamHeadersToMap(List<(String, String)>? headers) {
  if (headers == null || headers.isEmpty) {
    return null;
  }

  final mapped = <String, String>{};
  for (final (key, value) in headers) {
    final normalizedKey = key.trim();
    if (normalizedKey.isEmpty) {
      continue;
    }
    mapped[normalizedKey] = value;
  }

  return mapped.isEmpty ? null : mapped;
}

class StreamQualitySelector {
  static const Map<AudioStreamQualityPreference, List<Quality>> _fallbackOrder =
      {
    AudioStreamQualityPreference.low: [
      Quality.low,
      Quality.medium,
      Quality.high,
      Quality.lossless,
    ],
    AudioStreamQualityPreference.medium: [
      Quality.medium,
      Quality.high,
      Quality.low,
      Quality.lossless,
    ],
    // High prefers lossy High before Lossless so users on High do not silently
    // pull 1,000-3,000+ kbps FLAC streams over mobile data.
    AudioStreamQualityPreference.high: [
      Quality.high,
      Quality.medium,
      Quality.low,
      Quality.lossless,
    ],
    AudioStreamQualityPreference.lossless: [
      Quality.lossless,
      Quality.high,
      Quality.medium,
      Quality.low,
    ],
    AudioStreamQualityPreference.hiRes: [
      Quality.lossless,
      Quality.high,
      Quality.medium,
      Quality.low,
    ],
  };

  // Optional plugin format parameters, e.g. flac;bits=24;rate=96000.
  // Do not infer resolution or Dolby metadata from bitrate or file names.
  static (int bits, int rate) parseResolution(StreamSource source) {
    int field(String name) {
      final match = RegExp('(?:^|;)\\s*$name\\s*=\\s*([0-9]+)\\s*(?:;|\$)',
              caseSensitive: false)
          .firstMatch(source.format);
      return int.tryParse(match?.group(1) ?? '') ?? 0;
    }

    return (field('bits'), field('rate'));
  }

  /// Parses explicit bitrate metadata from [StreamSource.format] (e.g.
  /// `opus;bitrate=256000`, `aac;kbps=256`, `opus;bps=160000`).
  /// Never guesses from URLs or filenames.
  static int parseFormatBitrateBps(StreamSource source) {
    int? field(String name) {
      final match = RegExp('(?:^|;)\\s*$name\\s*=\\s*([0-9]+)\\s*(?:;|\$)',
              caseSensitive: false)
          .firstMatch(source.format);
      return int.tryParse(match?.group(1) ?? '');
    }

    final bps = field('bps');
    if (bps != null && bps > 0) return bps;
    final bitrate = field('bitrate');
    if (bitrate != null && bitrate > 0) {
      // Values <= 20000 are conventionally kbps (e.g. bitrate=320); larger are bps.
      return bitrate <= 20000 ? bitrate * 1000 : bitrate;
    }
    final kbps = field('kbps');
    if (kbps != null && kbps > 0) return kbps * 1000;
    return 0;
  }

  /// Perceptual efficiency rank for lossy tie-breaking within the same
  /// [Quality] tier: Opus > Vorbis > AAC/M4A > E-AC-3/AC-3 > MP3 > unknown.
  static int lossyCodecRank(StreamSource source) {
    final head = source.format.trim().split(';').first.trim().toLowerCase();
    if (head.contains('opus')) return 50;
    if (head.contains('vorbis') || head == 'ogg' || head == 'audio/ogg') {
      return 40;
    }
    if (head.contains('mp4a') ||
        head.contains('aac') ||
        head.contains('m4a') ||
        head.contains('audio/mp4')) {
      return 30;
    }
    if (head.contains('ec-3') ||
        head.contains('eac3') ||
        head.contains('e-ac-3') ||
        head.contains('ac-3')) {
      return 20;
    }
    if (head.contains('mp3') || head.contains('mpeg')) return 10;
    return 0;
  }

  static bool isAtmos(StreamSource source) => RegExp(
          r'^(?:audio/)?(?:e-?ac-?3|ec-3|truehd)\s*;(?:[^;]*;)*\s*atmos\s*=\s*(?:1|true)\s*(?:;|$)',
          caseSensitive: false)
      .hasMatch(source.format.trim());

  static bool isSurround(StreamSource source) =>
      RegExp(r'(?:^|;)\s*channels\s*=\s*(?:6|5\.1)\s*(?:;|$)',
              caseSensitive: false)
          .hasMatch(source.format);

  static StreamSource _pickBestLossy(List<StreamSource> matches) {
    var best = matches.first;
    var bestCodec = lossyCodecRank(best);
    var bestRate = parseResolution(best).$2;
    var bestIs48kOpus = bestCodec == 50 && bestRate == 48000 ? 1 : 0;
    var bestBitrate = parseFormatBitrateBps(best);

    for (var i = 1; i < matches.length; i++) {
      final candidate = matches[i];
      final codec = lossyCodecRank(candidate);
      final rate = parseResolution(candidate).$2;
      final is48kOpus = codec == 50 && rate == 48000 ? 1 : 0;
      final bitrate = parseFormatBitrateBps(candidate);

      final better = codec > bestCodec ||
          (codec == bestCodec && is48kOpus > bestIs48kOpus) ||
          (codec == bestCodec &&
              is48kOpus == bestIs48kOpus &&
              bitrate > bestBitrate) ||
          (codec == bestCodec &&
              is48kOpus == bestIs48kOpus &&
              bitrate == bestBitrate &&
              rate > bestRate);
      if (better) {
        best = candidate;
        bestCodec = codec;
        bestRate = rate;
        bestIs48kOpus = is48kOpus;
        bestBitrate = bitrate;
      }
    }
    return best;
  }

  static StreamSource? selectPlaybackStream(
    List<StreamSource> streams, {
    required AudioStreamQualityPreference preference,
    bool preferAtmos = false,
    bool preferSurround = false,
  }) {
    final usable = streams.where(_isUsableStream).toList();
    if (usable.isEmpty) return null;
    if (preferAtmos) {
      for (final source in usable) {
        if (isAtmos(source)) return source;
      }
    }
    final surround = usable.where(isSurround).toList();
    final candidates =
        preferSurround && surround.isNotEmpty ? surround : usable;
    if (preference == AudioStreamQualityPreference.hiRes ||
        preference == AudioStreamQualityPreference.lossless) {
      final lossless =
          candidates.where((s) => s.quality == Quality.lossless).toList();
      if (lossless.isNotEmpty) {
        if (preference == AudioStreamQualityPreference.lossless) {
          // Prefer standard/untagged Quality.lossless first (even when plugins
          // omit ;bits=...;rate=...). If only Hi-Res streams exist, do not skip
          // them — pick the lowest-rate Hi-Res option to stay lossless.
          StreamSource? bestStandard;
          var bestStandardRate = -1;
          var bestStandardBits = -1;
          StreamSource? bestHiRes;
          var bestHiResRate = 0x7fffffff;
          var bestHiResBits = 0x7fffffff;
          for (final source in lossless) {
            final (bits, rate) = parseResolution(source);
            final hiRes = bits >= 24 && rate > 48000;
            if (!hiRes) {
              if (bestStandard == null ||
                  rate > bestStandardRate ||
                  (rate == bestStandardRate && bits > bestStandardBits)) {
                bestStandard = source;
                bestStandardRate = rate;
                bestStandardBits = bits;
              }
            } else if (rate < bestHiResRate ||
                (rate == bestHiResRate && bits < bestHiResBits)) {
              bestHiRes = source;
              bestHiResRate = rate;
              bestHiResBits = bits;
            }
          }
          return bestStandard ?? bestHiRes ?? lossless.first;
        }

        // Hi-Res: prefer explicit >=24-bit and >48 kHz (highest rate, then
        // bits). Otherwise keep any Quality.lossless (highest known rate/bits,
        // or the first untagged lossless stream) before dropping to lossy.
        StreamSource? bestHiRes;
        var bestHiResRate = 0;
        var bestHiResBits = 0;
        StreamSource? bestFallbackLossless;
        var bestFallbackRate = -1;
        var bestFallbackBits = -1;
        for (final source in lossless) {
          final (bits, rate) = parseResolution(source);
          final hiRes = bits >= 24 && rate > 48000;
          if (hiRes) {
            if (rate > bestHiResRate ||
                (rate == bestHiResRate && bits > bestHiResBits)) {
              bestHiRes = source;
              bestHiResRate = rate;
              bestHiResBits = bits;
            }
          } else if (rate > bestFallbackRate ||
              (rate == bestFallbackRate && bits > bestFallbackBits)) {
            bestFallbackLossless = source;
            bestFallbackRate = rate;
            bestFallbackBits = bits;
          }
        }
        return bestHiRes ?? bestFallbackLossless ?? lossless.first;
      }
    }
    final order = _fallbackOrder[preference] ??
        _fallbackOrder[AudioStreamQualityPreference.high]!;
    for (final quality in order) {
      final matches = candidates.where((s) => s.quality == quality).toList();
      if (matches.isEmpty) continue;
      if (quality == Quality.lossless) return matches.first;
      return _pickBestLossy(matches);
    }
    return candidates.first;
  }

  static StreamSource? selectDownloadStream(
    List<StreamSource> streams, {
    required AudioStreamQualityPreference preference,
  }) =>
      selectPlaybackStream(streams, preference: preference);

  static bool _isUsableStream(StreamSource stream) {
    final url = stream.url.trim();
    if (url.isEmpty) {
      return false;
    }

    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.isEmpty ||
        (uri.scheme != 'http' &&
            uri.scheme != 'https' &&
            uri.scheme != 'file')) {
      return false;
    }

    final expiresAt = stream.expiresAt;
    if (expiresAt == null) {
      return true;
    }

    final now = BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000);
    return expiresAt > now;
  }
}
