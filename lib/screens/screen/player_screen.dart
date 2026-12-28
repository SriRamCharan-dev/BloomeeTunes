import 'dart:async';

import 'package:Bloomee/blocs/downloader/cubit/downloader_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/adapters/track_adapter.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/timer_view.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/screen/player_views/segments_sheet.dart';
import 'package:Bloomee/screens/widgets/artwork_ambient_background.dart';
import 'package:Bloomee/screens/widgets/desktop_player_layout.dart';
import 'package:Bloomee/screens/widgets/like_widget.dart';
import 'package:Bloomee/screens/widgets/liquid_queue_rows.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/play_pause_widget.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/source_quality_badge.dart';
import 'package:Bloomee/screens/widgets/swipe_artwork.dart';
import 'package:Bloomee/screens/widgets/up_next_panel.dart';
import 'package:Bloomee/screens/widgets/volume_slider.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AudioPlayerView extends StatefulWidget {
  const AudioPlayerView({super.key});

  @override
  State<AudioPlayerView> createState() => _AudioPlayerViewState();
}

class _AudioPlayerViewState extends State<AudioPlayerView>
    with SingleTickerProviderStateMixin {
  final UpNextPanelController _upNextPanelController = UpNextPanelController();
  bool _desktopQueueOpen = true;
  bool _mobileQueueOpen = false;
  late final AnimationController _queueBubbleController;
  double _sheetDrag = 0;
  bool _draggingSheet = false;
  late final PlayerOverlayCubit _overlayCubit;

  @override
  void initState() {
    super.initState();
    _overlayCubit = context.read<PlayerOverlayCubit>();
    _queueBubbleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 640),
      reverseDuration: const Duration(milliseconds: 520),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _overlayCubit.registerUpNextPanelCollapse(() {
          if (_mobileQueueOpen) {
            _setMobileQueueOpen(false);
            return true;
          }
          return _upNextPanelController.collapse();
        });
      }
    });
  }

  void _setMobileQueueOpen(bool open) {
    if (_mobileQueueOpen == open) return;
    setState(() => _mobileQueueOpen = open);
    if (MediaQuery.disableAnimationsOf(context)) {
      _queueBubbleController.value = open ? 1.0 : 0.0;
    } else if (open) {
      _queueBubbleController.forward();
    } else {
      _queueBubbleController.reverse();
    }
  }

  @override
  void dispose() {
    _queueBubbleController.dispose();
    _overlayCubit.unregisterUpNextPanelCollapse();
    super.dispose();
  }

  void _onHandleDragStart(DragStartDetails details) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    setState(() => _draggingSheet = true);
  }

  void _onHandleDragUpdate(DragUpdateDetails details) {
    if (!_draggingSheet) return;
    setState(() {
      _sheetDrag = (_sheetDrag + details.delta.dy * 0.82).clamp(0.0, 180.0);
    });
  }

  void _onHandleDragEnd(DragEndDetails details) {
    if (!_draggingSheet) return;
    final speed = details.primaryVelocity ?? 0;
    final shouldClose = _sheetDrag > 100 || (_sheetDrag > 30 && speed > 550);
    if (shouldClose) {
      PlayerMorphAnchors.releaseDragY = _sheetDrag;
      setState(() {
        _draggingSheet = false;
        _sheetDrag = 0;
      });
      HapticFeedback.lightImpact();
      _overlayCubit.hidePlayer();
      return;
    }
    setState(() {
      _draggingSheet = false;
      _sheetDrag = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final bloomeePlayerCubit = context.read<BloomeePlayerCubit>();
    final musicPlayer = bloomeePlayerCubit.bloomeePlayer;
    final isMobile = MediaQuery.sizeOf(context).width <= 800;

    if (isMobile) {
      return _buildMobileSheet(context, musicPlayer);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: StreamBuilder<MediaItem?>(
            stream: musicPlayer.mediaItem,
            initialData: musicPlayer.mediaItem.valueOrNull,
            builder: (context, snapshot) {
              final track = snapshot.data == null
                  ? musicPlayer.currentTrackInfo
                  : mediaItemToTrack(snapshot.data!);
              return ArtworkAmbientBackground(
                imageUrl: track.thumbnail.urlHigh ?? track.thumbnail.url,
                fallbackUrl: track.thumbnail.urlLow ?? track.thumbnail.url,
              );
            },
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            foregroundColor: Default_Theme.primaryColor1,
            centerTitle: true,
            leading: Padding(
              padding: const EdgeInsets.all(5),
              child: LiquidSurface(
                child: IconButton(
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
                  onPressed: () => context.read<PlayerOverlayCubit>().hidePlayer(),
                ),
              ),
            ),
            actions: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: LiquidSurface(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.upNextTitle,
                        onPressed: () => setState(
                            () => _desktopQueueOpen = !_desktopQueueOpen),
                        icon: const Icon(Icons.queue_music_rounded,
                            size: 22, color: Default_Theme.primaryColor1),
                      ),
                      IconButton(
                        onPressed: () {
                          final mi = musicPlayer.mediaItem.valueOrNull;
                          if (mi != null) {
                            showSegmentsSheet(
                              context,
                              trackId: mi.id,
                              trackDuration: mi.duration ?? Duration.zero,
                              onSeek: (pos) => musicPlayer.seek(pos),
                            );
                          }
                        },
                        icon: const Icon(MingCute.list_check_3_line,
                            size: 22, color: Default_Theme.primaryColor1),
                      ),
                      IconButton(
                        onPressed: () => showMoreBottomSheet(
                            context, musicPlayer.currentMedia),
                        icon: const Icon(MingCute.more_2_fill,
                            size: 25, color: Default_Theme.primaryColor1),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            title: Column(
              children: [
                Text(
                  l10n.playerEnjoyingFrom,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Default_Theme.primaryColor1,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ).merge(Default_Theme.secondoryTextStyle),
                ),
                StreamBuilder<String>(
                  stream: musicPlayer.queueTitle,
                  builder: (context, snapshot) {
                    return Text(
                      snapshot.data ?? l10n.playerUnknownQueue,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Default_Theme.primaryColor2,
                        fontSize: 12,
                      ).merge(Default_Theme.secondoryTextStyle),
                    );
                  },
                ),
              ],
            ),
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 1240;
                final queueWidth = wide
                    ? 420.0
                    : constraints.maxWidth >= 1100
                        ? 370.0
                        : 320.0;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                      wide ? 48 : 28, 8, wide ? 28 : 20, 24),
                  child: Row(
                    children: [
                      Expanded(
                        child: DesktopPlayerLayout(
                          artwork: const CoverImageVolSlider(),
                          controls: PlayerCtrlWidgets(musicPlayer: musicPlayer),
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 280),
                        curve: AfterglowMotion.easeGlass,
                        width: _desktopQueueOpen ? (wide ? 36 : 24) : 0,
                      ),
                      ClipRect(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 280),
                          curve: AfterglowMotion.easeGlass,
                          width: _desktopQueueOpen ? queueWidth : 0,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Visibility(
                                visible: _desktopQueueOpen,
                                maintainState: true,
                                child: OverflowBox(
                                  alignment: Alignment.centerRight,
                                  minWidth: queueWidth,
                                  maxWidth: queueWidth,
                                  child: UpNextPanel(
                                    peekHeight: 60,
                                    parentHeight: constraints.maxHeight - 32,
                                    isDesktopMode: true,
                                    onDesktopCollapse: () => setState(
                                        () => _desktopQueueOpen = false),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  /// Exact Afterglow Mobile Now Playing / Up Next sheet.
  Widget _buildMobileSheet(
    BuildContext context,
    BloomeeMusicPlayer musicPlayer,
  ) {
    final reduce = MediaQuery.disableAnimationsOf(context);

    return AnimatedContainer(
      duration: _draggingSheet || reduce
          ? Duration.zero
          : const Duration(milliseconds: 360),
      curve: AfterglowMotion.easeGlass,
      transform: Matrix4.translationValues(0, _sheetDrag, 0),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: StreamBuilder<MediaItem?>(
              stream: musicPlayer.mediaItem,
              initialData: musicPlayer.mediaItem.valueOrNull,
              builder: (context, snapshot) {
                final track = snapshot.data == null
                    ? musicPlayer.currentTrackInfo
                    : mediaItemToTrack(snapshot.data!);
                return ArtworkAmbientBackground(
                  imageUrl: track.thumbnail.urlHigh ?? track.thumbnail.url,
                  fallbackUrl: track.thumbnail.urlLow ?? track.thumbnail.url,
                );
              },
            ),
          ),
          Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 450),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                    child: Column(
                      children: [
                        // Header: [Down] [Handle + Title] [Queue/Note]
                        Row(
                          children: [
                            AfterglowIconButton(
                              icon: Icons.keyboard_arrow_down_rounded,
                              iconSize: 26,
                              size: 44,
                              liquidGlass: true,
                              tooltip: 'Close Now Playing',
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                _overlayCubit.hidePlayer();
                              },
                            ),
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onVerticalDragStart: _onHandleDragStart,
                                onVerticalDragUpdate: _onHandleDragUpdate,
                                onVerticalDragEnd: _onHandleDragEnd,
                                onVerticalDragCancel: () => setState(() {
                                  _draggingSheet = false;
                                  _sheetDrag = 0;
                                }),
                                child: SizedBox(
                                  height: 44,
                                  child: Center(
                                    child: AnimatedOpacity(
                                      duration: reduce
                                          ? Duration.zero
                                          : AfterglowMotion.detailArrive,
                                      opacity: _mobileQueueOpen ? 1.0 : 0.0,
                                      child: const Text(
                                        'Up Next',
                                        style: TextStyle(
                                          fontFamily: 'Unageo',
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.25,
                                          color: AppTheme.primaryColor1,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            AfterglowIconButton(
                              icon: _mobileQueueOpen
                                  ? Icons.music_note_rounded
                                  : Icons.queue_music_rounded,
                              iconSize: 21,
                              size: 44,
                              liquidGlass: true,
                              active: _mobileQueueOpen,
                              tooltip: _mobileQueueOpen
                                  ? 'Show track controls'
                                  : 'Show up next',
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                _setMobileQueueOpen(!_mobileQueueOpen);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // Body: iOS-inspired liquid bubble morph emerging from
                        // the top-right Up Next button over receding controls.
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // Track Controls view gently receding behind bubble
                              IgnorePointer(
                                ignoring: _mobileQueueOpen,
                                child: AnimatedBuilder(
                                  animation: _queueBubbleController,
                                  child: _MobileControlsBody(
                                    musicPlayer: musicPlayer,
                                  ),
                                  builder: (context, controlsChild) {
                                    final t = _queueBubbleController.value;
                                    final eased = Curves.easeInOutCubic
                                        .transform(t);
                                    final opacity = (1.0 - (eased / 0.78))
                                        .clamp(0.0, 1.0);
                                    final scale = 1.0 - 0.06 * eased;
                                    return Offstage(
                                      offstage: opacity <= 0.001,
                                      child: Opacity(
                                        opacity: opacity,
                                        child: Transform.translate(
                                          offset: Offset(0, 14.0 * eased),
                                          child: Transform.scale(
                                            scale: scale,
                                            child: controlsChild,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // Up Next Queue view blooming like a liquid bubble
                              LiquidBubbleReveal(
                                animation: _queueBubbleController,
                                origin: Alignment.topRight,
                                startDiameter: 44.0,
                                endRadius: 24.0,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.only(
                                      top: 4, bottom: 20),
                                  child: Column(
                                    children: [
                                      LiquidQueueRows(
                                        onTrackSelected: (_) =>
                                            _setMobileQueueOpen(false),
                                      ),
                                      const SizedBox(height: 18),
                                      // Quiet utility actions kept inside Up Next
                                      // so the main Now Playing screen matches
                                      // the reference screenshot cleanly.
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 6, horizontal: 8),
                                        decoration: AppTheme.panel(19),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceEvenly,
                                          children: [
                                            AfterglowIconButton(
                                              icon: Icons.lyrics_outlined,
                                              iconSize: 20,
                                              color: AppTheme.primaryColor2,
                                              tooltip: AppLocalizations.of(
                                                      context)!
                                                  .lyricsTitle,
                                              onPressed: () =>
                                                  Navigator.of(context).push(
                                                MaterialPageRoute<void>(
                                                  builder: (_) =>
                                                      const FullscreenLyricsView(),
                                                ),
                                              ),
                                            ),
                                            AfterglowIconButton(
                                              icon: MingCute.alarm_1_line,
                                              iconSize: 20,
                                              color: AppTheme.primaryColor2,
                                              tooltip: AppLocalizations.of(
                                                      context)!
                                                  .timerTitle,
                                              onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const TimerView(),
                                                ),
                                              ),
                                            ),
                                            AfterglowIconButton(
                                              icon: MingCute.settings_6_line,
                                              iconSize: 20,
                                              color: AppTheme.primaryColor2,
                                              tooltip: AppLocalizations.of(
                                                      context)!
                                                  .settingsPlayer,
                                              onPressed: () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const PlayerSettings(),
                                                ),
                                              ),
                                            ),
                                            AfterglowIconButton(
                                              icon: MingCute.more_2_fill,
                                              iconSize: 20,
                                              color: AppTheme.primaryColor2,
                                              onPressed: () =>
                                                  showMoreBottomSheet(
                                                context,
                                                musicPlayer.currentMedia,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileControlsBody extends StatefulWidget {
  final BloomeeMusicPlayer musicPlayer;
  const _MobileControlsBody({required this.musicPlayer});

  @override
  State<_MobileControlsBody> createState() => _MobileControlsBodyState();
}

class _MobileControlsBodyState extends State<_MobileControlsBody> {
  final ValueNotifier<String?> _doubleTapLikedTrackId = ValueNotifier(null);
  double? _seekDrag;
  double _volume = 0.7;
  bool _muted = false;
  Color _progressTint = AmbientPalette.eclipse.resolvedProgressTint;
  String? _tintKey;
  int _tintGen = 0;
  VoidCallback? _cancelTint;
  StreamSubscription<double>? _volSub;
  StreamSubscription<MediaItem?>? _mediaSub;

  @override
  void initState() {
    super.initState();
    _volume = widget.musicPlayer.engine.volume.clamp(0.0, 1.0);
    _volSub = widget.musicPlayer.engine.volumeStream.listen((v) {
      if (mounted) {
        setState(() {
          _volume = v.clamp(0.0, 1.0);
          if (_volume > 0) _muted = false;
        });
      }
    });
    _resolveProgressTint(widget.musicPlayer.mediaItem.valueOrNull);
    _mediaSub = widget.musicPlayer.mediaItem.listen(_resolveProgressTint);
  }

  Future<void> _resolveProgressTint(MediaItem? item) async {
    final track = item == null
        ? widget.musicPlayer.currentTrackInfo
        : mediaItemToTrack(item);
    final highUrl = track.thumbnail.urlHigh ?? track.thumbnail.url;
    final lowUrl = track.thumbnail.urlLow ?? track.thumbnail.url;
    final key = '$highUrl|$lowUrl';
    if (key == _tintKey) return;
    _tintKey = key;
    _cancelTint?.call();
    _cancelTint = null;

    if (highUrl.isEmpty && lowUrl.isEmpty) {
      final fallback = AmbientPalette.eclipse.resolvedProgressTint;
      if (mounted && _progressTint != fallback) {
        setState(() => _progressTint = fallback);
      }
      return;
    }

    final cached = AmbientPaletteCache.get(highUrl) ??
        AmbientPaletteCache.get(lowUrl);
    if (cached != null) {
      final next = cached.resolvedProgressTint;
      if (mounted && _progressTint != next) {
        setState(() => _progressTint = next);
      }
      return;
    }

    final gen = ++_tintGen;
    final palette = await AmbientPaletteCache.resolve(
      highUrl,
      fallbackUrl: lowUrl,
      onCancelReady: (cancel) {
        if (gen == _tintGen) _cancelTint = cancel;
      },
    );
    if (!mounted || gen != _tintGen) return;
    _cancelTint = null;
    final next = palette.resolvedProgressTint;
    if (_progressTint != next) {
      setState(() => _progressTint = next);
    }
  }

  @override
  void dispose() {
    _tintGen++;
    _cancelTint?.call();
    _cancelTint = null;
    _mediaSub?.cancel();
    _doubleTapLikedTrackId.dispose();
    _volSub?.cancel();
    super.dispose();
  }

  void _openLyricsSheet(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration:
            reduce ? Duration.zero : const Duration(milliseconds: 420),
        reverseTransitionDuration:
            reduce ? Duration.zero : const Duration(milliseconds: 340),
        pageBuilder: (_, __, ___) => const FullscreenLyricsView(),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: AfterglowMotion.easeGlass,
            reverseCurve: AfterglowMotion.sheetClose,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.14),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  void _likeFromDoubleTap(BuildContext context) {
    final player = widget.musicPlayer;
    final mi = player.mediaItem.valueOrNull;
    if (mi == null) return;
    final l10n = AppLocalizations.of(context)!;
    try {
      context
          .read<LibraryItemsCubit>()
          .setTrackLiked(mediaItemToTrack(mi), true);
      _doubleTapLikedTrackId.value =
          '${mi.id}:${DateTime.now().microsecondsSinceEpoch}';
      SnackbarService.showMessage(l10n.playerLiked(mi.title));
    } catch (_) {}
  }

  void _setVolume(double v) {
    setState(() {
      _volume = v.clamp(0.0, 1.0);
      _muted = _volume == 0;
    });
    widget.musicPlayer.engine.setVolume(_volume);
  }

  void _toggleMute() {
    if (_muted || _volume == 0) {
      _setVolume(_volume == 0 ? 0.64 : _volume);
      setState(() => _muted = false);
      widget.musicPlayer.engine.setVolume(_volume == 0 ? 0.64 : _volume);
    } else {
      setState(() => _muted = true);
      widget.musicPlayer.engine.setVolume(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.musicPlayer;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxArt = (constraints.maxHeight * 0.48).clamp(200.0, 360.0);
        final artSize = constraints.maxWidth.clamp(200.0, maxArt);

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // SwipeArtwork centered cover matching the screenshot
                StreamBuilder<MediaItem?>(
                  stream: player.mediaItem,
                  initialData: player.mediaItem.valueOrNull,
                  builder: (context, _) {
                    final queue = player.queueTracks;
                    final idx = player.currentQueueIndex;
                    final track = player.currentTrackInfo;
                    final highUrl =
                        track.thumbnail.urlHigh ?? track.thumbnail.url;
                    final lowUrl =
                        track.thumbnail.urlLow ?? track.thumbnail.url;
                    String? prevUrl;
                    String? nextUrl;
                    if (queue.length > 1 && idx >= 0) {
                      final prevTrack =
                          queue[(idx - 1 + queue.length) % queue.length];
                      final nextTrack = queue[(idx + 1) % queue.length];
                      prevUrl =
                          prevTrack.thumbnail.urlHigh ?? prevTrack.thumbnail.url;
                      nextUrl =
                          nextTrack.thumbnail.urlHigh ?? nextTrack.thumbnail.url;
                    }
                    return SizedBox(
                      width: artSize,
                      height: artSize,
                      child: SwipeArtwork(
                        currentUrl: highUrl,
                        currentFallback: lowUrl,
                        previousUrl: prevUrl,
                        nextUrl: nextUrl,
                        onNext: player.skipToNextDiscovery,
                        onPrevious: player.skipToPrevious,
                        onDoubleTap: () => _likeFromDoubleTap(context),
                        onSwipeUp: () => _openLyricsSheet(context),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
                const Text(
                  'Swipe cover · Double-tap to like · Swipe up for lyrics',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Gilroy',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.primaryColor2,
                  ),
                ),
                const SizedBox(height: 24),
                // Track Title + Artist + liquid-glass Heart button
                Row(
                  children: [
                    Expanded(
                      child: StreamBuilder<MediaItem?>(
                        stream: player.mediaItem,
                        initialData: player.mediaItem.valueOrNull,
                        builder: (context, _) {
                          final current = player.currentTrackInfo;
                          return AnimatedSwitcher(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : AfterglowMotion.detailArrive,
                            child: Column(
                              key: ValueKey(current.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  current.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'Unageo',
                                    fontSize: 32,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -1.25,
                                    height: 1.1,
                                    color: AppTheme.primaryColor1,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                TrackMetadataLinks(
                                  track: current,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'Gilroy',
                                    fontSize: 17,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.primaryColor2,
                                  ),
                                ),
                                const SourceQualityBadge(
                                  padding: EdgeInsets.only(top: 6),
                                  compact: true,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    LiquidSurface(
                      lensRim: false,
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: _LikeButton(
                            externalLikeSignal: _doubleTapLikedTrackId,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Sleek Afterglow Range seek bar + tabular timestamps
                StreamBuilder<ProgressBarStreams>(
                  stream: PlayerViewActivity.isActive(context)
                      ? context.read<BloomeePlayerCubit>().progressStreams
                      : null,
                  builder: (context, snap) {
                    final total = snap.data?.duration ?? Duration.zero;
                    final pos = snap.data?.position ?? Duration.zero;
                    final maxMs = total.inMilliseconds > 0
                        ? total.inMilliseconds.toDouble()
                        : 1.0;
                    final currentMs =
                        (_seekDrag ?? pos.inMilliseconds.toDouble())
                            .clamp(0.0, maxMs);
                    final shownPos =
                        Duration(milliseconds: currentMs.round());
                    return Column(
                      children: [
                        TweenAnimationBuilder<Color?>(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 650),
                          curve: Curves.easeInOut,
                          tween: ColorTween(end: _progressTint),
                          builder: (context, tint, _) {
                            return AfterglowRange(
                              semanticLabel: 'Playback position',
                              value: currentMs,
                              max: maxMs,
                              activeTrackColor: tint ?? _progressTint,
                              expandThumbOnDrag: true,
                              showOverlay: false,
                              onChanged: (v) => setState(() => _seekDrag = v),
                              onChangeEnd: (v) {
                                setState(() => _seekDrag = null);
                                player.seek(Duration(milliseconds: v.round()));
                              },
                            );
                          },
                        ),
                        Transform.translate(
                          offset: const Offset(0, -6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  afterglowClock(shownPos),
                                  style: TextStyle(
                                    fontFamily: 'Gilroy',
                                    fontSize: 13.5,
                                    fontWeight: _seekDrag != null
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                    color: _seekDrag != null
                                        ? Colors.white
                                        : AppTheme.primaryColor2,
                                  ),
                                ),
                                Text(
                                  afterglowClock(total),
                                  style: const TextStyle(
                                    fontFamily: 'Gilroy',
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                    color: AppTheme.primaryColor2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                // 5-control transport: Shuffle | Prev | 64x64 glass-pill Play | Next | Repeat
                Row(
                  children: [
                    const Expanded(child: Center(child: _ShuffleControl())),
                    Expanded(
                      child: Center(
                        child: AfterglowIconButton(
                          icon: Icons.skip_previous_rounded,
                          iconSize: 32,
                          size: 48,
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            player.skipToPrevious();
                          },
                        ),
                      ),
                    ),
                    const Expanded(
                      flex: 1,
                      child: Center(child: _PlayPauseButton()),
                    ),
                    Expanded(
                      child: Center(
                        child: AfterglowIconButton(
                          icon: Icons.skip_next_rounded,
                          iconSize: 32,
                          size: 48,
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            player.skipToNextDiscovery();
                          },
                        ),
                      ),
                    ),
                    const Expanded(child: Center(child: _LoopControl())),
                  ],
                ),
                const SizedBox(height: 14),
                // Live Volume slider row
                Row(
                  children: [
                    AfterglowIconButton(
                      icon: _muted || _volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      iconSize: 20,
                      size: 40,
                      color: AppTheme.mutedColor,
                      onPressed: _toggleMute,
                    ),
                    Expanded(
                      child: AfterglowRange(
                        semanticLabel: 'Volume',
                        value: _muted ? 0 : _volume,
                        max: 1.0,
                        onChanged: _setVolume,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

class CoverImageVolSlider extends StatelessWidget {
  final bool fullBleed;
  const CoverImageVolSlider({super.key, this.fullBleed = false});

  @override
  Widget build(BuildContext context) {
    final bloomeePlayerCubit = context.read<BloomeePlayerCubit>();

    return VolumeDragController(
      child: StreamBuilder<MediaItem?>(
        stream: bloomeePlayerCubit.bloomeePlayer.mediaItem,
        builder: (context, snapshot) {
          final currentTrack =
              bloomeePlayerCubit.bloomeePlayer.currentTrackInfo;
          final highResUrl =
              currentTrack.thumbnail.urlHigh ?? currentTrack.thumbnail.url;
          final lowResUrl =
              currentTrack.thumbnail.urlLow ?? currentTrack.thumbnail.url;

          if (fullBleed) {
            return SizedBox.expand(
              child: LoadImageCached(
                imageUrl: highResUrl,
                fallbackUrl: lowResUrl,
                fit: BoxFit.cover,
              ),
            );
          }
          return SizedBox.expand(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1.0,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(27),
                  child: LoadImageCached(
                    imageUrl: highResUrl,
                    fallbackUrl: lowResUrl,
                    fit: BoxFit.contain,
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

class PlayerCtrlWidgets extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  const PlayerCtrlWidgets({super.key, required this.musicPlayer});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _SongInfoRow(),
        const SizedBox(height: 15),
        const PlayerProgressBar(),
        const SizedBox(height: 25),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: _PlayerControlsRow(musicPlayer: musicPlayer),
        ),
      ],
    );
  }
}

class _SongInfoRow extends StatelessWidget {
  const _SongInfoRow();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return Row(
      children: [
        Expanded(
          child: StreamBuilder<MediaItem?>(
            stream: player.mediaItem,
            builder: (context, snapshot) {
              final currentTrack = player.currentTrackInfo;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    currentTrack.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Default_Theme.secondoryTextStyle.merge(const TextStyle(
                      fontSize: 22,
                      letterSpacing: -0.6,
                      fontWeight: FontWeight.w700,
                      color: Default_Theme.primaryColor1,
                    )),
                  ),
                  const SizedBox(height: 4),
                  TrackMetadataLinks(
                    track: currentTrack,
                    showAlbum: currentTrack.album != null,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Default_Theme.secondoryTextStyle.merge(const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: Default_Theme.primaryColor2,
                    )),
                  ),
                  const SourceQualityBadge(
                    padding: EdgeInsets.only(top: 6),
                    compact: true,
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        const _DownloadButton(),
        const _LikeButton(),
      ],
    );
  }
}

class _DownloadButton extends StatefulWidget {
  const _DownloadButton();

  @override
  State<_DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<_DownloadButton> {
  String? _lastTrackId;
  bool _isDownloaded = false;
  StreamSubscription? _mediaSub;

  @override
  void initState() {
    super.initState();
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    _lastTrackId = player.mediaItem.valueOrNull?.id;
    _mediaSub = player.mediaItem.listen((mi) {
      if (mi?.id != _lastTrackId) {
        _lastTrackId = mi?.id;
        _queryDownloadState(mi);
      }
    });
    _queryDownloadState(player.mediaItem.valueOrNull);
  }

  Future<void> _queryDownloadState(MediaItem? mi) async {
    if (mi == null) {
      if (mounted) setState(() => _isDownloaded = false);
      return;
    }
    try {
      final info = await context
          .read<DownloaderCubit>()
          .getDownloadInfo(mediaItemToTrack(mi));
      if (mounted && _lastTrackId == mi.id) {
        setState(() => _isDownloaded = info != null);
      }
    } catch (_) {
      if (mounted && _lastTrackId == mi.id) {
        setState(() => _isDownloaded = false);
      }
    }
  }

  @override
  void dispose() {
    _mediaSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isDownloaded) return const SizedBox.shrink();
    return Tooltip(
      message: AppLocalizations.of(context)!.tooltipAvailableOffline,
      child: IconButton(
        iconSize: 25,
        icon: Icon(
          Icons.offline_pin_rounded,
          color: Default_Theme.primaryColor1.withValues(alpha: 0.5),
        ),
        onPressed: () {},
      ),
    );
  }
}

class _LikeButton extends StatefulWidget {
  final ValueNotifier<String?>? externalLikeSignal;
  const _LikeButton({this.externalLikeSignal});

  @override
  State<_LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<_LikeButton> {
  String? _lastTrackId;
  bool _isLiked = false;
  StreamSubscription? _mediaSub;

  @override
  void initState() {
    super.initState();
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    _lastTrackId = player.mediaItem.valueOrNull?.id;
    _mediaSub = player.mediaItem.listen((mi) {
      if (mi?.id != _lastTrackId) {
        _lastTrackId = mi?.id;
        _queryLikedState(mi);
      }
    });
    widget.externalLikeSignal?.addListener(_onExternalLike);
    _queryLikedState(player.mediaItem.valueOrNull);
  }

  void _onExternalLike() {
    if (mounted) setState(() => _isLiked = true);
  }

  Future<void> _queryLikedState(MediaItem? mi) async {
    if (mi == null) {
      if (mounted) setState(() => _isLiked = false);
      return;
    }
    try {
      final liked = await context
          .read<LibraryItemsCubit>()
          .isTrackLiked(mediaItemToTrack(mi));
      if (mounted && _lastTrackId == mi.id) {
        setState(() => _isLiked = liked);
      }
    } catch (_) {
      if (mounted && _lastTrackId == mi.id) {
        setState(() => _isLiked = false);
      }
    }
  }

  @override
  void dispose() {
    widget.externalLikeSignal?.removeListener(_onExternalLike);
    _mediaSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final l10n = AppLocalizations.of(context)!;

    return StreamBuilder<bool>(
      stream: player.engine.playingStream,
      builder: (context, playingSnapshot) {
        final isPlaying = playingSnapshot.data ?? false;
        final currentMedia = player.mediaItem.valueOrNull;
        if (currentMedia == null) return const SizedBox.shrink();

        return LikeBtnWidget(
          isPlaying: isPlaying,
          isLiked: _isLiked,
          iconSize: 22,
          onLiked: () {
            context
                .read<LibraryItemsCubit>()
                .setTrackLiked(mediaItemToTrack(currentMedia), true);
            setState(() => _isLiked = true);
            SnackbarService.showMessage(l10n.playerLiked(currentMedia.title));
          },
          onDisliked: () {
            context
                .read<LibraryItemsCubit>()
                .setTrackLiked(mediaItemToTrack(currentMedia), false);
            setState(() => _isLiked = false);
            SnackbarService.showMessage(l10n.playerUnliked(currentMedia.title));
          },
        );
      },
    );
  }
}

class _PlayerControlsRow extends StatelessWidget {
  final BloomeeMusicPlayer musicPlayer;
  const _PlayerControlsRow({required this.musicPlayer});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: 70,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          const _ShuffleControl(),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 218),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Expanded(
                    child: IconButton(
                      onPressed: musicPlayer.skipToPrevious,
                      icon: const Icon(Icons.skip_previous_rounded,
                          size: 36, color: Colors.white),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 2),
                    child: _PlayPauseButton(),
                  ),
                  Expanded(
                    child: IconButton(
                      onPressed: musicPlayer.skipToNext,
                      icon: const Icon(Icons.skip_next_rounded,
                          size: 36, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const _LoopControl(),
        ]),
      ),
      SizedBox(
        height: 40,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          IconButton(
            tooltip: l10n.timerTitle,
            icon: const Icon(MingCute.alarm_1_line, size: 22),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TimerView()),
            ),
          ),
          IconButton(
            tooltip: l10n.lyricsTitle,
            icon: const Icon(Icons.lyrics_outlined, size: 22),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const FullscreenLyricsView(),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.settingsPlayer,
            icon: const Icon(MingCute.settings_6_line, size: 22),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PlayerSettings()),
            ),
          ),
          const _ExternalLinkControl(),
        ]),
      ),
    ]);
  }
}

class _LoopControl extends StatelessWidget {
  const _LoopControl();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LoopMode>(
      stream: context.read<BloomeePlayerCubit>().bloomeePlayer.loopMode,
      builder: (context, snapshot) {
        final loopMode = snapshot.data ?? LoopMode.off;
        final l10n = AppLocalizations.of(context)!;
        final active = loopMode != LoopMode.off;
        return PopupMenuButton<int>(
          itemBuilder: (_) => [
            PopupMenuItem(value: 0, child: Text(l10n.playerLoopOff)),
            PopupMenuItem(value: 1, child: Text(l10n.playerLoopOne)),
            PopupMenuItem(value: 2, child: Text(l10n.playerLoopAll)),
          ],
          child: SizedBox(
            width: 44,
            height: 44,
            child: DecoratedBox(
              decoration: active
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.08),
                    )
                  : const BoxDecoration(),
              child: Center(
                child: Icon(
                  loopMode == LoopMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  color: active
                      ? AppTheme.accentColor1
                      : AppTheme.primaryColor1,
                  size: 21,
                ),
              ),
            ),
          ),
          onSelected: (value) {
            final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
            if (value == 0) player.setLoopMode(LoopMode.off);
            if (value == 1) player.setLoopMode(LoopMode.one);
            if (value == 2) player.setLoopMode(LoopMode.all);
          },
        );
      },
    );
  }
}

class _ShuffleControl extends StatelessWidget {
  const _ShuffleControl();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder<bool>(
      stream: player.shuffleMode,
      builder: (context, snapshot) {
        final isShuffle = snapshot.data ?? false;
        return AfterglowIconButton(
          icon: Icons.shuffle_rounded,
          iconSize: 21,
          size: 44,
          active: isShuffle,
          onPressed: () {
            HapticFeedback.selectionClick();
            player.shuffle(!isShuffle);
          },
        );
      },
    );
  }
}

class _ExternalLinkControl extends StatelessWidget {
  const _ExternalLinkControl();

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return IconButton(
      icon: const Icon(MingCute.external_link_line,
          color: Default_Theme.primaryColor1, size: 24),
      onPressed: () async {
        final url = player.currentTrackInfo.url;
        if (url != null) {
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        } else {
          SnackbarService.showMessage(
              AppLocalizations.of(context)!.snackbarCouldNotOpenLink);
        }
      },
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton();

  @override
  Widget build(BuildContext context) {
    final musicPlayer = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
      builder: (context, state) {
        Widget child;

        if (state.isLoading || state.isResolving) {
          child = const CircularProgressIndicator(
              strokeWidth: 2.5, color: Default_Theme.primaryColor1);
        } else if (state.isCompleted) {
          child = const Icon(FontAwesome.rotate_right_solid,
              color: Default_Theme.primaryColor1, size: 26);
        } else if (state.hasError) {
          child = const Icon(MingCute.warning_line,
              color: Default_Theme.primaryColor1, size: 28);
        } else if (state.isVisible) {
          return PlayPauseButton(
            size: 64,
            silver: true,
            onPause: musicPlayer.pause,
            onPlay: musicPlayer.play,
            isPlaying: state.isPlaying,
          );
        } else {
          child = const SizedBox();
        }

        return GestureDetector(
          onTap: () {
            if (state.isCompleted) {
              musicPlayer.seek(Duration.zero);
              musicPlayer.play();
            } else if (state.hasError) {
              musicPlayer.play();
            }
          },
          child: Container(
            width: 64,
            height: 64,
            decoration: AppTheme.glassPill(radius: 999, active: state.isPlaying),
            child: Center(child: SizedBox(width: 28, height: 28, child: child)),
          ),
        );
      },
    );
  }
}
