// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/screens/widgets/record_panel.dart';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/services/recommendations/recent_collections_store.dart';
import 'package:Bloomee/core/events/global_event_bus.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/plugins/blocs/content/content_bloc.dart';
import 'package:Bloomee/plugins/blocs/content/content_event.dart';
import 'package:Bloomee/plugins/blocs/content/content_state.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/screens/widgets/animated_list_item.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AlbumView extends StatefulWidget {
  final AlbumSummary album;
  final List<AlbumSummary> albums;
  final String pluginId;
  final String? heroTag;

  const AlbumView({
    super.key,
    required this.album,
    this.albums = const [],
    required this.pluginId,
    this.heroTag,
  });

  @override
  State<AlbumView> createState() => _AlbumViewState();
}

class _AlbumViewState extends State<AlbumView> {
  late ContentBloc _contentBloc;
  late AlbumSummary _album = widget.album;
  late final PageController _covers = PageController(
    initialPage: widget.albums
        .indexWhere((a) => a.id == _album.id)
        .clamp(0, widget.albums.length),
    viewportFraction: .76,
  );

  void _selectAlbum(int index) {
    final next = widget.albums[index];
    if (next.id == _album.id) return;
    _contentBloc.close();
    setState(() {
      _album = next;
      _isSaved = false;
      _contentBloc = ContentBloc(pluginService: ServiceLocator.pluginService);
    });
    _loadAlbum();
  }

  late final ScrollController _scrollController;
  bool _isSaved = false;

