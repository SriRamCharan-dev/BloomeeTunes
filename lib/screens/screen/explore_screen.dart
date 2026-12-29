import 'dart:developer';

import 'package:Bloomee/blocs/explore/cubit/explore_cubits.dart';
import 'package:Bloomee/blocs/lastdotfm/lastdotfm_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/notification/notification_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/plugins/blocs/content/content_bloc.dart';
import 'package:Bloomee/plugins/blocs/content/content_event.dart';
import 'package:Bloomee/plugins/blocs/content/content_state.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_state.dart';
import 'package:Bloomee/screens/screen/home/chart_carousel.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/screens/screen/home/jump_back_in_grid.dart';
import 'package:Bloomee/screens/screen/home/my_mix_hero.dart';
import 'package:Bloomee/screens/screen/home/my_mix_view.dart';
import 'package:Bloomee/screens/screen/home/track_shelf.dart';
import 'package:Bloomee/screens/screen/home/vibe_shelves_section.dart';
import 'package:Bloomee/screens/screen/home_views/notification_view.dart';
import 'package:Bloomee/screens/screen/home_views/recents_view.dart';
import 'package:Bloomee/screens/widgets/feed_card.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/recommendations/radio_shelves.dart';
import 'package:badges/badges.dart' as badges;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';

/// Minimum number of recorded plays before Listen Now switches from its
/// cold-start starter layout (welcome card + temporary charts teaser) to the
/// purely personal layout.
const int kListenNowColdStartThreshold = 5;

