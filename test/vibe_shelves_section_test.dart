import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home/my_mix_view.dart';
import 'package:Bloomee/screens/screen/home/vibe_shelves_section.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

LocalVibeShelf _shelf() => const LocalVibeShelf(
      id: 'vibe:genre:synthwave',
      kind: VibeShelfKind.genre,
      title: 'Synthwave Mix',
      eyebrow: 'GENRE',
      contextLine: '5 tracks from your library & plays',
      dayPart: DayPart.night,
      tracks: [
        Track(
          id: 'p1::t1',
          title: 'Nightdrive',
          artists: [ArtistSummary(id: 'a1', name: 'Artist 1')],
          thumbnail: Artwork(url: '', layout: ImageLayout.square),
          isExplicit: false,
        ),
        Track(
          id: 'p1::t2',
          title: 'Neon Horizon',
          artists: [ArtistSummary(id: 'a2', name: 'Artist 2')],
          thumbnail: Artwork(url: '', layout: ImageLayout.square),
          isExplicit: false,
        ),
      ],
    );

void main() {
  Widget host(Widget child, {BloomeePlayerCubit? playerCubit}) {
    final app = MaterialApp(
      theme: ThemeData.dark(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(390, 844),
          disableAnimations: true,
        ),
        child: Scaffold(
          backgroundColor: const Color(0xFF0B090E),
          body: child,
        ),
      ),
    );
    return playerCubit == null
        ? app
        : BlocProvider<BloomeePlayerCubit>.value(value: playerCubit, child: app);
  }

  testWidgets('VibeShelvesSection renders cards and separates quick-play from open',
      (tester) async {
    LocalVibeShelf? opened;
    LocalVibeShelf? played;
    final shelf = _shelf();

    await tester.pumpWidget(
      host(
        VibeShelvesSection(
          shelves: [shelf],
          onOpen: (s) => opened = s,
          onQuickPlay: (s) => played = s,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Your Vibes'), findsOneWidget);
    expect(find.text('GENRE'), findsOneWidget);
    expect(find.text('Synthwave Mix'), findsOneWidget);
    expect(find.text('2 tracks'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('vibe_play_${shelf.id}')));
    await tester.pump();
    expect(played?.id, shelf.id);
    expect(opened, isNull);

    await tester.tap(find.text('Synthwave Mix'));
    await tester.pump();
    expect(opened?.id, shelf.id);
  });

  testWidgets('VibeShelvesSection collapses when empty', (tester) async {
    await tester.pumpWidget(
      host(
        VibeShelvesSection(
          shelves: const [],
          onOpen: (_) {},
          onQuickPlay: (_) {},
        ),
      ),
    );
    expect(find.text('Your Vibes'), findsNothing);
  });

  testWidgets('MyMixView displays custom vibe title and badgeLabel',
      (tester) async {
    final cubit = BloomeePlayerCubit(TestMusicPlayer());
    addTearDown(cubit.close);

    await tester.pumpWidget(
      host(
        MyMixView(initialMix: _shelf().toMixResult()),
        playerCubit: cubit,
      ),
    );
    await tester.pump();

    expect(find.text('Synthwave Mix'), findsOneWidget);
    expect(find.text('GENRE'), findsOneWidget);
    expect(find.text('5 tracks from your library & plays'), findsOneWidget);
    expect(find.text('Nightdrive'), findsOneWidget);
  });
}
