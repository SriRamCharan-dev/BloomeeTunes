import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/screen/player_views/lyric_card_models.dart';
import 'package:Bloomee/screens/screen/player_views/lyric_card_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in const [Size(390, 844), Size(320, 700)]) {
    testWidgets(
      'LyricCardSheet renders and switches formats and styles cleanly at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme().defaultThemeData,
            home: const Scaffold(
              body: SafeArea(
                child: SingleChildScrollView(
                  child: LyricCardSheet(
                    lines: [
                      'We kept the headlights low across the bay',
                      'While every quiet wave dissolved to grey',
                    ],
                    title: 'Midnight Glass',
                    artist: 'Lunar Static',
                    initialPalette: WrappedPalette.eclipse,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Share Lyric Card'), findsOneWidget);
        expect(find.text('Midnight Glass'), findsOneWidget);
        expect(find.text('Lunar Static'), findsOneWidget);
        expect(find.text('Share PNG'), findsOneWidget);

        // Verify initial 9:16 poster dimensions
        LyricCardPoster poster() =>
            tester.widget<LyricCardPoster>(find.byType(LyricCardPoster));
        expect(poster().format, LyricCardFormat.story9x16);
        expect(poster().style, LyricCardStyle.recordingGlass);

        // Switch to 1:1
        await tester.tap(find.byKey(const ValueKey('lyric_format_square1x1')));
        await tester.pumpAndSettle();
        expect(poster().format, LyricCardFormat.square1x1);

        // Switch back to 9:16
        await tester.tap(find.byKey(const ValueKey('lyric_format_story9x16')));
        await tester.pumpAndSettle();
        expect(poster().format, LyricCardFormat.story9x16);

        // Switch across all 3 visual styles
        await tester
            .tap(find.byKey(const ValueKey('lyric_style_obsidianMinimal')));
        await tester.pumpAndSettle();
        expect(poster().style, LyricCardStyle.obsidianMinimal);

        await tester.tap(find.byKey(const ValueKey('lyric_style_vibrantGlow')));
        await tester.pumpAndSettle();
        expect(poster().style, LyricCardStyle.vibrantGlow);

        await tester
            .tap(find.byKey(const ValueKey('lyric_style_recordingGlass')));
        await tester.pumpAndSettle();
        expect(poster().style, LyricCardStyle.recordingGlass);

        expect(tester.takeException(), isNull);
      },
    );
  }
}