  @override
  void initState() {
    super.initState();
    _contentBloc = ContentBloc(pluginService: ServiceLocator.pluginService);
    _scrollController = ScrollController()..addListener(_onScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadAlbum();
    });
  }

  void _loadAlbum() {
    if (!context.read<PluginBloc>().state.isPluginLoaded(widget.pluginId)) {
      GlobalEventBus.instance
          .emitError(AppError.pluginNotLoaded(pluginId: widget.pluginId));
      return;
    }
    _contentBloc
        .add(LoadAlbumDetails(pluginId: widget.pluginId, albumId: _album.id));
    _checkSavedState();
  }

  @override
  void dispose() {
    _covers.dispose();
    _scrollController.dispose();
    _contentBloc.close();
    super.dispose();
  }

  String _sourceName(BuildContext context) {
    for (final plugin in context.read<PluginBloc>().state.availablePlugins) {
      if (plugin.manifest.id == widget.pluginId) return plugin.manifest.name;
    }
    return widget.pluginId;
  }

  Future<void> _checkSavedState() async {
    final id = _album.id;
    final saved = await context
        .read<LibraryItemsCubit>()
        .isRemoteSaved(_album.id, PlaylistType.album);
    if (mounted && _album.id == id) setState(() => _isSaved = saved);
  }

  Future<void> _toggleSaveState() async {
    final cubit = context.read<LibraryItemsCubit>();
    if (_isSaved) {
      await cubit.removeRemoteSaved(_album.id, PlaylistType.album);
    } else {
      await cubit.saveRemoteAlbum(
          album: _album, sourceName: _sourceName(context));
    }
    if (mounted) await _checkSavedState();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    final details = _contentBloc.state.albumDetails;
    final nextPageToken = details?.tracks.nextPageToken;
    final status = _contentBloc.state.albumDetailStatus;

    if (nextPageToken == null ||
        status == DetailStatus.loading ||
        status == DetailStatus.loadingMore) {
      return;
    }

    if (_scrollController.position.maxScrollExtent - _scrollController.offset <=
        320) {
      _contentBloc.add(LoadMoreAlbumTracks(
        pluginId: widget.pluginId,
        albumId: _album.id,
        pageToken: nextPageToken,
      ));
    }
  }

  String? _cleanText(String? raw) {
    final clean = raw?.trim();
    return (clean == null || clean.isEmpty || clean == '[]') ? null : clean;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: Default_Theme.themeColor,
      extendBodyBehindAppBar: true,
      appBar: _buildAppBar(),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildOptimizedBackground(),
          _buildScrollableContent(l10n),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      title: MediaQuery.sizeOf(context).width < 750
          ? Text(_album.artists.map((a) => a.name).join(', '),
              style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 17,
                  color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis)
          : null,
      leadingWidth: 70,
      leading: Padding(
        padding: const EdgeInsets.only(left: 16.0),
        child: Center(
          child: AfterglowIconButton(
            icon: Icons.arrow_back_rounded,
            size: 42,
            iconSize: 20,
            glassPill: true,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.pop(context),
          ),
        ),
      ),
    );
  }

  Widget _buildOptimizedBackground() {
    return Positioned.fill(
      child: RepaintBoundary(
        child: BlocSelector<ContentBloc, ContentState, String>(
          bloc: _contentBloc,
          selector: (state) {
            final summary = state.albumDetails?.summary;
            return summary?.thumbnail?.urlHigh ??
                summary?.thumbnail?.url ??
                _album.thumbnail?.urlHigh ??
                _album.thumbnail?.url ??
                '';
          },
          builder: (context, imageUrl) {
            return AmbientField(
              imageUrl: imageUrl,
              fallbackUrl: _album.thumbnail?.url,
              intensity: 1.0,
            );
          },
        ),
      ),
    );
  }

  Widget _buildScrollableContent(AppLocalizations l10n) {
    return SafeArea(
      bottom: false,
      top: false,
      child: BlocBuilder<ContentBloc, ContentState>(
        bloc: _contentBloc,
        builder: (context, state) {
          final details = state.albumDetails;
          final albumSummary = details?.summary ?? _album;
          final tracks = details?.tracks.items ?? [];
          final status = state.albumDetailStatus;

          final imageUrl = albumSummary.thumbnail?.urlHigh ??
              albumSummary.thumbnail?.url ??
              _album.thumbnail?.urlHigh ??
              _album.thumbnail?.url ??
              '';

          final albumArtists = albumSummary.artists
              .map((a) => a.name.trim())
              .where((name) => name.isNotEmpty)
              .join(', ');

          final metaParts = <String>[];
          final cleanYear = _cleanText(albumSummary.year?.toString());
          final cleanSubtitle = _cleanText(albumSummary.subtitle);

          if (cleanYear != null) metaParts.add(cleanYear);
          if (tracks.isNotEmpty) {
            metaParts.add(l10n.albumViewTrackCount(tracks.length));
          }
          if (cleanSubtitle != null) metaParts.add(cleanSubtitle);

          final mobile = MediaQuery.sizeOf(context).width < 750;
          return CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(
                      top: MediaQuery.paddingOf(context).top + 68),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return _AlbumHeaderContent(
                        isMobile: mobile,
                        covers: _covers,
                        albums: widget.albums,
                        onSelect: _selectAlbum,
                        constraints: constraints,
                        imageUrl: imageUrl,
                        fallbackUrl: albumSummary.thumbnail?.url,
                        title: albumSummary.title,
                        artists: albumArtists,
                        meta: metaParts.join(' • '),
                        pluginId: widget.pluginId,
                        albumId: albumSummary.id,
                        heroTag: widget.heroTag,
                        tracks: tracks,
                        isSaved: _isSaved,
                        url: albumSummary.url,
                        onToggleSave: _toggleSaveState,
                      );
                    },
                  ),
                ),
              ),

              // Tracklist Generation
              if ((status == DetailStatus.loaded ||
                      status == DetailStatus.loadingMore) &&
                  tracks.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.only(top: mobile ? 0 : 24, bottom: 120),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final song = tracks[index];
                        final isLast = index == tracks.length - 1;
                        return DecoratedBox(
                          decoration: mobile
                              ? const BoxDecoration(
                                  color: Color(0x2E0B090E),
                                )
                              : const BoxDecoration(),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: mobile ? 10 : 0,
                                ),
                                child: AnimatedListItem(
                                  index: index,
                                  child: SongCardWidget(
                                    index: index + 1,
                                    albumRow: mobile,
                                    trailing: mobile
                                        ? _TrackBookmark(
                                            key: ValueKey(song.id), track: song)
                                        : null,
                                    song: song,
                                    onOptionsTap: () => showMoreBottomSheet(
                                      context,
                                      song,
                                      showDelete: false,
                                      showSinglePlay: true,
                                    ),
                                    onTap: () {
                                      RecentCollectionsStore.record(
                                        RecentCollectionEntry(
                                          type: RecentCollectionType.album,
                                          id: albumSummary.id,
                                          pluginId: widget.pluginId,
                                          title: albumSummary.title,
                                          subtitle: albumArtists.isNotEmpty
                                              ? albumArtists
                                              : 'Album',
                                          imageUrl: imageUrl,
                                          fallbackUrl:
                                              albumSummary.thumbnail?.url,
                                          playedAt: DateTime.now(),
                                        ),
                                      );
                                      context
                                          .read<BloomeePlayerCubit>()
                                          .bloomeePlayer
                                          .loadPlaylist(
                                            Playlist(
                                                tracks: tracks,
                                                title: albumSummary.title),
                                            doPlay: true,
                                            idx: index,
                                          );
                                    },
                                  ),
                                ),
                              ),
                              if (mobile && !isLast)
                                const Divider(
                                  height: 1,
                                  thickness: 0.7,
                                  indent: 56,
                                  endIndent: 20,
                                  color: Color(0x18FFFFFF),
                                ),
                            ],
                          ),
                        );
                      },
                      childCount: tracks.length,
                      addRepaintBoundaries:
                          true, // Crucial to prevent jank when scrolling list
                    ),
                  ),
                )
              else if (status == DetailStatus.loaded)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                      child: SignBoardWidget(
                          message: l10n.emptyNoTracks,
                          icon: MingCute.music_2_line)),
                )
              else if (status == DetailStatus.error)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      state.error ?? l10n.albumViewLoadFailed,
                      style: TextStyle(
                              color: Default_Theme.primaryColor1
                                  .withValues(alpha: 0.5))
                          .merge(Default_Theme.secondoryTextStyle),
                    ),
                  ),
                )
              else
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                      child: CircularProgressIndicator(
                          color: Default_Theme.accentColor2)),
                ),

              if (status == DetailStatus.loadingMore)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                        child: CircularProgressIndicator(
                            color: Default_Theme.accentColor2)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AlbumHeaderContent extends StatelessWidget {
  final bool isMobile;
  final List<AlbumSummary> albums;
  final PageController covers;
  final ValueChanged<int> onSelect;
  final BoxConstraints constraints;
  final String imageUrl;
  final String? fallbackUrl;
  final String title;
  final String artists;
  final String meta;
  final String pluginId;
  final String albumId;
  final String? heroTag;
  final List<Track> tracks;
  final bool isSaved;
  final String? url;
  final VoidCallback onToggleSave;

  const _AlbumHeaderContent({
    required this.isMobile,
    required this.albums,
    required this.covers,
    required this.onSelect,
    required this.constraints,
    required this.imageUrl,
    this.fallbackUrl,
    required this.title,
    required this.artists,
    required this.meta,
    required this.pluginId,
    required this.albumId,
    this.heroTag,
    required this.tracks,
    required this.isSaved,
    this.url,
    required this.onToggleSave,
  });

  @override
  Widget build(BuildContext context) {
    if (isMobile) {
      final l10n = AppLocalizations.of(context)!;
      final size = (constraints.maxWidth * .70).clamp(0.0, 360.0);
      return Column(children: [
        if (albums.length < 2)
          _buildCover()
        else
          SizedBox(
            height: size,
            child: PageView.builder(
                controller: covers,
                onPageChanged: onSelect,
                itemCount: albums.length,
                itemBuilder: (context, index) {
                  final album = albums[index];
                  final selected = album.id == albumId;
                  return Center(
                      child: AnimatedScale(
                    duration: const Duration(milliseconds: 220),
                    scale: selected ? 1 : .84,
                    child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 220),
                        opacity: selected ? 1 : .52,
                        child: GestureDetector(
                          onTap: selected
                              ? null
                              : () => covers.animateToPage(index,
                                  duration: const Duration(milliseconds: 280),
                                  curve: Curves.easeOutCubic),
                          child: SizedBox.square(
                              dimension: size,
                              child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: LoadImageCached(
                                      imageUrl: selected
                                          ? imageUrl
                                          : album.thumbnail?.urlHigh ??
                                              album.thumbnail?.url ??
                                              '',
                                      fallbackUrl: album.thumbnail?.url,
                                      fit: BoxFit.cover))),
                        )),
                  ));
                }),
          ),
        const SizedBox(height: 26),
        Container(
            decoration: recordPanel,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Column(children: [
              const RecordHandle(),
              Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.7,
                              height: 1.1,
                              color: Colors.white)),
                      if (artists.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(artists,
                                style: const TextStyle(
                                    fontSize: 16, color: Colors.white))),
                    ])),
                const SizedBox(width: 12),
                AfterglowIconButton(
                  icon: Icons.play_arrow_rounded,
                  tooltip: l10n.playlistPlay,
                  size: 56,
                  iconSize: 32,
                  glassPill: true,
                  active: tracks.isNotEmpty,
                  color: Colors.white,
                  onPressed: tracks.isEmpty
                      ? null
                      : () {
                          RecentCollectionsStore.record(
                            RecentCollectionEntry(
                              type: RecentCollectionType.album,
                              id: albumId,
                              pluginId: pluginId,
                              title: title,
                              subtitle: artists.isNotEmpty ? artists : 'Album',
                              imageUrl: imageUrl,
                              fallbackUrl: fallbackUrl,
                              playedAt: DateTime.now(),
                            ),
                          );
                          context
                              .read<BloomeePlayerCubit>()
                              .bloomeePlayer
                              .loadPlaylist(
                                  Playlist(tracks: tracks, title: title),
                                  doPlay: true,
                                  idx: 0);
                        },
                ),
              ]),
              Row(children: [
                Expanded(
                    child: Text(meta,
                        style: const TextStyle(
                            fontSize: 13, color: Colors.white70))),
                if (url != null)
                  IconButton(
                      tooltip: l10n.tooltipOpenOriginalLink,
                      onPressed: () => launchUrl(Uri.parse(url!),
                          mode: LaunchMode.externalApplication),
                      icon: const Icon(Icons.open_in_new_rounded,
                          size: 20, color: Colors.white70)),
                IconButton(
                    tooltip: isSaved
                        ? l10n.tooltipRemoveFromLibrary
                        : l10n.tooltipSaveToLibrary,
                    onPressed: onToggleSave,
                    icon: Icon(
                      isSaved
                          ? Icons.favorite_rounded
                          : Icons.favorite_outline_rounded,
                      color: isSaved ? AppTheme.accentColor1 : Colors.white,
                    )),
              ]),
              const Divider(height: 1, color: Color(0x22FFFFFF)),
            ])),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _buildCover(),
          const SizedBox(width: 40),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildInfo(isCentered: false),
                const SizedBox(height: 24),
                _buildActions(context, isCentered: false),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCover() {
    final double widthFactor = isMobile ? 0.7 : 0.35;
    final double availableWidth = constraints.maxWidth * widthFactor;
    final double coverSize = availableWidth.clamp(
      isMobile ? 200.0 : 260.0,
      isMobile ? 260.0 : 320.0,
    );

    // Caching the massive BoxShadow to avoid GPU recalculations during list scroll
    final cover = RepaintBoundary(
      child: Container(
        width: coverSize,
        height: coverSize,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 40,
              offset: const Offset(0, 20),
            ),
            BoxShadow(
              color: Colors.white.withValues(alpha: 0.1),
              blurRadius: 1,
              offset: const Offset(0, -1),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: LoadImageCached(
            imageUrl: imageUrl,
            fallbackUrl: fallbackUrl,
            fit: BoxFit.cover,
          ),
        ),
      ),
    );

    return heroTag == null ? cover : Hero(tag: heroTag!, child: cover);
  }

  Widget _buildInfo({required bool isCentered}) {
    return Column(
      crossAxisAlignment:
          isCentered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          title,
          textAlign: isCentered ? TextAlign.center : TextAlign.left,
          style: const TextStyle(
            color: Default_Theme.primaryColor1,
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            height: 1.2,
          ).merge(Default_Theme.secondoryTextStyleMedium),
        ),
        if (artists.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            artists,
            textAlign: isCentered ? TextAlign.center : TextAlign.left,
            style: TextStyle(
              color: Default_Theme.primaryColor1.withValues(alpha: 0.8),
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ).merge(Default_Theme.secondoryTextStyleMedium),
          ),
        ],
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            meta.toUpperCase(),
            textAlign: isCentered ? TextAlign.center : TextAlign.left,
            style: TextStyle(
              color: Default_Theme.primaryColor1.withValues(alpha: 0.5),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ).merge(Default_Theme.secondoryTextStyle),
          ),
        ],
      ],
    );
  }

  Widget _buildActions(BuildContext context, {required bool isCentered}) {
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      alignment: isCentered ? WrapAlignment.center : WrapAlignment.start,
      spacing: 12,
      runSpacing: 12,
      children: [
        _PremiumPlayButton(
          isEmpty: tracks.isEmpty,
          onTap: () {
            RecentCollectionsStore.record(
              RecentCollectionEntry(
                type: RecentCollectionType.album,
                id: albumId,
                pluginId: pluginId,
                title: title,
                subtitle: artists.isNotEmpty ? artists : 'Album',
                imageUrl: imageUrl,
                fallbackUrl: fallbackUrl,
                playedAt: DateTime.now(),
              ),
            );
            context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
                  Playlist(tracks: tracks, title: title),
                  doPlay: true,
                  idx: 0,
                );
          },
        ),
        _PremiumCircularButton(
          icon:
              isSaved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          isActive: isSaved,
          tooltip: isSaved
              ? l10n.tooltipRemoveFromLibrary
              : l10n.tooltipSaveToLibrary,
          onTap: onToggleSave,
        ),
        if (url != null)
          _PremiumCircularButton(
            icon: MingCute.external_link_line,
            isActive: false,
            tooltip: l10n.tooltipOpenOriginalLink,
            onTap: () {
              SnackbarService.showMessage(l10n.snackbarOpeningAlbumPage);
              launchUrl(Uri.parse(url!), mode: LaunchMode.externalApplication);
            },
          ),
      ],
    );
  }
}

