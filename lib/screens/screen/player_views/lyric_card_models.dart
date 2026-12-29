import 'package:flutter/foundation.dart';

/// Output aspect ratios supported by the shareable Lyric Card preview sheet.
enum LyricCardFormat {
  story9x16('9:16', 360, 640),
  square1x1('1:1', 360, 360);

  final String label;
  final double logicalWidth;
  final double logicalHeight;

  const LyricCardFormat(this.label, this.logicalWidth, this.logicalHeight);
}

/// Visual themes available for exported Lyric Cards.
enum LyricCardStyle {
  recordingGlass('Glass'),
  obsidianMinimal('Minimal'),
  vibrantGlow('Vibrant');

  final String label;
  const LyricCardStyle(this.label);
}

/// Contiguous selection range (`1..maxLines`) for lyric card creation.
@immutable
class LyricSelectionRange {
  static const int maxLines = 4;

  final int start;
  final int end;

  const LyricSelectionRange({
    required this.start,
    required this.end,
  }) : assert(start <= end);

  int get count => (end - start) + 1;

  bool contains(int index) => index >= start && index <= end;

  /// Updates the contiguous range when the user taps or long-presses [index]:
  /// - If no selection exists, starts a 1-line selection at [index].
  /// - If [index] is the sole selected line, clears selection (`null`).
  /// - If [index] is the start or end endpoint, shrinks by one line.
  /// - If [index] is immediately adjacent and under [maxLines], extends.
  /// - Otherwise resets cleanly to a 1-line selection at [index].
  static LyricSelectionRange? toggle(
    LyricSelectionRange? current,
    int index, {
    int max = maxLines,
  }) {
    if (current == null) {
      return LyricSelectionRange(start: index, end: index);
    }
    if (current.start == index && current.end == index) {
      return null;
    }
    if (index == current.start) {
      return LyricSelectionRange(start: current.start + 1, end: current.end);
    }
    if (index == current.end) {
      return LyricSelectionRange(start: current.start, end: current.end - 1);
    }
    if (index == current.start - 1 && current.count < max) {
      return LyricSelectionRange(start: index, end: current.end);
    }
    if (index == current.end + 1 && current.count < max) {
      return LyricSelectionRange(start: current.start, end: index);
    }
    return LyricSelectionRange(start: index, end: index);
  }

  /// Extracts non-empty trimmed lines in range order.
  List<String> extract(List<String> allLines) {
    final out = <String>[];
    final safeStart = start.clamp(0, allLines.length);
    final safeEnd = end.clamp(-1, allLines.length - 1);
    for (var i = safeStart; i <= safeEnd; i++) {
      final line = allLines[i].trim();
      if (line.isNotEmpty) out.add(line);
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricSelectionRange &&
          other.start == start &&
          other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Splits raw plain lyrics into display lines, stripping trailing blank lines
/// while keeping internal verse breaks compact.
List<String> splitPlainLyricLines(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  return lines;
}
