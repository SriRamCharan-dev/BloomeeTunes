import 'package:Bloomee/screens/screen/player_views/lyric_card_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LyricSelectionRange.toggle', () {
    test('initializes single line, extends up and down up to maxLines = 4', () {
      var sel = LyricSelectionRange.toggle(null, 3);
      expect(sel, const LyricSelectionRange(start: 3, end: 3));
      expect(sel!.count, 1);
      expect(sel.contains(3), isTrue);
      expect(sel.contains(2), isFalse);

      // Extend downward
      sel = LyricSelectionRange.toggle(sel, 4);
      expect(sel, const LyricSelectionRange(start: 3, end: 4));

      // Extend upward
      sel = LyricSelectionRange.toggle(sel, 2);
      expect(sel, const LyricSelectionRange(start: 2, end: 4));

      // Extend downward to cap (4 lines)
      sel = LyricSelectionRange.toggle(sel, 5);
      expect(sel, const LyricSelectionRange(start: 2, end: 5));
      expect(sel!.count, LyricSelectionRange.maxLines);

      // Adjacent line beyond cap resets cleanly to a 1-line selection
      sel = LyricSelectionRange.toggle(sel, 6);
      expect(sel, const LyricSelectionRange(start: 6, end: 6));
    });

    test('shrinks endpoints and clears when removing the sole line', () {
      var sel = const LyricSelectionRange(start: 2, end: 4);

      sel = LyricSelectionRange.toggle(sel, 2)!;
      expect(sel, const LyricSelectionRange(start: 3, end: 4));

      sel = LyricSelectionRange.toggle(sel, 4)!;
      expect(sel, const LyricSelectionRange(start: 3, end: 3));

      expect(LyricSelectionRange.toggle(sel, 3), isNull);
    });

    test('resets on non-adjacent tap', () {
      const sel = LyricSelectionRange(start: 1, end: 2);
      expect(
        LyricSelectionRange.toggle(sel, 6),
        const LyricSelectionRange(start: 6, end: 6),
      );
      expect(
        LyricSelectionRange.toggle(sel, 10),
        const LyricSelectionRange(start: 10, end: 10),
      );
    });

    test('extract trims blanks and clamps out-of-range indices', () {
      const lines = ['  First line  ', '', '   ', 'Fourth line'];
      const sel = LyricSelectionRange(start: -2, end: 10);
      expect(sel.extract(lines), ['First line', 'Fourth line']);
    });
  });

  group('splitPlainLyricLines', () {
    test('normalizes CRLF/CR and strips leading and trailing blank lines', () {
      final result = splitPlainLyricLines(
        '\r\n  \r\nLine one\rLine two\r\n\r\nLine three\n\n  \n',
      );
      expect(result, ['Line one', 'Line two', '', 'Line three']);
    });

    test('returns empty list for blank-only input', () {
      expect(splitPlainLyricLines('\n  \r\n\t\n'), isEmpty);
    });
  });
}
