import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_state.dart';
import 'package:Bloomee/screens/screen/common_views/album_view.dart';
import 'package:Bloomee/services/cache/plugin_cache_repository.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/player_test_fixture.dart';

const albums = [
  AlbumSummary(id: 'local::1', title: 'North', artists: []),
  AlbumSummary(id: 'local::2', title: 'South', artists: []),
];

class _Cache extends Fake implements PluginCacheRepository {}

class _Plugins extends Fake implements PluginBloc {
  @override
  PluginState get state => const PluginState(loadedPluginIds: {'local'});
}

class _Library extends Fake implements LibraryItemsCubit {
  final liked = <String>{};
  @override
  Future<bool> isRemoteSaved(String id, dynamic type) async => false;
  @override
  Future<bool> isTrackLiked(Track track) async => liked.contains(track.id);
  @override
  Future<void> setTrackLiked(Track track, bool value) async {
    if (value) {
      liked.add(track.id);
    } else {
      liked.remove(track.id);
    }
  }
}

class _Service extends Fake implements PluginService {
  int calls = 0;
  @override
  Future<PluginResponse> execute(
      {required String pluginId, required PluginRequest request}) async {
    final album = albums[calls++];
    return PluginResponse.albumDetails(AlbumDetails(
        summary: album,
        tracks: PagedTracks(items: [
          Track(
              id: '${album.id}-track',
              title: '${album.title} track',
              artists: [],
              thumbnail: const Artwork(url: '', layout: ImageLayout.square),
              isExplicit: false)
        ])));
  }
}

void main() {
  testWidgets(
      'a horizontal swipe switches albums and bookmark targets the displayed track',
      (tester) async {
    ServiceLocator.pluginCache = _Cache();
    ServiceLocator.pluginService = _Service();
    final library = _Library();
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(MultiRepositoryProvider(
        providers: [
          RepositoryProvider<PluginBloc>.value(value: _Plugins()),
          RepositoryProvider<LibraryItemsCubit>.value(value: library),
          RepositoryProvider<BloomeePlayerCubit>.value(value: cubit),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home:
              AlbumView(album: albums.first, albums: albums, pluginId: 'local'),
        )));
    await tester.pumpAndSettle();
    expect(find.text('North track'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-245, 0));
    await tester.pumpAndSettle();
    expect(find.text('South track'), findsOneWidget);
    expect(find.text('North track'), findsNothing);
    await tester.tap(find.byIcon(Icons.bookmark_outline_rounded));
    await tester.pumpAndSettle();
    expect(library.liked, {'local::2-track'});
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
