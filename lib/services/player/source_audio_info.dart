/// Live pre-mixer source stream metadata read directly from libmpv.
class SourceAudioInfo {
  final String? codec;
  final int? bitrateBps;
  final int? sampleRate;
  final String? format;
  final String? channels;
  final int? explicitBits;
  final String? audioOutput;

  const SourceAudioInfo({
    this.codec,
    this.bitrateBps,
    this.sampleRate,
    this.format,
    this.channels,
    this.explicitBits,
    this.audioOutput,
  });

  static const _losslessCodecs = {
    'flac',
    'alac',
    'wav',
    'ape',
    'wv',
    'wavpack',
    'tak',
    'tta',
    'mlp',
    'truehd',
  };

  /// Parses raw string values returned by libmpv properties.
  /// Returns `null` if no codec or sample rate is available yet.
  static SourceAudioInfo? parse({
    String? codec,
    String? bitrate,
    String? sampleRate,
    String? format,
    String? channels,
    int? explicitBits,
    String? audioOutput,
  }) {
    final cleanCodec = _clean(codec)?.toLowerCase();
    final cleanFormat = _clean(format)?.toLowerCase();
    final cleanChannels = _clean(channels)?.toLowerCase();
    final cleanAo = _clean(audioOutput)?.toLowerCase();

    final parsedBitrateDouble = double.tryParse(_clean(bitrate) ?? '');
    final parsedBitrate =
        parsedBitrateDouble != null && parsedBitrateDouble.isFinite && parsedBitrateDouble > 0
            ? parsedBitrateDouble.round()
            : null;

    final parsedRateDouble = double.tryParse(_clean(sampleRate) ?? '');
    final parsedRate =
        parsedRateDouble != null && parsedRateDouble.isFinite && parsedRateDouble > 0
            ? parsedRateDouble.round()
            : null;

    if (cleanCodec == null && parsedRate == null) {
      return null;
    }

    final validBits =
        explicitBits != null && explicitBits > 0 ? explicitBits : null;

    return SourceAudioInfo(
      codec: cleanCodec,
      bitrateBps: parsedBitrate,
      sampleRate: parsedRate,
      format: cleanFormat,
      channels: cleanChannels,
      explicitBits: validBits,
      audioOutput: cleanAo,
    );
  }

  static String? _clean(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  bool get isLossless {
    final c = codec;
    if (c == null) return false;
    return _losslessCodecs.contains(c) || c.startsWith('pcm_');
  }

  /// Source bit depth when known honestly.
  ///
  /// For lossy codecs (Opus, AAC, MP3, Vorbis, etc.), libmpv's decoded
  /// `audio-params/format` (`floatp`, `s16p`) reflects the decoder output,
  /// not a source bit depth, so this returns `null`.
  ///
  /// For FFmpeg's FLAC/ALAC decoders, 24-bit streams decode into `s32`/`s32p`,
  /// so we only report `24` or `32` for `s32` when explicitly signaled by
  /// the source metadata or PCM codec name.
  int? get bitDepth {
    if (!isLossless) return null;
    if (explicitBits != null && explicitBits! > 0) return explicitBits;

    final c = codec ?? '';
    if (c.contains('s16') || c.contains('u16')) return 16;
    if (c.contains('s24')) return 24;
    if (c.contains('s32') || c.contains('f32')) return 32;
    if (c.contains('f64') || c.contains('s64')) return 64;

    final f = format ?? '';
    if (f == 's16' || f == 's16p') return 16;
    if (f == 's24' || f == 's24p') return 24;
    if ((f == 's32' || f == 's32p') && c != 'flac' && c != 'alac') {
      return 32;
    }
    return null;
  }

  bool get isHiRes {
    if (!isLossless) return false;
    final rate = sampleRate ?? 0;
    final bits = bitDepth ?? 0;
    return bits >= 24 && rate > 48000;
  }

  int? get bitrateKbps {
    final bps = bitrateBps;
    if (bps == null || bps <= 0) return null;
    return (bps / 1000.0).round();
  }

  String? get sampleRateLabel {
    final rate = sampleRate;
    if (rate == null || rate <= 0) return null;
    final khz = rate / 1000.0;
    final text = khz == khz.roundToDouble()
        ? khz.round().toString()
        : khz.toStringAsFixed(1);
    return '$text kHz';
  }

  String get codecLabel {
    final c = codec;
    if (c == null) return 'Audio';
    switch (c) {
      case 'opus':
        return 'Opus';
      case 'aac':
        return 'AAC';
      case 'mp3':
        return 'MP3';
      case 'flac':
        return 'FLAC';
      case 'alac':
        return 'ALAC';
      case 'vorbis':
        return 'Vorbis';
      case 'eac3':
        return 'E-AC-3';
      case 'ac3':
        return 'AC-3';
      case 'truehd':
        return 'TrueHD';
      case 'ape':
        return 'APE';
      case 'wavpack':
      case 'wv':
        return 'WavPack';
      default:
        if (c.startsWith('pcm_')) return 'PCM';
        return c.toUpperCase();
    }
  }

  /// Compact badge label for Now Playing / Up Next.
  ///
  /// Examples:
  /// - `128 kbps Opus`
  /// - `320 kbps AAC`
  /// - `16-bit/44.1 kHz FLAC`
  /// - `24-bit/96 kHz FLAC`
  /// - `FLAC · 96 kHz`
  String get compactBadge {
    final rateText = sampleRateLabel;
    final bits = bitDepth;
    final kbps = bitrateKbps;

    if (isLossless) {
      if (bits != null && rateText != null) {
        return '$bits-bit/$rateText $codecLabel';
      }
      if (rateText != null) {
        return '$codecLabel · $rateText';
      }
      if (kbps != null) {
        return '$kbps kbps $codecLabel';
      }
      return codecLabel;
    }

    if (kbps != null) {
      return '$kbps kbps $codecLabel';
    }
    if (rateText != null) {
      return '$codecLabel · $rateText';
    }
    return codecLabel;
  }

  /// Multi-line technical breakdown for the tap-to-inspect dialog.
  String get detailSummary {
    final lines = <String>[
      'Codec: $codecLabel${codec != null ? ' ($codec)' : ''}',
      if (bitrateKbps != null) 'Bitrate: $bitrateKbps kbps',
      if (bitDepth != null) 'Bit depth: $bitDepth-bit',
      if (sampleRate != null) 'Sample rate: $sampleRateLabel ($sampleRate Hz)',
      if (format != null) 'Decoder format: $format',
      if (channels != null) 'Channels: $channels',
      if (audioOutput != null) 'Output backend: $audioOutput',
    ];
    return lines.join('\n');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SourceAudioInfo &&
          codec == other.codec &&
          bitrateBps == other.bitrateBps &&
          sampleRate == other.sampleRate &&
          format == other.format &&
          channels == other.channels &&
          explicitBits == other.explicitBits &&
          audioOutput == other.audioOutput;

  @override
  int get hashCode => Object.hash(
        codec,
        bitrateBps,
        sampleRate,
        format,
        channels,
        explicitBits,
        audioOutput,
      );
}
