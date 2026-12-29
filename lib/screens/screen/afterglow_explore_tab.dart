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
import 'package:Bloomee/screens/screen/home/chart_carousel.dart';
import 'package:Bloomee/screens/screen/home/collection_quick_play.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Afterglow **Explore** discovery hub:
/// - Inline plugin source switcher (shown when `>= 2` content resolvers loaded)
/// - Promoted `ChartCarousel`
/// - Sliding section filter pill rail (`All`, `Charts`, plugin sections)
/// - Pull-to-refresh (`RefreshIndicator`)
/// - Glass card skeleton grid during loading
/// - 2-column grid of bordered album/playlist/chart cards with an independent,
///   functional quick-play pill button!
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

  /// Tab-local source selection (defaults to `SettingsCubit.homePluginId` when
  /// empty so Listen Now's personal source stays stable).
  String? _selectedPluginId;
  int _selectedChip = 0;
  int _chartRefreshTick = 0;
  String? _busyPlayId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String? _resolveContentPluginId(PluginState plugins, SettingsState settings) {
    final resolvers = plugins.loadedContentResolvers;
    if (resolvers.isEmpty) return null;
    if (_selectedPluginId != null &&
        resolvers.any((p) => p.manifest.id == _selectedPluginId)) {
      return _selectedPluginId;
    }
    final preferred = settings.homePluginId;
    if (preferred.isNotEmpty &&
        resolvers.any((p) => p.manifest.id == preferred)) {
      return preferred;
    }
    return resolvers.first.manifest.id;
  }

  String? _resolveChartPluginId(PluginState plugins, String? contentPluginId) {
    final chartProviders = plugins.loadedChartProviders;
    if (chartProviders.isEmpty) return null;
    if (contentPluginId != null &&
        chartProviders.any((p) => p.manifest.id == contentPluginId)) {
      return contentPluginId;
    }
    return chartProviders.first.manifest.id;
  }

  void _load({bool bypassCache = false}) {
    final settings = context.read<SettingsCubit>().state;
    final plugins = context.read<PluginBloc>().state;
    final pluginId = _resolveContentPluginId(plugins, settings);
    if (pluginId != null &&
        (bypassCache ||
            _content.state.activePluginId != pluginId ||
            _content.state.homeSections == null)) {
      _content.add(GetHomeSections(
        pluginId: pluginId,
        bypassCache: bypassCache,
      ));
    }
    final cid = _resolveChartPluginId(plugins, pluginId);
    if (cid != null &&
        (bypassCache ||
            _charts.state.activePluginId != cid ||
            _charts.state.chartsStatus == ChartStatus.initial)) {
      _charts.add(LoadCharts(pluginId: cid));
    }
  }

  Future<void> _refresh() async {
    _load(bypassCache: true);
    setState(() => _chartRefreshTick++);
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }

  void _selectPlugin(String pluginId) {
    if (_selectedPluginId == pluginId) return;
    setState(() {
      _selectedPluginId = pluginId;
      _selectedChip = 0;
    });
    _load();
  }

  Future<void> _runQuickPlay(String entryId, Future<void> Function() action) async {
    if (_busyPlayId != null) return;
    setState(() => _busyPlayId = entryId);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busyPlayId = null);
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
          listener: (_, __) {
            if (_selectedPluginId == null) _load();
          },
        ),
      ],
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final metrics = HomeMetrics(
                width: constraints.maxWidth,
                screenHeight: MediaQuery.sizeOf(context).height,
              );
              return BlocBuilder<PluginBloc, PluginState>(
                builder: (context, pluginState) {
                  final settingsState = context.read<SettingsCubit>().state;
                  final resolvers = pluginState.loadedContentResolvers;
                  final activeContentPlugin =
                      _resolveContentPluginId(pluginState, settingsState);
                  final activeChartPlugin =
                      _resolveChartPluginId(pluginState, activeContentPlugin);

                  return BlocBuilder<ContentBloc, ContentState>(
                    bloc: _content,
                    builder: (context, contentState) {
                      return BlocBuilder<ChartBloc, ChartState>(
                        bloc: _charts,
                        builder: (context, chartState) {
                          return BlocBuilder<RecentlyCubit, RecentlyCubitState>(
                            builder: (context, recentState) {
                              final sections =
                                  contentState.homeSections ?? const <Section>[];
                              final charts = chartState.charts;

                              final labels = <String>['All'];
                              if (charts.isNotEmpty) labels.add('Charts');
                              if (sections.isEmpty &&
                                  recentState.tracks.isNotEmpty) {
                                labels.add('Recent');
                              }
                              for (final s in sections) {
                                final title = s.title.trim();
                                if (title.isNotEmpty && !labels.contains(title)) {
                                  labels.add(title);
                                }
                              }
                              final safeIdx =
                                  _selectedChip.clamp(0, labels.length - 1);
                              final selectedLabel = labels[safeIdx];

                              final entries = <ExploreEntry>[];
                              if (selectedLabel == 'All' ||
                                  selectedLabel == 'Charts') {
                                final cid =
                                    _charts.state.activePluginId ?? '';
                                for (final c in charts) {
                                  final url = c.thumbnail?.urlHigh ??
                                      c.thumbnail?.url ??
                                      c.thumbnail?.urlLow ??
                                      '';
                                  final entryId = 'chart:${c.id}';
                                  entries.add(ExploreEntry(
                                    id: entryId,
                                    title: c.title,
                                    subtitle: 'Top Chart',
                                    imageUrl: url,
                                    fallbackUrl: c.thumbnail?.url,
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => ChartScreen(
                                          pluginId: cid,
                                          chartId: c.id,
                                          chartTitle: c.title,
                                        ),
                                      ),
                                    ),
                                    onQuickPlay: () => _runQuickPlay(
                                      entryId,
                                      () => CollectionQuickPlay.playChart(
                                        context,
                                        pluginId: cid,
                                        chartId: c.id,
                                        title: c.title,
                                        imageUrl: url,
                                        fallbackUrl: c.thumbnail?.url,
                                      ),
                                    ),
                                  ));
                                }
                              }
                              if (sections.isEmpty &&
                                  (selectedLabel == 'Recent' ||
                                      selectedLabel == 'All') &&
                                  recentState.tracks.isNotEmpty) {
                                for (var i = 0;
                                    i < recentState.tracks.length;
                                    i++) {
                                  final t = recentState.tracks[i];
                                  void playTrack() => context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .loadPlaylist(
                                        Playlist(
                                          tracks: recentState.tracks,
                                          title: 'Explore',
                                        ),
                                        idx: i,
                                        doPlay: true,
                                      );
                                  entries.add(ExploreEntry(
                                    id: 'recent:${t.id}:$i',
                                    title: t.title,
                                    subtitle: t.artists
                                        .map((a) => a.name)
                                        .join(', '),
                                    imageUrl: t.thumbnail.url,
                                    fallbackUrl: t.thumbnail.urlLow,
                                    onTap: playTrack,
                                    onQuickPlay: playTrack,
                                  ));
                                }
                              }

                              final pluginId =
                                  contentState.activePluginId ?? '';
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

                              final isLoading = entries.isEmpty &&
                                  contentState.homeSectionsStatus ==
                                      DetailStatus.loading;

                              return RefreshIndicator(
                                color: AppTheme.accentColor1,
                                backgroundColor: const Color(0xFF191422),
                                onRefresh: _refresh,
                                child: CustomScrollView(
                                  physics: const AlwaysScrollableScrollPhysics(
                                    parent: BouncingScrollPhysics(),
                                  ),
                                  slivers: [
                                    const SliverToBoxAdapter(
                                      child: AfterglowHeader(title: 'Explore'),
                                    ),
                                    if (resolvers.length > 1)
                                      SliverToBoxAdapter(
                                        child: Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 10),
                                          child: ExplorePluginSwitcher(
                                            plugins: [
                                              for (final p in resolvers)
                                                (
                                                  p.manifest.id,
                                                  p.manifest.name,
                                                ),
                                            ],
                                            selectedId:
                                                activeContentPlugin ?? '',
                                            onSelected: _selectPlugin,
                                          ),
                                        ),
                                      ),
                                    SliverToBoxAdapter(
                                      child: ChartCarousel(
                                        metrics: metrics,
                                        pluginId: activeChartPlugin,
                                        refreshTick: _chartRefreshTick,
                                        topPadding: 6,
                                      ),
                                    ),
                                    const SliverToBoxAdapter(
                                      child: SizedBox(height: 18),
                                    ),
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 16),
                                        child: AfterglowSelectionPillRail(
                                          labels: labels,
                                          selectedIndex: safeIdx,
                                          onSelected: (idx) => setState(
                                              () => _selectedChip = idx),
                                        ),
                                      ),
                                    ),
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            16, 0, 16, 12),
                                        child: Text(
                                          isLoading
                                              ? 'Loading...'
                                              : '${entries.length} ${entries.length == 1 ? 'item' : 'items'}',
                                          style: const TextStyle(
                                            fontFamily: 'Gilroy',
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                            color: AppTheme.mutedColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (isLoading)
                                      SliverPadding(
                                        padding: EdgeInsets.fromLTRB(
                                            16, 0, 16, bottomPad),
                                        sliver:
                                            const ExploreSkeletonGrid(),
                                      )
                                    else if (entries.isEmpty)
                                      SliverToBoxAdapter(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 16),
                                          child: Container(
                                            padding: const EdgeInsets.all(20),
                                            decoration: AppTheme.panel(19),
                                            child: const Text(
                                              'No releases to show yet. Add a content plugin in Settings or pull to refresh.',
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
                                        padding: EdgeInsets.fromLTRB(
                                            16, 0, 16, bottomPad),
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
                                              return AfterglowExploreCard(
                                                entry: entry,
                                                isLoadingPlay:
                                                    _busyPlayId == entry.id,
                                              );
                                            },
                                            childCount: entries.length,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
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

  ExploreEntry _entryForMediaItem(
    BuildContext context,
    MediaItem item,
    Section section,
    String pluginId,
  ) =>
      item.when(
        track: (t) {
          void playTrack() {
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
          }

          return ExploreEntry(
            id: 't:${t.id}',
            title: t.title,
            subtitle: t.artists.map((a) => a.name).join(', '),
            imageUrl: t.thumbnail.url,
            fallbackUrl: t.thumbnail.urlLow,
            onTap: playTrack,
            onQuickPlay: playTrack,
          );
        },
        album: (a) {
          final entryId = 'a:${a.id}';
          final subtitle = a.artists.map((r) => r.name).join(', ');
          return ExploreEntry(
            id: entryId,
            title: a.title,
            subtitle: subtitle.isNotEmpty ? subtitle : 'Album',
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
            onQuickPlay: () => _runQuickPlay(
              entryId,
              () => CollectionQuickPlay.playAlbum(
                context,
                pluginId: pluginId,
                id: a.id,
                title: a.title,
                subtitle: subtitle,
                imageUrl: a.thumbnail?.url ?? '',
                fallbackUrl: a.thumbnail?.urlLow,
              ),
            ),
          );
        },
        artist: (r) {
          final entryId = 'r:${r.id}';
          void openArtist() => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ArtistView(artist: r, pluginId: pluginId),
                ),
              );
          return ExploreEntry(
            id: entryId,
            title: r.name,
            subtitle: r.subtitle ?? 'Artist',
            imageUrl: r.thumbnail?.url ?? '',
            fallbackUrl: r.thumbnail?.urlLow,
            onTap: openArtist,
            onQuickPlay: () => _runQuickPlay(entryId, () async {
              final ok = await CollectionQuickPlay.playArtist(
                context,
                pluginId: pluginId,
                id: r.id,
                name: r.name,
              );
              if (!ok && context.mounted) openArtist();
            }),
          );
        },
        playlist: (p) {
          final entryId = 'p:${p.id}';
          final subtitle = p.owner ?? 'Playlist';
          return ExploreEntry(
            id: entryId,
            title: p.title,
            subtitle: subtitle,
            imageUrl: p.thumbnail.url,
            fallbackUrl: p.thumbnail.urlLow,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    OnlPlaylistView(playlist: p, pluginId: pluginId),
              ),
            ),
            onQuickPlay: () => _runQuickPlay(
              entryId,
              () => CollectionQuickPlay.playPlaylist(
                context,
                pluginId: pluginId,
                id: p.id,
                title: p.title,
                subtitle: subtitle,
                imageUrl: p.thumbnail.url,
                fallbackUrl: p.thumbnail.urlLow,
              ),
            ),
          );
        },
      );
}

/// Inline horizontal pill switcher allowing quick switching between loaded
/// content resolver plugins without visiting Settings.
class ExplorePluginSwitcher extends StatelessWidget {
  final List<(String id, String name)> plugins;
  final String selectedId;
  final ValueChanged<String> onSelected;

  const ExplorePluginSwitcher({
    super.key,
    required this.plugins,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    if (plugins.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: plugins.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (id, name) = plugins[index];
          final active = id == selectedId;
          return AfterglowPressSurface(
            borderRadius: BorderRadius.circular(999),
            pressScale: 0.95,
            onTap: () => onSelected(id),
            child: AnimatedContainer(
              duration: AfterglowMotion.glassRelease,
              curve: AfterglowMotion.easeGlass,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: active
                    ? AppTheme.accentColor1.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active
                      ? AppTheme.accentColor1.withValues(alpha: 0.6)
                      : Colors.white.withValues(alpha: 0.12),
                  width: 0.9,
                ),
              ),
              child: Center(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? AppTheme.primaryColor1 : Colors.white70,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Loading placeholder grid matching [AfterglowExploreCard] geometry.
class ExploreSkeletonGrid extends StatelessWidget {
  final int count;
  const ExploreSkeletonGrid({super.key, this.count = 6});

  @override
  Widget build(BuildContext context) {
    return SliverGrid(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 210,
        crossAxisSpacing: 13,
        mainAxisSpacing: 20,
        childAspectRatio: 0.76,
      ),
      delegate: SliverChildBuilderDelegate(
        (_, __) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: HomeSkeleton(
                width: double.infinity,
                height: double.infinity,
                radius: 17,
              ),
            ),
            SizedBox(height: 9),
            HomeSkeleton(width: 120, height: 14, radius: 6),
            SizedBox(height: 6),
            HomeSkeleton(width: 78, height: 12, radius: 6),
          ],
        ),
        childCount: count,
      ),
    );
  }
}

/// View-model for a single discovery card on Explore.
class ExploreEntry {
  final String id;
  final String title;
  final String subtitle;
  final String imageUrl;
  final String? fallbackUrl;
  final VoidCallback onTap;
  final VoidCallback onQuickPlay;

  const ExploreEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    this.fallbackUrl,
    required this.onTap,
    required this.onQuickPlay,
  });
}

/// Bordered glass artwork card with an independent floating bottom-right
/// quick-play pill button.
class AfterglowExploreCard extends StatelessWidget {
  final ExploreEntry entry;
  final bool isLoadingPlay;

  const AfterglowExploreCard({
    super.key,
    required this.entry,
    this.isLoadingPlay = false,
  });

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
                  child: AfterglowPressSurface(
                    key: ValueKey('quick_play_${entry.id}'),
                    borderRadius: BorderRadius.circular(999),
                    pressScale: 0.88,
                    onTap: entry.onQuickPlay,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: AppTheme.glassPill(radius: 999),
                      child: Center(
                        child: isLoadingPlay
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.play_arrow_rounded,
                                size: 19,
                                color: Colors.white,
                              ),
                      ),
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
