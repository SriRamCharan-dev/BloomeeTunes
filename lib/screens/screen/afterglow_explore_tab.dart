import 'package:Bloomee/blocs/explore/cubit/explore_cubits.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_bloc.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_event.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_state.dart';
import 'package:Bloomee/plugins/blocs/content/content_bloc.dart';
import 'package:Bloomee/plugins/blocs/content/content_event.dart';
import 'package:Bloomee/plugins/blocs/content/content_state.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_state.dart';
import 'package:Bloomee/screens/screen/chart/chart_view.dart';
import 'package:Bloomee/screens/screen/common_views/album_view.dart';
import 'package:Bloomee/screens/screen/common_views/artist_view.dart';
import 'package:Bloomee/screens/screen/common_views/playlist_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Exact Afterglow **Explore** tab:
/// - Clean `bloomee.` eyebrow + `Explore` title
/// - Sliding `SelectionGlass` pill rail filtering real plugin sections + Charts
/// - Track/item count + 2-column grid of `rounded-[17px]` bordered album cards
///   with floating bottom-right `liquid-glass` play pill & left-aligned text!
class AfterglowExploreTab extends StatefulWidget {
  const AfterglowExploreTab({super.key});

  @override
  State<AfterglowExploreTab> createState() => _AfterglowExploreTabState();
}

