import 'package:Bloomee/core/models/exported.dart';

enum AudioStreamQualityPreference {
  low,
  medium,
  high,
  lossless,
  hiRes,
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
    AudioStreamQualityPreference.high: [
      Quality.lossless,
      Quality.high,
      Quality.medium,
      Quality.low,
    ],
  };

  // Optional plugin format parameters, e.g. flac;bits=24;rate=96000.
  // Do not infer resolution or Dolby metadata from bitrate or file names.
  static (int, int) _resolution(StreamSource source) {
    int field(String name) {
      final match = RegExp('(?:^|;)\\s*$name\\s*=\\s*([0-9]+)\\s*(?:;|\$)',
              caseSensitive: false)
          .firstMatch(source.format);
      return int.tryParse(match?.group(1) ?? '') ?? 0;
    }

    return (field('bits'), field('rate'));
  }

  static bool isAtmos(StreamSource source) => RegExp(
          r'^(?:audio/)?(?:e-?ac-?3|ec-3|truehd)\s*;(?:[^;]*;)*\s*atmos\s*=\s*(?:1|true)\s*(?:;|$)',
          caseSensitive: false)
      .hasMatch(source.format.trim());

  static bool isSurround(StreamSource source) =>
      RegExp(r'(?:^|;)\s*channels\s*=\s*(?:6|5\.1)\s*(?:;|$)',
              caseSensitive: false)
          .hasMatch(source.format);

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
      StreamSource? best;
      var bestRate = 0;
      for (final source in candidates) {
        if (source.quality != Quality.lossless) continue;
        final (bits, rate) = _resolution(source);
        final hiRes = bits >= 24 && rate > 48000;
        if (preference == AudioStreamQualityPreference.lossless) {
          if (!hiRes) return source;
        } else if (hiRes && rate > bestRate) {
          best = source;
          bestRate = rate;
        }
      }
      if (best != null) return best;
    }
    final order = _fallbackOrder[preference] ??
        _fallbackOrder[AudioStreamQualityPreference.high]!;
    for (final quality in order) {
      for (final source in candidates) {
        if (source.quality == quality) return source;
      }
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
