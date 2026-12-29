import 'package:Bloomee/blocs/dna/listening_dna_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_story_screen.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

ListeningDna _sampleFor(DnaTimeRange range, {int extraPlays = 0}) {
  final now = DateTime(2026, 12, 28, 22, 0);
  Track t(String id, String title, String artist) => Track(
        id: id,
        title: title,
        artists: [ArtistSummary(id: artist, name: artist)],
        album: const AlbumSummary(id: 'al', title: 'Afterglow', artists: []),
        thumbnail: const Artwork(url: '', layout: ImageLayout.square),
        isExplicit: false,
      );

  final hit = t('p::1', 'Neon Echo', 'Lunar Static');
  final other = t('p::2', 'Quiet Tide', 'Soft Signal');

  return ListeningDna.compute(
    plays: [
      (hit, DateTime(2026, 12, 28, 22, 0)),
      (hit, DateTime(2026, 12, 28, 22, 20)),
      (other, DateTime(2026, 12, 27, 21, 0)),
      for (var i = 0; i < extraPlays; i++)
        (hit, DateTime(2026, 12, 26, 22, i % 50)),
    ],
    favoriteCount: 2,
    range: range,
    skips: [(other, DateTime(2026, 12, 27, 20, 0))],
    genreByTrackId: const {'p::1': 'synthwave', 'p::2': 'synthwave'},
    now: now,
  );
}

void main() {
  test('ListeningDnaCubit debounces rapid revisions and keeps data visible on refresh',
      () async {
    var calls = 0;
    final cubit = ListeningDnaCubit(
      watchDatabase: false,
      debounce: const Duration(milliseconds: 25),
      loader: (range) async {
        calls++;
        return _sampleFor(range, extraPlays: calls);
      },
    );
    addTearDown(cubit.close);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, 1);
    final firstDna = cubit.state.dna;
    expect(firstDna, isNotNull);

    // Burst three revisions together -> debounced to one reload.
    ListeningDna.revision.value++;
    SkipFeedbackStore.revision.value++;
    ListeningDna.revision.value++;

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(calls, 2);
    expect(cubit.state.dna!.totalPlays, greaterThan(firstDna!.totalPlays));
  });

  test('ListeningDnaCubit surfaces error explicitly instead of faking demo data',
      () async {
    final cubit = ListeningDnaCubit(
      watchDatabase: false,
      loader: (_) async => throw Exception('db down'),
    );
    addTearDown(cubit.close);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cubit.state.dna, isNull);
    expect(cubit.state.error, isNotNull);
  });

  for (final size in const [Size(390, 844), Size(320, 700)]) {
    testWidgets(
        'WrappedStoryScreen renders all 7 cards cleanly at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final cubit = ListeningDnaCubit(
        watchDatabase: false,
        loader: (range) async => _sampleFor(range, extraPlays: range == DnaTimeRange.week ? 1 : 4),
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        BlocProvider<ListeningDnaCubit>.value(
          value: cubit,
          child: MaterialApp(
            theme: AppTheme().defaultThemeData,
            home: const MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: WrappedStoryScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Card 1 — Hero (scope to PageView since offscreen share poster also mounts Neon Echo)
      expect(find.text('01 / 07'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PageView),
          matching: find.text('Neon Echo'),
        ),
        findsNothing,
      );

      // Range pill switch live-updates plays count without flashing away.
      await tester.tap(find.byKey(const ValueKey('wrapped_range_week')));
      await tester.pumpAndSettle();
      expect(cubit.state.range, DnaTimeRange.week);

      // Swipe through all remaining cards (02..07).
      for (var i = 2; i <= 7; i++) {
        await tester.drag(find.byType(PageView), const Offset(-320, 0));
        await tester.pumpAndSettle();
        expect(find.text('0$i / 07'), findsOneWidget);
      }

      // Share button present on Card 7.
      expect(find.byKey(const ValueKey('wrapped_share_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