// ─── REUSABLE CONST WIDGETS ────────────────────────────────────────

class _PremiumPlayButton extends StatelessWidget {
  final bool isEmpty;
  final VoidCallback onTap;

  const _PremiumPlayButton({required this.isEmpty, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      onTap: isEmpty ? null : onTap,
      enabled: !isEmpty,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        decoration: AppTheme.glassPill(radius: 999, active: !isEmpty),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(MingCute.play_fill, size: 20, color: Colors.white),
            const SizedBox(width: 8),
            Text(
              AppLocalizations.of(context)!.chartPlay,
              style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

class _PremiumCircularButton extends StatelessWidget {
  final IconData icon;
  final bool isActive;
  final String tooltip;
  final VoidCallback onTap;

  const _PremiumCircularButton({
    required this.icon,
    required this.isActive,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowIconButton(
      icon: icon,
      tooltip: tooltip,
      size: 44,
      iconSize: 20,
      glassPill: true,
      active: isActive,
      onPressed: onTap,
    );
  }
}

class _TrackBookmark extends StatefulWidget {
  final Track track;
  const _TrackBookmark({super.key, required this.track});
  @override
  State<_TrackBookmark> createState() => _TrackBookmarkState();
}

class _TrackBookmarkState extends State<_TrackBookmark> {
  late Future<bool> liked =
      context.read<LibraryItemsCubit>().isTrackLiked(widget.track);
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return FutureBuilder<bool>(
        future: liked,
        builder: (context, snapshot) {
          final saved = snapshot.data == true;
          return IconButton(
            tooltip: saved
                ? l10n.tooltipRemoveFromLibrary
                : l10n.tooltipSaveToLibrary,
            onPressed: !snapshot.hasData
                ? null
                : () async {
                    final library = context.read<LibraryItemsCubit>();
                    await library.setTrackLiked(widget.track, !saved);
                    if (mounted) {
                      final updated = library.isTrackLiked(widget.track);
                      setState(() {
                        liked = updated;
                      });
                    }
                  },
            icon: Icon(
                saved ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded,
                size: 22,
                color: saved ? AppTheme.accentColor1 : Colors.white70),
          );
        });
  }
}
