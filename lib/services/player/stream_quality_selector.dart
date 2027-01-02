import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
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

/// Pure policy deciding whether to defer standby-player preloading on
/// metered cellular connections to avoid wasting data on skipped tracks.
class CellularPreloadPolicy {
  CellularPreloadPolicy._();

  static const Duration minPreloadLead = Duration(seconds: 25);

  static bool shouldDeferPreload({
    required bool isMobileData,
    required bool isNextOfflineOrLocal,
    required Duration position,
    required Duration? duration,
    required Duration crossfadeDuration,
  }) {
    if (!isMobileData || isNextOfflineOrLocal) return false;
    final safeCrossfade =
        crossfadeDuration > Duration.zero ? crossfadeDuration : Duration.zero;
    final threshold = safeCrossfade + minPreloadLead;
    if (duration == null || duration <= Duration.zero) return true;
    final clampedPosition = position > Duration.zero ? position : Duration.zero;
    if (duration <= threshold * 2) {
      final halfMs = (duration.inMilliseconds * 0.5).round();
      return clampedPosition.inMilliseconds < halfMs;
    }
    return (duration - clampedPosition) > threshold;
  }
}

/// Strictly ephemeral in-memory controller that steps down cellular streaming
/// quality after consecutive online network/buffering recoveries and steps back
/// up after sustained healthy plays. Never persists to `SettingsDAO`.
class AdaptiveMobileQualityController {
  static const int recoveriesBeforeStepDown = 2;
  static const int healthyPlaysBeforeStepUp = 3;

  static const List<AudioStreamQualityPreference> _ladder = [
    AudioStreamQualityPreference.hiRes,
    AudioStreamQualityPreference.lossless,
    AudioStreamQualityPreference.high,
    AudioStreamQualityPreference.medium,
    AudioStreamQualityPreference.low,
  ];

  int _stepDownSteps = 0;
  int _consecutiveRecoveries = 0;
  int _consecutiveHealthyPlays = 0;

  int get stepDownSteps => _stepDownSteps;
  bool get isSteppedDown => _stepDownSteps > 0;
  int get consecutiveRecoveries => _consecutiveRecoveries;
  int get consecutiveHealthyPlays => _consecutiveHealthyPlays;

  /// Records a playback recovery. Only online mobile `networkDropped` /
  /// `bufferingError` events count; all other errors and routes are ignored.
  ///
  /// When [configuredPreference] is supplied, stepping stops cleanly at the
  /// floor (`Low`) relative to that ceiling so recovering later never takes
  /// extra healthy plays.
  bool recordRecovery({
    required NetworkRouteType route,
    required bool online,
    required PlayerErrorType errorType,
    String? configuredPreference,
  }) {
    if (route != NetworkRouteType.mobile || !online) return false;
    if (errorType != PlayerErrorType.networkDropped &&
        errorType != PlayerErrorType.bufferingError) {
      return false;
    }

    _consecutiveHealthyPlays = 0;
    _consecutiveRecoveries++;
    if (_consecutiveRecoveries < recoveriesBeforeStepDown) return false;

    _consecutiveRecoveries = 0;
    final maxSteps = configuredPreference == null
        ? _ladder.length - 1
        : (_ladder.length - 1) -
            _ladder.indexOf(
              AudioStreamQualityPreferenceX.fromStored(configuredPreference),
            );
    if (_stepDownSteps >= maxSteps) return false;

    _stepDownSteps++;
    return true;
  }

  /// Records an uninterrupted healthy mobile play. Steps back up one tier
  /// after [healthyPlaysBeforeStepUp] consecutive healthy plays when stepped down.
  bool recordHealthyPlay({required NetworkRouteType route}) {
    if (route != NetworkRouteType.mobile) return false;
    _consecutiveRecoveries = 0;
    if (_stepDownSteps == 0) return false;

    _consecutiveHealthyPlays++;
    if (_consecutiveHealthyPlays < healthyPlaysBeforeStepUp) return false;

    _consecutiveHealthyPlays = 0;
    _stepDownSteps--;
    return true;
  }

  /// Resets ephemeral step-down state immediately when moving to Wi-Fi.
  void onNetworkRoute(NetworkRouteType route) {
    if (route == NetworkRouteType.wifi) {
      reset();
    }
  }

  /// Clears all ephemeral counters and step-down offsets.
  void reset() {
    _stepDownSteps = 0;
    _consecutiveRecoveries = 0;
    _consecutiveHealthyPlays = 0;
  }