class _AfterglowExploreTabState extends State<AfterglowExploreTab> {
  late final ContentBloc _content =
      ContentBloc(pluginService: ServiceLocator.pluginService);
  late final ChartBloc _charts =
      ChartBloc(pluginService: ServiceLocator.pluginService);
  int _selectedChip = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final settings = context.read<SettingsCubit>().state;
    final plugins = context.read<PluginBloc>().state;
    final resolvers = plugins.loadedContentResolvers;
    if (resolvers.isNotEmpty) {
      final preferred = settings.homePluginId;
      final pluginId = preferred.isNotEmpty &&
              resolvers.any((p) => p.manifest.id == preferred)
          ? preferred
          : resolvers.first.manifest.id;
      if (_content.state.activePluginId != pluginId ||
          _content.state.homeSections == null) {
        _content.add(GetHomeSections(pluginId: pluginId));
      }
    }
    final chartProviders = plugins.loadedChartProviders;
    if (chartProviders.isNotEmpty) {
      final cid = chartProviders.first.manifest.id;
      if (_charts.state.activePluginId != cid ||
          _charts.state.chartsStatus == ChartStatus.initial) {
        _charts.add(LoadCharts(pluginId: cid));
      }
    }
  }

  @override
  void dispose() {
    _content.close();
    _charts.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom + 185;
    return MultiBlocListener(
      listeners: [
        BlocListener<PluginBloc, PluginState>(
          listenWhen: (a, b) =>
              a.loadedContentResolvers != b.loadedContentResolvers ||
              a.loadedChartProviders != b.loadedChartProviders,
          listener: (_, __) => _load(),
        ),
        BlocListener<SettingsCubit, SettingsState>(
          listenWhen: (a, b) => a.homePluginId != b.homePluginId,
          listener: (_, __) => _load(),
        ),
      ],
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: BlocBuilder<ContentBloc, ContentState>(
            bloc: _content,
            builder: (context, contentState) {
              return BlocBuilder<ChartBloc, ChartState>(
                bloc: _charts,
                builder: (context, chartState) {
                  return BlocBuilder<RecentlyCubit, RecentlyCubitState>(
                    builder: (context, recentState) {
                      final sections = contentState.homeSections ?? const <Section>[];
                      final charts = chartState.charts;

                      final labels = <String>['All'];
                      if (charts.isNotEmpty) labels.add('Charts');
                      if (recentState.tracks.isNotEmpty) labels.add('Recent');
                      for (final s in sections) {
                        final title = s.title.trim();
                        if (title.isNotEmpty && !labels.contains(title)) {
                          labels.add(title);
                        }
                      }
                      final safeIdx = _selectedChip.clamp(0, labels.length - 1);
                      final selectedLabel = labels[safeIdx];

                      final entries = <_ExploreEntry>[];
                      if (selectedLabel == 'All' || selectedLabel == 'Charts') {
                        for (final c in charts) {
                          final url = c.thumbnail?.urlHigh ??
                              c.thumbnail?.url ??
                              c.thumbnail?.urlLow ??
                              '';
                          entries.add(_ExploreEntry(
                            id: 'chart:${c.id}',
                            title: c.title,
                            subtitle: 'Top Chart',
                            imageUrl: url,
                            fallbackUrl: c.thumbnail?.url,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChartScreen(
                                  pluginId: _charts.state.activePluginId ?? '',
                                  chartId: c.id,
                                  chartTitle: c.title,
                                ),
                              ),
                            ),
                          ));
                        }
                      }
                      if (selectedLabel == 'Recent' ||
                          (selectedLabel == 'All' &&
                              sections.isEmpty &&
                              recentState.tracks.isNotEmpty)) {
                        for (var i = 0; i < recentState.tracks.length; i++) {
                          final t = recentState.tracks[i];
                          entries.add(_ExploreEntry(
                            id: 'recent:${t.id}:$i',
                            title: t.title,
                            subtitle: t.artists.map((a) => a.name).join(', '),
                            imageUrl: t.thumbnail.url,
                            fallbackUrl: t.thumbnail.urlLow,
                            onTap: () => context
                                .read<BloomeePlayerCubit>()
                                .bloomeePlayer
                                .loadPlaylist(
                                  Playlist(
                                      tracks: recentState.tracks,
                                      title: 'Explore'),
                                  idx: i,
                                  doPlay: true,
                                ),
                          ));
                        }
                      }

                      final pluginId = contentState.activePluginId ?? '';
                      for (final s in sections) {
                        if (selectedLabel != 'All' &&
                            selectedLabel != s.title.trim()) {
                          continue;
                        }
                        for (final item in s.items) {
                          entries.add(_entryForMediaItem(
                              context, item, s, pluginId));
                        }
                      }

                      return CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        slivers: [
                          const SliverToBoxAdapter(
                            child: AfterglowHeader(title: 'Explore'),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: AfterglowSelectionPillRail(
                                labels: labels,
                                selectedIndex: safeIdx,
                                onSelected: (idx) =>
                                    setState(() => _selectedChip = idx),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Text(
                                '${entries.length} ${entries.length == 1 ? 'item' : 'items'}',
                                style: const TextStyle(
                                  fontFamily: 'Gilroy',
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.mutedColor,
                                ),
                              ),
                            ),
                          ),
                          if (entries.isEmpty &&
                              contentState.homeSectionsStatus ==
                                  DetailStatus.loading)
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 64),
                                child: Center(
                                  child: CircularProgressIndicator(
                                    color: AppTheme.accentColor1,
                                  ),
                                ),
                              ),
                            )
                          else if (entries.isEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: AppTheme.panel(19),
                                  child: const Text(
                                    'No releases to show yet. Add a content plugin in Settings or play tracks to fill Explore.',
                                    style: TextStyle(
                                      color: AppTheme.mutedColor,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding:
                                  EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
                              sliver: SliverGrid(
                                gridDelegate:
                                    const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 210,
                                  crossAxisSpacing: 13,
                                  mainAxisSpacing: 20,
                                  childAspectRatio: 0.76,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final entry = entries[index];
                                    return _AfterglowExploreCard(entry: entry);
                                  },
                                  childCount: entries.length,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  _ExploreEntry _entryForMediaItem(
    BuildContext context,
    MediaItem item,
    Section section,
    String pluginId,
  ) =>
      item.when(
        track: (t) => _ExploreEntry(
          id: 't:${t.id}',
          title: t.title,
          subtitle: t.artists.map((a) => a.name).join(', '),
          imageUrl: t.thumbnail.url,
          fallbackUrl: t.thumbnail.urlLow,
          onTap: () {
            final tracks = [
              for (final i in section.items)
                ...i.when(
                  track: (tr) => [tr],
                  album: (_) => const <Track>[],
                  artist: (_) => const <Track>[],
                  playlist: (_) => const <Track>[],
                ),
            ];
            final idx = tracks.indexWhere((tr) => tr.id == t.id);
            context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
                  Playlist(tracks: tracks, title: section.title),
                  idx: idx < 0 ? 0 : idx,
                  doPlay: true,
                );
          },
        ),
        album: (a) => _ExploreEntry(
          id: 'a:${a.id}',
          title: a.title,
          subtitle: a.artists.map((r) => r.name).join(', '),
          imageUrl: a.thumbnail?.url ?? '',
          fallbackUrl: a.thumbnail?.urlLow,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AlbumView(
                album: a,
                pluginId: pluginId,
                albums: section.items
                    .whereType<MediaItem_Album>()
                    .map((x) => x.field0)
                    .toList(),
              ),
            ),
          ),
        ),
        artist: (r) => _ExploreEntry(
          id: 'r:${r.id}',
          title: r.name,
          subtitle: r.subtitle ?? 'Artist',
          imageUrl: r.thumbnail?.url ?? '',
          fallbackUrl: r.thumbnail?.urlLow,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ArtistView(artist: r, pluginId: pluginId),
            ),
          ),
        ),
        playlist: (p) => _ExploreEntry(
          id: 'p:${p.id}',
          title: p.title,
          subtitle: p.owner ?? 'Playlist',
          imageUrl: p.thumbnail.url,
          fallbackUrl: p.thumbnail.urlLow,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => OnlPlaylistView(playlist: p, pluginId: pluginId),
            ),
          ),
        ),
      );
}

class _ExploreEntry {
  final String id;
  final String title;
  final String subtitle;
  final String imageUrl;
  final String? fallbackUrl;
  final VoidCallback onTap;

  const _ExploreEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    this.fallbackUrl,
    required this.onTap,
  });
}

class _AfterglowExploreCard extends StatelessWidget {
  final _ExploreEntry entry;
  const _AfterglowExploreCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(17),
      pressScale: 0.98,
      onTap: entry.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                AfterglowArtworkBox(
                  imageUrl: entry.imageUrl,
                  fallbackUrl: entry.fallbackUrl,
                  radius: 17,
                  borderColor: const Color(0x24FFFFFF),
                  shadows: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      blurRadius: 18,
                      offset: Offset(0, 7),
                    ),
                  ],
                ),
                Positioned(
                  right: 9,
                  bottom: 9,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: AppTheme.glassPill(radius: 999),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Unageo',
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: AppTheme.primaryColor1,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            entry.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppTheme.primaryColor2,
            ),
          ),
        ],
      ),
    );
  }
}
