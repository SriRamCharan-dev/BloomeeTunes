import 'dart:math' as math;

/// Center frequencies (Hz) for the 10-band equalizer in [PlayerEngine].
const List<double> kEqBandCenters = [
  32,
  64,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

/// Octave width used for each FFmpeg `equalizer` band in [PlayerEngine].
double eqBandOctaveWidth(int index) => switch (index) {
      0 || 1 => 1.8,
      8 || 9 => 1.6,
      _ => 1.25,
    };

/// Computes automatic negative preamp headroom (in dB) to prevent digital
/// clipping whenever any EQ band is boosted above 0 dB.
///
/// Evaluates the cascaded analog-matched RBJ peaking EQ magnitude response
/// across 20 Hz..20 kHz (plus every band center) so overlapping adjacent boosts
/// receive enough attenuation, while cut-only presets (e.g. Buds Pro 3 curves)
/// stay at `0.0 dB` with zero unnecessary volume reduction.
double computeAutoPreampDb(List<double> gains) {
  final hasBoost = gains.any((g) => g > 0.05);
  if (!hasBoost) return 0.0;

  final count = math.min(gains.length, kEqBandCenters.length);
  final frequencies = <double>{...kEqBandCenters};
  const steps = 96;
  const minHz = 20.0;
  const maxHz = 20000.0;
  final logMin = math.log(minHz);
  final logSpan = math.log(maxHz) - logMin;
  for (var i = 0; i <= steps; i++) {
    frequencies.add(math.exp(logMin + logSpan * (i / steps)));
  }

  const ln2Half = math.ln2 / 2.0;
  var maxPeakDb = 0.0;

  for (final f in frequencies) {
    var totalDb = 0.0;
    for (var i = 0; i < count; i++) {
      final gain = gains[i];
      if (gain.abs() < 0.05) continue;

      final f0 = kEqBandCenters[i];
      final bw = eqBandOctaveWidth(i);
      final q = 1.0 / (2.0 * _sinh(ln2Half * bw));
      final a = math.pow(10.0, gain / 40.0).toDouble();
      final aSq = a * a;
      final invASq = 1.0 / aSq;
      final x = ((f / f0) - (f0 / f)) * q;
      final xSq = x * x;

      // Exact peaking biquad magnitude response in dB.
      final magSq = (xSq + aSq) / (xSq + invASq);
      totalDb += 10.0 * (math.log(magSq) / math.ln10);
    }
    if (totalDb > maxPeakDb) maxPeakDb = totalDb;
  }

  if (maxPeakDb <= 0.05) return 0.0;
  final clamped = maxPeakDb.clamp(0.0, 24.0);
  return -((clamped * 100.0).round() / 100.0);
}

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2.0;

/// Converts a dB preamp value into a multiplier for libmpv's cubic `volume`
/// property (`gain = (volume / 100)^3`, so `dB = 60 * log10(volume / 100)`).
double preampVolumeMultiplier(double preampDb) {
  if (preampDb >= 0.0) return 1.0;
  return math.pow(10.0, preampDb / 60.0).toDouble().clamp(0.0, 1.0);
}

/// Builds the audio filter chain for the active 10-band EQ.
///
/// When [includeFilterLimiter] is true (full desktop libmpv builds),
/// negative preamp headroom is applied via FFmpeg `volume=...dB` **before**
/// `equalizer=...` (so integer inputs never clip inside `af_biquads`) followed
/// by a soft peak limiter (`alimiter=limit=0.95:attack=5:release=50:level=disabled`)
/// to catch transient overshoots without auto-makeup pumping. When
/// [includeFloatFormat] is true, `aformat=sample_fmts=fltp` is prepended for
/// active EQ chains so the biquads run in float math without quantization.
///
/// On builds where `alimiter` / FFmpeg `volume` / `aresample` are stripped
/// (such as Android's `media_kit_libs_android_audio` libmpv 0.35.1 binary and
/// macOS/iOS audio-default builds), set [includeFilterLimiter] to false and
/// apply [computeAutoPreampDb] via [preampVolumeMultiplier] instead. When
/// [includeFloatFormat] is true, mpv's built-in `format=format=floatp` filter
/// is prepended for **all** active EQ chains (both cut-only and boosted):
/// without it, FFmpeg's `af_biquads` silently fails on packed integer streams
/// (`s16`/`s32` WAV/FLAC) when `aresample` is absent, and boosted curves also
/// need float headroom before mpv's `softvol` attenuates them.
String buildEqualizerFilterChain({
  required List<double> gains,
  required bool includeFilterLimiter,
  bool includeFloatFormat = true,
}) {
  final parts = <String>[];
  final count = math.min(gains.length, kEqBandCenters.length);
  for (var i = 0; i < count; i++) {
    final gain = gains[i];
    if (gain.abs() < 0.05) continue;
    final width = eqBandOctaveWidth(i);
    parts.add(
      'equalizer=f=${kEqBandCenters[i]}:t=o:w=$width:g=${gain.toStringAsFixed(2)}',
    );
  }
  if (parts.isEmpty) return '';

  if (includeFilterLimiter) {
    final chain = <String>[];
    if (includeFloatFormat) {
      chain.add('aformat=sample_fmts=fltp');
    }
    final preampDb = computeAutoPreampDb(gains);
    if (preampDb < -0.05) {
      chain.add('volume=${preampDb.toStringAsFixed(2)}dB');
    }
    chain.addAll(parts);
    chain.add('alimiter=limit=0.95:attack=5:release=50:level=disabled');
    return 'lavfi=[${chain.join(',')}]';
  }

  final lavfi = 'lavfi=[${parts.join(',')}]';
  if (includeFloatFormat) {
    return 'format=format=floatp,$lavfi';
  }
  return lavfi;
}