  /// Returns the effective streaming quality label for [route] without ever
  /// exceeding [configured] or dropping below `Low`.
  String effectivePreference(
    String configured, {
    required NetworkRouteType route,
  }) {
    final normalized = normalizeStoredStreamQualityLabel(
      configured,
      fallback: AudioStreamQualityPreference.high.label,
    );
    if (route == NetworkRouteType.wifi) {
      reset();
      return normalized;
    }
    if (route != NetworkRouteType.mobile || _stepDownSteps == 0) {
      return normalized;
    }
    final base = AudioStreamQualityPreferenceX.fromStored(normalized);
    final startIdx = _ladder.indexOf(base);
    final effectiveIdx =
        (startIdx + _stepDownSteps).clamp(startIdx, _ladder.length - 1);
    return _ladder[effectiveIdx].label;
  }
}

/// Accumulates verified, uninterrupted playback progress so forward seeks or
/// pauses cannot falsify healthy mobile streaming recovery.
class HealthyPlayAccumulator {
  static const Duration healthyPlayThreshold = Duration(seconds: 30);
  static const int maxPositionDeltaMs = 5000;
  static const int wallSlackMs = 1500;
  static const double shortTrackCompletionRatio = 0.85;

  final int Function() _nowMs;

  int? _lastPosMs;
  int? _lastWallMs;
  int _accumulatedMs = 0;

  HealthyPlayAccumulator({int Function()? clockMs})
      : _nowMs = clockMs ?? _defaultClockMs;

  static int _defaultClockMs() => DateTime.now().millisecondsSinceEpoch;

  Duration get accumulated => Duration(milliseconds: _accumulatedMs);
  int get accumulatedMs => _accumulatedMs;

  /// Records a position observation and returns total accumulated real play.
  ///
  /// Only positive deltas while playing and ready with
  /// `0 < posDelta <= wallDelta + 1500ms` and `posDelta <= 5s` are counted,
  /// rejecting pauses, backward seeks, and forward seek jumps.
  Duration recordTick({
    required Duration position,
    required bool isPlaying,
    required bool isReady,
  }) {
    final nowMs = _nowMs();
    if (!isPlaying || !isReady || position <= Duration.zero) {
      _lastPosMs = null;
      _lastWallMs = null;
      return accumulated;
    }

    final posMs = position.inMilliseconds;
    final prevPosMs = _lastPosMs;
    final prevWallMs = _lastWallMs;
    _lastPosMs = posMs;
    _lastWallMs = nowMs;

    if (prevPosMs == null || prevWallMs == null) {
      return accumulated;
    }

    final posDelta = posMs - prevPosMs;
    final wallDelta = nowMs - prevWallMs;
    if (posDelta <= 0 ||
        wallDelta < 0 ||
        posDelta > maxPositionDeltaMs ||
        posDelta > wallDelta + wallSlackMs) {
      return accumulated;
    }

    _accumulatedMs += posDelta;
    return accumulated;
  }

  bool get hasReachedThreshold =>
      _accumulatedMs >= healthyPlayThreshold.inMilliseconds;

  /// Whether a completed track accumulated enough real playback to count as
  /// healthy (`>= 30s`, or `>= min(duration, 30s) * 0.85` for short tracks
  /// `< 30s` with known positive duration).
  bool qualifiesOnCompletion({Duration? trackDuration}) {
    if (hasReachedThreshold) return true;
    if (trackDuration == null || trackDuration <= Duration.zero) return false;
    final durMs = trackDuration.inMilliseconds;
    if (durMs >= healthyPlayThreshold.inMilliseconds) return false;
    final requiredMs =
        (durMs.clamp(0, healthyPlayThreshold.inMilliseconds) *
                shortTrackCompletionRatio)
            .round();
    return _accumulatedMs >= requiredMs;
  }

  void reset() {
    _lastPosMs = null;
    _lastWallMs = null;
    _accumulatedMs = 0;
  }
}

const int kCrossPluginMinBitrateGainBps = 64000;
const int kCrossPluginUntaggedUpgradeMinBps = 256000;

int _qualityTierRank(Quality? quality) => switch (quality) {
      Quality.lossless => 3,
      Quality.high => 2,
      Quality.medium => 1,
      Quality.low => 0,
      null => -1,
    };

