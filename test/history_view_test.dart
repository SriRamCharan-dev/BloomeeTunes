import 'package:Bloomee/blocs/history/cubit/history_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/recents_view.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

class _FakeHistoryCubit extends Cubit<HistoryState> implements HistoryCubit {
  _FakeHistoryCubit(super.initialState);
}

class _RecordingPlayer extends TestMusicPlayer {
  Playlist? lastPlaylist;
  int? lastIndex;

  @override
  Future<void> loadPlaylist(
    Playlist playlist, {
    int idx = 0,
    bool doPlay = false,
    bool shuffling = false,
  }) async {
    lastPlaylist = playlist;
    lastIndex = idx;
  }
}

void main() {
  Widget host(
    HistoryState state, {
    required BloomeePlayerCubit playerCubit,
  }) =>
      MultiBlocProvider(
        providers: [
          BlocProvider<HistoryCubit>(
            create: (_) => _FakeHistoryCubit(state),
          ),
          BlocProvider<BloomeePlayerCubit>.value(value: playerCubit),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              disableAnimations: true,
            ),
            child: HistoryView(),
          ),
        ),
      );

  testWidgets('HistoryView renders empty SignBoardWidget when history is empty',
      (tester) async {
    final player = _RecordingPlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(cubit.close);

    await tester.pumpWidget(host(const HistoryState(tracks: []), playerCubit: cubit));
    await tester.pump();
    expect(find.byType(SignBoardWidget), findsOneWidget);
    expect(find.textContaining('No listening history yet'), findsOneWidget);
  });

  testWidgets('HistoryView renders error state when HistoryError is emitted',
      (tester) async {
    final player = _RecordingPlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(cubit.close);

    await tester.pumpWidget(
      host(
        const HistoryError(message: 'Could not load listening history.'),
        playerCubit: cubit,
      ),
    );
    await tester.pump();
    expect(find.byType(SignBoardWidget), findsOneWidget);
    expect(find.text('Could not load listening history.'), findsOneWidget);
  });

  testWidgets('HistoryView renders track rows, plays on tap, and labels Backup button',
      (tester) async {
    final player = _RecordingPlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(cubit.close);

    const track = Track(
      id: 'p1::t1',
      title: 'Midnight Echo',
      artists: [ArtistSummary(id: 'a1', name: 'Synthwave')],
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false,
    );
    await tester.pumpWidget(host(HistoryState(tracks: [track]), playerCubit: cubit));
    await tester.pump();
    expect(find.text('Midnight Echo'), findsOneWidget);
    expect(find.byTooltip('Backup & storage'), findsOneWidget);

    await tester.tap(find.text('Midnight Echo'));
    await tester.pump();
    expect(player.lastPlaylist?.title, 'History');
    expect(player.lastIndex, 0);
  });
}
