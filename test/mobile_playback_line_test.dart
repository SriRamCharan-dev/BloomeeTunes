import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:rxdart/rxdart.dart';

import 'support/player_test_fixture.dart';

void main() {
  test('AmbientPalette.tuneProgressTint yields muted readable per-album tints',
      () {
    final red = AmbientPalette.tuneProgressTint(const Color(0xFFD92638));
    final green = AmbientPalette.tuneProgressTint(const Color(0xFF1E8F3E));
    final blue = AmbientPalette.tuneProgressTint(const Color(0xFF1E5EC7));
    final grey = AmbientPalette.tuneProgressTint(const Color(0xFF707070));

    for (final c in [red, green, blue]) {
      final hsl = HSLColor.fromColor(c);
      expect(hsl.saturation, inInclusiveRange(0.23, 0.47));
      expect(hsl.lightness, inInclusiveRange(0.63, 0.75));
    }
    expect(red, isNot(green));
    expect(green, isNot(blue));
    expect(grey, const Color(0xFFD5D2DC));
  });

  testWidgets(
      'AfterglowRange grows thumb only while dragging with no floating bubble or overlay',
      (tester) async {
    double value = 30;
    const tint = Color(0xFF8CB87B);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme().defaultThemeData,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 300,
                child: AfterglowRange(
                  semanticLabel: 'Playback position',
                  value: value,
                  max: 180,
                  activeTrackColor: tint,
                  expandThumbOnDrag: true,
                  showOverlay: false,
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    SliderThemeData themeNow() =>
        tester.widget<SliderTheme>(find.byType(SliderTheme)).data;
    double thumbRadiusNow() =>
        (themeNow().thumbShape as RoundSliderThumbShape).enabledThumbRadius;

    expect(themeNow().activeTrackColor, tint);
    expect(themeNow().overlayShape, SliderComponentShape.noOverlay);
    expect(themeNow().showValueIndicator, ShowValueIndicator.never);
    expect(thumbRadiusNow(), 5.0);

    final rect = tester.getRect(find.byType(Slider));
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * (30 / 180), rect.center.dy),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pumpAndSettle();

    expect(thumbRadiusNow(), 8.0);
    expect(themeNow().overlayShape, SliderComponentShape.noOverlay);
    expect(themeNow().showValueIndicator, ShowValueIndicator.never);
    expect(value, greaterThan(30));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(thumbRadiusNow(), 5.0);
  });

  testWidgets(
      'mobile player tints only playback line and updates elapsed time in place while dragging',
      (tester) async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit();
    final progress = BehaviorSubject<ProgressBarStreams>.seeded(
      ProgressBarStreams(
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 3),
        buffered: const Duration(minutes: 1),
        isPlaying: true,
      ),
    );
    cubit.progressStreams = progress;

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await mini.close();
      await cubit.close();
      await overlay.close();
      await progress.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
      ],
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: child!,
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: TABLET),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
        home: const AudioPlayerView(),
      ),
    ));
    await tester.pumpAndSettle();

    final ranges = find.byType(AfterglowRange);
    expect(ranges, findsNWidgets(2));
    // Playback line uses the album-tinted default Eclipse palette, no overlay.
    final playbackRange = tester.widget<AfterglowRange>(ranges.first);
    expect(
      playbackRange.activeTrackColor,
      AmbientPalette.eclipse.resolvedProgressTint,
    );
    expect(playbackRange.expandThumbOnDrag, isTrue);
    expect(playbackRange.showOverlay, isFalse);
    // Volume control stays unchanged crisp white with default thumb behavior.
    final volumeRange = tester.widget<AfterglowRange>(ranges.last);
    expect(volumeRange.activeTrackColor, Colors.white);
    expect(volumeRange.expandThumbOnDrag, isFalse);

    expect(find.text('0:30'), findsOneWidget);
    final rect = tester.getRect(find.descendant(
      of: ranges.first,
      matching: find.byType(Slider),
    ));
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * (30 / 180), rect.center.dy),
    );
    await tester.pump();
    await gesture.moveTo(Offset(rect.left + rect.width * 0.5, rect.center.dy));
    await tester.pumpAndSettle();

    // Elapsed time updated in place near halfway (1:30), no floating bubble.
    expect(find.text('0:30'), findsNothing);
    expect(find.text('3:00'), findsOneWidget);
    final sliderTheme = tester.widget<SliderTheme>(
      find.descendant(of: ranges.first, matching: find.byType(SliderTheme)),
    );
    expect(
      (sliderTheme.data.thumbShape as RoundSliderThumbShape).enabledThumbRadius,
      8.0,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(player.lastSeek, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