/// Dedicated Wi-Fi cross-plugin upgrade comparator.
///
/// Intentionally does NOT reuse `StreamQualitySelector._pickBestLossy`'s
/// codec-over-bitrate ranking so higher explicit bitrate (e.g. 320 kbps AAC)
/// upgrades over lower-bitrate Opus (e.g. 140 kbps Opus) while strictly
/// respecting [wifiPreference]'s ceiling.
bool shouldUpgradeCrossPluginStream({
  required AudioStreamQualityPreference wifiPreference,
  required Quality? currentQuality,
  required int currentBitrateBps,
  required Quality? candidateQuality,
  required int candidateBitrateBps,
  int currentBits = 0,
  int currentRate = 0,
  int candidateBits = 0,
  int candidateRate = 0,
}) {
  final allowsUpgrade = wifiPreference == AudioStreamQualityPreference.high ||
      wifiPreference == AudioStreamQualityPreference.lossless ||
      wifiPreference == AudioStreamQualityPreference.hiRes;
  if (!allowsUpgrade) return false;

  final allowsLossless =
      wifiPreference == AudioStreamQualityPreference.lossless ||
          wifiPreference == AudioStreamQualityPreference.hiRes;

  final currentIsLossless = currentQuality == Quality.lossless;
  final candidateIsLossless = candidateQuality == Quality.lossless;

  if (candidateIsLossless && !allowsLossless) return false;
  if (candidateIsLossless && !currentIsLossless) return true;
  if (currentIsLossless && !candidateIsLossless) return false;

  if (currentIsLossless && candidateIsLossless) {
    if (wifiPreference == AudioStreamQualityPreference.hiRes) {
      final currentHiRes = currentBits >= 24 && currentRate > 48000;
      final candidateHiRes = candidateBits >= 24 && candidateRate > 48000;
      if (candidateHiRes && !currentHiRes) return true;
      if (currentHiRes && !candidateHiRes) return false;
      if (candidateHiRes && currentHiRes) {
        if (candidateRate > currentRate ||
            (candidateRate == currentRate && candidateBits > currentBits)) {
          return true;
        }
        if (candidateRate < currentRate ||
            (candidateRate == currentRate && candidateBits < currentBits)) {
          return false;
        }
      }
    }
    return currentBitrateBps > 0 &&
        candidateBitrateBps > 0 &&
        candidateBitrateBps - currentBitrateBps >= kCrossPluginMinBitrateGainBps;
  }

  final currentBps = currentBitrateBps > 0 ? currentBitrateBps : 0;
  final candidateBps = candidateBitrateBps > 0 ? candidateBitrateBps : 0;
  final currentRank = _qualityTierRank(currentQuality);
  final candidateRank = _qualityTierRank(candidateQuality);
  final strictlyHigherAllowedTier = currentRank >= 0 &&
      candidateRank > currentRank &&
      candidateRank <= _qualityTierRank(Quality.high);

  if (candidateBps <= 0) {
    return currentBps == 0 && strictlyHigherAllowedTier;
  }

  if (currentBps > 0) {
    return candidateBps - currentBps >= kCrossPluginMinBitrateGainBps;
  }

  return candidateBps >= kCrossPluginUntaggedUpgradeMinBps ||
      strictlyHigherAllowedTier;
}

/// Strict safety filter for playback-time cross-plugin quality upgrades.
/// Guards `matching.rs`'s empty-artist loophole and enforces a 3-second
/// duration window when both durations are known.
bool isCrossPluginQualityMatch({
  required Track source,
  required Track candidate,
  required double confidence,
  required bool isStrongMatch,
}) {
  if (source.id == candidate.id) return false;
  final sourcePlugin = (tryParseMediaId(source.id)?.pluginId ?? '').trim();
  final candidatePlugin =
      (tryParseMediaId(candidate.id)?.pluginId ?? '').trim();
  if (sourcePlugin.isEmpty ||
      candidatePlugin.isEmpty ||
      sourcePlugin == candidatePlugin) {
    return false;
  }
  if (!confidence.isFinite || confidence < 0.90 || !isStrongMatch) return false;

  final hasSourceArtist = source.artists.any((a) => a.name.trim().isNotEmpty);
  final hasCandidateArtist =
      candidate.artists.any((a) => a.name.trim().isNotEmpty);
  if (!hasSourceArtist || !hasCandidateArtist) return false;

  final sourceDurationMs = source.durationMs?.toInt() ?? 0;
  final candidateDurationMs = candidate.durationMs?.toInt() ?? 0;
  if (sourceDurationMs > 0 &&
      candidateDurationMs > 0 &&
      (sourceDurationMs - candidateDurationMs).abs() > 3000) {
    return false;
  }

  return true;
}