/// Listen Now (Home): personal hub featuring the `My Mix` liquid-glass hero,
/// `Jump Back In` quick-play grid, local-only `Your Vibes` clusters,
/// `Recently`, `"Because you listened to…"` radio shelves, optional
/// `Last.fm Picks`, and announcements (`HomeFeedCard`).
/// Generic discovery (charts & plugin catalog sections) lives on Explore (`/Discover`).
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});
  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  late final ContentBloc _home =
      ContentBloc(pluginService: ServiceLocator.pluginService);

  PersonalMixResult? _mixResult;
  bool _mixLoading = true;
  int _mixGeneration = 0;

  List<LocalVibeShelf> _vibeShelves = const [];
  bool _vibesLoading = true;

  List<RadioShelf> _radioShelves = const [];
  int _radioGeneration = 0;

  Future<List<Track>>? _lastFm;

  @override
  void initState() {
    super.initState();
    _loadHomeSections();
    _loadVibeShelves();
    _loadLastFm();
    if (context.read<PluginBloc>().state.loadedContentResolvers.isEmpty) {
      _mixLoading = false;
    }
  }

  @override
  void dispose() {
    _home.close();
    super.dispose();
  }

  /// Loads plugin home sections quietly in the background solely as seed pool
  /// input for `personalMixDetailed`.
  void _loadHomeSections() {
    final settings = context.read<SettingsCubit>().state;
    if (!settings.settingsReady) return;
    final plugins = context.read<PluginBloc>().state;
    final resolvers = plugins.loadedContentResolvers;
    if (resolvers.isEmpty) {
      if (mounted) {
        setState(() {
          _mixResult = null;
          _mixLoading = false;
          _radioShelves = const [];
        });
      }
      return;
    }

    final preferred = settings.homePluginId;
    if (preferred.isNotEmpty &&
        !resolvers.any((p) => p.manifest.id == preferred) &&
        plugins.availablePlugins.any((p) => p.manifest.id == preferred)) {
      return;
    }

    final pluginId = _homePluginId(resolvers);
    if (_home.state.activePluginId == pluginId &&
        _home.state.homeSections != null) {
      return;
    }
    _home.add(GetHomeSections(pluginId: pluginId));
  }

  String _homePluginId(List<dynamic> resolvers) {
    final preferred = context.read<SettingsCubit>().state.homePluginId;
    return preferred.isNotEmpty &&
            resolvers.any((p) => p.manifest.id == preferred)
        ? preferred
        : resolvers.first.manifest.id;
  }

  Future<void> _loadVibeShelves() async {
    try {
      final shelves = await loadLocalVibeShelves();
      if (!mounted) return;
      setState(() {
        _vibeShelves = shelves;
        _vibesLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _vibesLoading = false);
    }
  }

  Future<void> _loadRadioShelves(
    String pluginId, {
    bool forceRefresh = false,
  }) async {
    final gen = ++_radioGeneration;
    final recent = context.read<RecentlyCubit>().state.tracks;
    final excludeIds = <String>{
      for (final t in _mixResult?.tracks ?? const <Track>[]) t.id,
      for (final t in recent) t.id,
    };
    final shelves = await RadioShelvesService.load(
      pluginService: ServiceLocator.pluginService,
      pluginId: pluginId,
      excludeIds: excludeIds,
      forceRefresh: forceRefresh,
    );
    if (!mounted || gen != _radioGeneration) return;
    setState(() => _radioShelves = shelves);
  }

  void _loadLastFm({bool force = false}) {
    final enabled = context.read<SettingsCubit>().state.lFMPicks;
    if (!enabled) {
      if (_lastFm != null) setState(() => _lastFm = null);
      return;
    }
    if (_lastFm != null && !force) return;
    final plugins = context.read<PluginBloc>().state;
    final priority = context.read<SettingsCubit>().state.resolverPriority;
    final ids =
        plugins.loadedContentResolvers.map((p) => p.manifest.id).toList();
    if (ids.isEmpty) return;
    final future = context.read<LastdotfmCubit>().getRecommendedTracks(
      resolverPluginIds: [
        ...priority.where(ids.contains),
        ...ids.where((id) => !priority.contains(id)),
      ],
    ).catchError((Object e) {
      log('Last.fm picks failed: $e', name: 'ExploreScreen');
      return const <Track>[];
    });
    setState(() => _lastFm = future);
  }

  Future<PersonalMixResult> _buildMix(
    String pluginId,
    List<Section> sections, {
    bool forceRadioRefresh = false,
  }) async {
    final gen = ++_mixGeneration;
    if (mounted) setState(() => _mixLoading = true);
    final result = await personalMixDetailed(
      ServiceLocator.pluginService,
      pluginId,
      sections,
    );
    if (mounted && gen == _mixGeneration) {
      setState(() {
        _mixResult = result;
        _mixLoading = false;
      });
      _loadRadioShelves(pluginId, forceRefresh: forceRadioRefresh);
    }
    return result;
  }

  Future<void> _refresh() async {
    final resolvers = context.read<PluginBloc>().state.loadedContentResolvers;
    if (resolvers.isNotEmpty) {
      final pid = _homePluginId(resolvers);
      _home.add(GetHomeSections(
        pluginId: pid,
        bypassCache: true,
      ));
      _loadRadioShelves(pid, forceRefresh: true);
    }
    _loadLastFm(force: true);
    await Future.wait([
      _loadVibeShelves(),
      context.read<NotificationCubit>().refresh(force: true),
    ]);
  }

  void _playMix({bool shuffle = false}) {
    final mix = _mixResult;
    if (mix == null || mix.tracks.isEmpty) return;
    context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
          Playlist(tracks: mix.tracks, title: 'My Mix'),
          idx: 0,
          doPlay: true,
          shuffling: shuffle,
        );
  }

  void _openMixView() {
    final mix = _mixResult;
    if (mix == null) return;
    final pluginId = _home.state.activePluginId ?? '';
    final sections = _home.state.homeSections ?? const <Section>[];
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MyMixView(
          initialMix: mix,
          onRefreshMix: pluginId.isEmpty
              ? null
              : () => _buildMix(pluginId, sections),
        ),
      ),
    );
  }

  void _openVibeShelf(LocalVibeShelf shelf) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MyMixView(initialMix: shelf.toMixResult()),
      ),
    );
  }

  void _quickPlayVibeShelf(LocalVibeShelf shelf) {
    if (shelf.tracks.isEmpty) return;
    context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
          Playlist(tracks: shelf.tracks, title: shelf.title),
          idx: 0,
          doPlay: true,
        );
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<ContentBloc, ContentState>(
          bloc: _home,
          listenWhen: (a, b) =>
              a.homeSectionsStatus != b.homeSectionsStatus ||
              a.activePluginId != b.activePluginId,
          listener: (context, state) {
            if (state.homeSectionsStatus == DetailStatus.initial) {
              setState(() {
                _mixResult = null;
                _mixLoading = true;
              });
            } else if (state.homeSectionsStatus == DetailStatus.loaded ||
                state.homeSectionsStatus == DetailStatus.error) {
              final plugin = state.activePluginId;
              if (plugin != null && plugin.isNotEmpty) {
                _buildMix(plugin, state.homeSections ?? const []);
              } else {
                setState(() => _mixLoading = false);
              }
            }
          },
        ),
        BlocListener<SettingsCubit, SettingsState>(
          listenWhen: (a, b) =>
              a.homePluginId != b.homePluginId ||
              (!a.settingsReady && b.settingsReady),
          listener: (context, _) {
            _home.add(const ClearHomeSections());
            _loadHomeSections();
            _loadLastFm();
          },
        ),
        BlocListener<SettingsCubit, SettingsState>(
          listenWhen: (a, b) => a.lFMPicks != b.lFMPicks,
          listener: (context, _) => _loadLastFm(force: true),
        ),
        BlocListener<PluginBloc, PluginState>(
          listenWhen: (a, b) =>
              a.loadedContentResolvers != b.loadedContentResolvers ||
              a.loadedPluginIds != b.loadedPluginIds,
          listener: (context, plugins) {
            if (plugins.loadedContentResolvers.isEmpty) {
              _home.add(const ClearHomeSections());
              setState(() {
                _mixResult = null;
                _mixLoading = false;
                _radioShelves = const [];
              });
              return;
            }
            final active = _home.state.activePluginId;
            if (active != null && !plugins.loadedPluginIds.contains(active)) {
              _home.add(const ClearHomeSections());
            }
            _loadHomeSections();
            _loadLastFm();
          },
        ),
        BlocListener<RecentlyCubit, RecentlyCubitState>(
          listenWhen: (a, b) => a.tracks.length != b.tracks.length,
          listener: (_, __) => _loadVibeShelves(),
        ),
      ],
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final m = HomeMetrics(
                width: constraints.maxWidth,
                screenHeight: MediaQuery.sizeOf(context).height,
              );
              final jumpCount = constraints.maxWidth >= 640 ? 8 : 6;
              return BlocBuilder<RecentlyCubit, RecentlyCubitState>(
                builder: (context, recentState) {
                  final isHistoryInitial = recentState is RecentlyCubitInitial;
                  final isColdStart = !isHistoryInitial &&
                      recentState.tracks.length < kListenNowColdStartThreshold;

                  return RefreshIndicator(
                    color: Default_Theme.accentColor1,
                    backgroundColor: const Color(0xFF191422),
                    onRefresh: _refresh,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: ClampingScrollPhysics(),
                      ),
                      slivers: [
                        const CustomDiscoverBar(),
                        if (isHistoryInitial) ...[
                          const SliverToBoxAdapter(child: MyMixHeroSkeleton()),
                          const SliverToBoxAdapter(child: SizedBox(height: 22)),
                          SliverToBoxAdapter(
                            child: JumpBackInSkeleton(tileCount: jumpCount),
                          ),
                        ] else if (isColdStart) ...[
                          SliverToBoxAdapter(
                            child: ListenNowColdStartCard(
                              onExploreTap: () => context.go('/Discover'),
                            ),
                          ),
                          if (_mixResult != null &&
                              _mixResult!.tracks.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 20),
                            ),
                            SliverToBoxAdapter(
                              child: MyMixHero(
                                mix: _mixResult!,
                                onPlay: () => _playMix(),
                                onShuffle: () => _playMix(shuffle: true),
                                onOpen: _openMixView,
                              ),
                            ),
                          ],
                          if (_vibeShelves.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 22),
                            ),
                            SliverToBoxAdapter(
                              child: VibeShelvesSection(
                                shelves: _vibeShelves,
                                onOpen: _openVibeShelf,
                                onQuickPlay: _quickPlayVibeShelf,
                              ),
                            ),
                          ],
                          SliverToBoxAdapter(
                            child: _RecentlyShelf(metrics: m),
                          ),
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(20, 24, 20, 0),
                              child: Text(
                                'Trending Charts',
                                style: HomeSectionTitle.style,
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: ChartCarousel(
                              metrics: m,
                              topPadding: 10,
                            ),
                          ),
                        ] else ...[
                          SliverToBoxAdapter(
                            child: _mixLoading
                                ? const MyMixHeroSkeleton()
                                : (_mixResult != null &&
                                        _mixResult!.tracks.isNotEmpty)
                                    ? MyMixHero(
                                        mix: _mixResult!,
                                        onPlay: () => _playMix(),
                                        onShuffle: () =>
                                            _playMix(shuffle: true),
                                        onOpen: _openMixView,
                                      )
                                    : const SizedBox.shrink(),
                          ),
                          const SliverToBoxAdapter(child: SizedBox(height: 22)),
                          SliverToBoxAdapter(
                            child: JumpBackInGrid(maxItems: jumpCount),
                          ),
                          if (_vibesLoading) ...[
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 22),
                            ),
                            const SliverToBoxAdapter(
                              child: VibeShelvesSkeleton(),
                            ),
                          ] else if (_vibeShelves.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 22),
                            ),
                            SliverToBoxAdapter(
                              child: VibeShelvesSection(
                                shelves: _vibeShelves,
                                onOpen: _openVibeShelf,
                                onQuickPlay: _quickPlayVibeShelf,
                              ),
                            ),
                          ],
                          SliverToBoxAdapter(
                            child: _RecentlyShelf(metrics: m),
                          ),
                          for (final shelf in _radioShelves)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: _trackShelfSpacing,
                                child: HomeTrackShelf(
                                  key: ValueKey(shelf.id),
                                  eyebrow: shelf.eyebrow,
                                  eyebrowLeading: ClipOval(
                                    child: AfterglowArtworkBox(
                                      imageUrl: shelf.seed.thumbnail.url,
                                      fallbackUrl: shelf.seed.thumbnail.urlLow,
                                      width: 36,
                                      height: 36,
                                      radius: 999,
                                    ),
                                  ),
                                  label: shelf.title,
                                  queueTitle: 'Radio: ${shelf.title}',
                                  tracks: shelf.tracks,
                                  metrics: m,
                                ),
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: _LastFmShelf(future: _lastFm, metrics: m),
                          ),
                        ],
                        const SliverToBoxAdapter(child: HomeFeedCard()),
                        SliverPadding(
                          padding: EdgeInsets.only(
                            bottom: MediaQuery.paddingOf(context).bottom + 185,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Friendly starter card shown on Listen Now until a listener logs enough
/// plays for the full personal layout.
class ListenNowColdStartCard extends StatelessWidget {
  final VoidCallback onExploreTap;

  const ListenNowColdStartCard({super.key, required this.onExploreTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.panel(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'PERSONALIZING',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
              color: AppTheme.accentColor1,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Listen Now adapts as you play',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: AppTheme.primaryColor1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Play a few songs or start with trending charts to unlock your personal My Mix and Jump Back In shortcuts.',
            style: TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 13.5,
              height: 1.35,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 16),
          AfterglowPressSurface(
            borderRadius: BorderRadius.circular(999),
            pressScale: 0.95,
            onTap: onExploreTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primaryColor1,
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Explore music',
                    style: TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF140E1A),
                    ),
                  ),
                  SizedBox(width: 6),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: Color(0xFF140E1A),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _trackShelfSpacing = EdgeInsets.only(top: 22);

class _RecentlyShelf extends StatelessWidget {
  final HomeMetrics metrics;
  const _RecentlyShelf({required this.metrics});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BlocBuilder<RecentlyCubit, RecentlyCubitState>(
      builder: (context, state) {
        if (state.tracks.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: _trackShelfSpacing,
          child: HomeTrackShelf(
            label: l10n.exploreRecently,
            queueTitle: 'Recently',
            tracks: state.tracks,
            metrics: metrics,
            onLabelTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const HistoryView()),
            ),
          ),
        );
      },
    );
  }
}

