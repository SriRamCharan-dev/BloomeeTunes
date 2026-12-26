/// Listening preferences, not manufacturer calibration. All bands are
/// subtractive so tonal contrast does not require a digital gain boost.
/// Band centers in Hz: 32, 64, 125, 250, 500, 1k, 2k, 4k, 8k, 16k.
enum BudsPro3 {
  balanced(
      'Balanced',
      'Softens upper bass and bright treble while keeping voices forward.',
      [-1, -2, -2, -1, 0, 0, 0, -0.5, -1.5, -0.5]),
  cinema(
      'Cinema',
      'Keeps deep bass and dialogue prominent while reducing low-mid buildup.',
      [0, -0.5, -2, -3, -2, -1, 0, -0.5, -2, -1]),
  vocals(
      'Vocals',
      'Pulls bass and sharp consonants back for speech and acoustic tracks.',
      [-3, -4, -3, -2, -1, 0, 0, -1, -2.5, -1.5]),
  bass(
      'Deep bass',
      'Emphasizes the lowest notes relative to the mids without raising gain.',
      [0, 0, -1, -2.5, -3, -3, -2, -2, -2.5, -2]);

  const BudsPro3(this.label, this.description, this.gains);
  final String label;
  final String description;
  final List<double> gains;
  String get preset => 'Buds Pro 3 / $label';

  static BudsPro3? match(List<double> bands) {
    for (final profile in values) {
      if (bands.length != profile.gains.length) continue;
      if (bands.asMap().entries.every(
          (entry) => (entry.value - profile.gains[entry.key]).abs() < 0.01)) {
        return profile;
      }
    }
    return null;
  }
}
