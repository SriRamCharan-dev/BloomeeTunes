import 'dart:math' as math;

enum SpatialMode {
  off('Off'),
  surround('Virtual surround'),
  headphones('Custom HRTF'),
  android('Android spatial audio'),
  hdmi('Atmos via HDMI');

  final String label;
  const SpatialMode(this.label);

  static SpatialMode restore(String? name, {required bool android}) {
    for (final mode in values) {
      if (mode == SpatialMode.hdmi || (mode == SpatialMode.android && !android)) {
        continue;
      }
      if (android && mode != SpatialMode.android) continue;
      if (mode.name == name) return mode;
    }
    return off;
  }

  /// Stereo virtual speakers. Woodworth's spherical-head delay at +/-45 degrees
  /// plus a first-order head shadow on the opposite ear. The room preset
  /// adds a quieter, later lateral reflection. Runs at the track's native
  /// [sampleRate] instead of forcing a 48 kHz resample.
  String filter(int radiusMm, {int? sampleRate}) {
    if (this != headphones && this != surround) return '';
    const angle = math.pi / 4;
    final radius = this == surround ? 88 : radiusMm.clamp(70, 110);
    final rate = sampleRate != null && sampleRate >= 8000 && sampleRate <= 384000
        ? sampleRate
        : 48000;
    final delay = (rate * radius * (angle + math.sin(angle)) / 343000).round();
    final maxCutoff = (rate * 0.45).round();
    final cutoff = math.min((1500 * 88 / radius).round(), maxCutoff);
    final roomHighCutoff = math.min(6500, maxCutoff);
    const input = 'aformat=channel_layouts=stereo';
    const swap = 'pan=stereo|c0=c1|c1=c0';
    final shadow = '$swap,lowpass=f=$cutoff:p=1,adelay=${delay}S:all=1';
    final graph = this == headphones
        ? '$input,asplit=2[dry][far];[far]$shadow[ear];'
            '[dry][ear]amix=inputs=2:weights=0.72 0.28:normalize=0:duration=first'
        : '$input,asplit=3[dry][far][wall];[far]$shadow[ear];'
            '[wall]$swap,highpass=f=250,lowpass=f=$roomHighCutoff,adelay=13|19[room];'
            '[dry][ear][room]amix=inputs=3:weights=0.68 0.18 0.12:normalize=0:duration=first';
    return 'lavfi=[$graph]';
  }
}