class _LastFmShelf extends StatelessWidget {
  final Future<List<Track>>? future;
  final HomeMetrics metrics;
  const _LastFmShelf({required this.future, required this.metrics});

  @override
  Widget build(BuildContext context) {
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<List<Track>>(
      future: future,
      builder: (context, snapshot) {
        final tracks = snapshot.data ?? const <Track>[];
        if (tracks.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: _trackShelfSpacing,
          child: HomeTrackShelf(
            label: AppLocalizations.of(context)!.exploreLastFmPicks,
            queueTitle: 'Last.Fm Picks',
            tracks: tracks,
            metrics: metrics,
          ),
        );
      },
    );
  }
}

class CustomDiscoverBar extends StatelessWidget {
  const CustomDiscoverBar({super.key});

  @override
  Widget build(BuildContext context) {
    // Pure Afterglow Listen Now header — all Settings, Notifications, Timer,
    // and About controls live cleanly inside the dedicated Settings tab.
    return const SliverToBoxAdapter(
      child: AfterglowHeader(
        title: 'Listen Now',
        padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
      ),
    );
  }
}

class NotificationIcon extends StatelessWidget {
  const NotificationIcon({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<NotificationCubit, NotificationState, int>(
      selector: (state) => state.unread,
      builder: (context, unread) => IconButton(
        tooltip: AppLocalizations.of(context)!.notificationsTitle,
        padding: const EdgeInsets.all(12),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const NotificationView()),
        ),
        icon: badges.Badge(
          showBadge: unread > 0,
          badgeAnimation: const badges.BadgeAnimation.scale(),
          badgeContent: Text(
            unread > 9 ? '9+' : '$unread',
            style: Default_Theme.secondoryTextStyleMedium.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Default_Theme.primaryColor2,
            ),
          ),
          badgeStyle: const badges.BadgeStyle(
            badgeColor: Color(0xFFB84D6E),
            padding: EdgeInsets.all(4.5),
          ),
          position: badges.BadgePosition.topEnd(top: -6, end: -6),
          child: const Icon(
            MingCute.notification_line,
            color: Default_Theme.primaryColor1,
            size: 22,
          ),
        ),
      ),
    );
  }
}
