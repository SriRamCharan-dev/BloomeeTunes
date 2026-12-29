import 'dart:async';

import 'package:Bloomee/blocs/dna/listening_dna_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_cards.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_share_card.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Full-screen Spotify Wrapped–style story deck featuring 7 indicated Liquid
/// Glass cards, recording-reactive ambient drift, live cubit synchronization,
/// range pills (`7D / 30D / Year / All Time`), tap-edge navigation, optional
/// auto-advance, and high-DPI PNG share export.
class WrappedStoryScreen extends StatefulWidget {
  static const int cardCount = 7;

  const WrappedStoryScreen({super.key});

  /// Launches [WrappedStoryScreen] with a `LiquidBubbleReveal` morph originating
  /// from [origin] (defaults to center).
  static Future<void> open(
    BuildContext context, {
    required ListeningDnaCubit cubit,
    Alignment origin = Alignment.center,
  }) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: const Color(0xCC06040A),
        transitionDuration:
            reduce ? Duration.zero : const Duration(milliseconds: 520),
        reverseTransitionDuration:
            reduce ? Duration.zero : const Duration(milliseconds: 360),
        pageBuilder: (_, __, ___) => BlocProvider<ListeningDnaCubit>.value(
          value: cubit,
          child: const WrappedStoryScreen(),
        ),
        transitionsBuilder: (_, animation, __, child) {
          if (reduce) return child;
          return LiquidBubbleReveal(
            animation: animation,
            origin: origin,
            startDiameter: 64,
            endRadius: 0,
            child: child,
          );
        },
      ),
    );
  }

  @override
  State<WrappedStoryScreen> createState() => _WrappedStoryScreenState();
}

class _WrappedStoryScreenState extends State<WrappedStoryScreen>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController();
  final GlobalKey _posterKey = GlobalKey();

  late final AnimationController _autoAdvance = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && _autoPlay && !_holding) {
        _goNext();
      }
    });

  int _activeIndex = 0;
  double _pageValue = 0;
  bool _autoPlay = false;
  bool _holding = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _pageController.addListener(() {
      if (!mounted) return;
      final next = _pageController.page ?? _activeIndex.toDouble();
      setState(() => _pageValue = next);
    });
  }

  @override
  void dispose() {
    _autoAdvance.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _toggleAutoPlay() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    setState(() => _autoPlay = !_autoPlay);
    if (_autoPlay) {
      _autoAdvance.forward(from: 0);
    } else {
      _autoAdvance.stop();
    }
  }

  void _goTo(int index) {
    final target = index.clamp(0, WrappedStoryScreen.cardCount - 1);
    _pageController.animateToPage(
      target,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: AfterglowMotion.easeGlass,
    );
  }

  void _goNext() {
    if (_activeIndex < WrappedStoryScreen.cardCount - 1) {
      _goTo(_activeIndex + 1);
    } else if (_autoPlay) {
      setState(() => _autoPlay = false);
      _autoAdvance.stop();
    }
  }

  void _goPrev() {
    if (_activeIndex > 0) _goTo(_activeIndex - 1);
  }

  Future<void> _share(ListeningDna dna) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await shareWrappedPoster(boundaryKey: _posterKey, dna: dna);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RecordingReactiveScope(
      child: Builder(
        builder: (context) {
          final reactive = RecordingReactiveScope.of(context);
          final palette = reactive.palette;

          return BlocBuilder<ListeningDnaCubit, ListeningDnaState>(
            builder: (context, state) {
              final dna = state.dna;

              return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFF09070D)),
                  const AmbientField(followPlayer: true, intensity: 1.0),
                  IgnorePointer(
                    child: LiquidCausticBackdrop(
                      palette: palette,
                      isPlaying: reactive.isPlaying,
                    ),
                  ),
                  if (dna != null)
                    Positioned(
                      left: -2000,
                      top: -2000,
                      child: RepaintBoundary(
                        key: _posterKey,
                        child: WrappedSharePoster(dna: dna, palette: palette),
                      ),
                    ),
                  Scaffold(
                    backgroundColor: Colors.transparent,
                    body: SafeArea(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                            child: AnimatedBuilder(
                              animation: _autoAdvance,
                              builder: (_, __) => LiquidProgressPillBar(
                                count: WrappedStoryScreen.cardCount,
                                activeIndex: _activeIndex,
                                activeProgress: _autoPlay
                                    ? _autoAdvance.value
                                    : 1.0,
                                palette: palette,
                                onTapSegment: _goTo,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 12, 8),
                            child: Row(
                              children: [
                                LiveSyncBadge(
                                  isDemo: dna?.isDemo ?? false,
                                  isRefreshing: state.isRefreshing,
                                  isPlaying: reactive.isPlaying,
                                  palette: palette,
                                ),
                                const Spacer(),
                                AfterglowIconButton(
                                  icon: _autoPlay
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  tooltip: _autoPlay
                                      ? 'Pause auto-advance'
                                      : 'Auto-advance cards',
                                  glassPill: true,
                                  size: 38,
                                  iconSize: 18,
                                  onPressed: _toggleAutoPlay,
                                ),
                                const SizedBox(width: 8),
                                AfterglowIconButton(
                                  icon: Icons.close_rounded,
                                  tooltip: 'Close Wrapped',
                                  glassPill: true,
                                  size: 38,
                                  iconSize: 19,
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            height: 36,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: DnaTimeRange.values.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (context, idx) {
                                final r = DnaTimeRange.values[idx];
                                final active = r == state.range;
                                return AfterglowPressSurface(
                                  key: ValueKey('wrapped_range_${r.name}'),
                                  borderRadius: BorderRadius.circular(999),
                                  pressScale: 0.94,
                                  onTap: () => context
                                      .read<ListeningDnaCubit>()
                                      .setRange(r),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      color: active
                                          ? palette.accent.withValues(alpha: 0.24)
                                          : Colors.white.withValues(alpha: 0.06),
                                      border: Border.all(
                                        color: active
                                            ? palette.accent
                                                .withValues(alpha: 0.72)
                                            : Colors.white
                                                .withValues(alpha: 0.14),
                                        width: 0.9,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        r.pillLabel,
                                        style: TextStyle(
                                          fontFamily: 'Unageo',
                                          fontSize: 12,
                                          fontWeight: active
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          color: active
                                              ? AppTheme.primaryColor1
                                              : Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 10),
                          Expanded(
                            child: state.error != null && dna == null
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            state.error!,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              color: AppTheme.primaryColor1,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          TextButton(
                                            onPressed: () => context
                                                .read<ListeningDnaCubit>()
                                                .refresh(),
                                            child: const Text('Retry'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : dna == null
                                    ? const Center(
                                        child: CircularProgressIndicator(
                                          color: AppTheme.accentColor1,
                                        ),
                                      )
                                    : GestureDetector(
                                        onLongPressStart: (_) {
                                          _holding = true;
                                          _autoAdvance.stop();
                                        },
                                        onLongPressEnd: (_) {
                                          _holding = false;
                                          if (_autoPlay) {
                                            _autoAdvance.forward();
                                          }
                                        },
                                        onTapUp: (details) {
                                          final w =
                                              MediaQuery.sizeOf(context).width;
                                          if (details.globalPosition.dx <
                                              w * 0.22) {
                                            _goPrev();
                                          } else if (details.globalPosition.dx >
                                              w * 0.78) {
                                            _goNext();
                                          }
                                        },
                                        child: PageView.builder(
                                          controller: _pageController,
                                          physics:
                                              const BouncingScrollPhysics(),
                                          itemCount:
                                              WrappedStoryScreen.cardCount,
                                          onPageChanged: (index) {
                                            setState(() => _activeIndex = index);
                                            if (_autoPlay) {
                                              _autoAdvance.forward(from: 0);
                                            }
                                          },
                                          itemBuilder: (context, index) {
                                            final offset = index - _pageValue;
                                            final settledActive =
                                                index == _activeIndex &&
                                                    offset.abs() < 0.08;
                                            return Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                16,
                                                4,
                                                16,
                                                10,
                                              ),
                                              child: LiquidCardTransition(
                                                pageOffset: offset,
                                                palette: palette,
                                                child: WrappedGlassCardShell(
                                                  useLiveShader: settledActive,
                                                  palette: palette,
                                                  child: _buildCard(
                                                    index: index,
                                                    dna: dna,
                                                    range: state.range,
                                                    palette: palette,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                          ),
                          if (reactive.currentItem != null)
                            _LiveRecordingBar(
                              reactive: reactive,
                            ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildCard({
    required int index,
    required ListeningDna dna,
    required DnaTimeRange range,
    required WrappedPalette palette,
  }) =>
      switch (index) {
        0 => WrappedHeroCard(
            dna: dna,
            palette: palette,
            rangeLabel: range.fullLabel,
          ),
        1 => WrappedTimeCard(dna: dna, palette: palette),
        2 => WrappedMoodCard(dna: dna, palette: palette),
        3 => WrappedArtistsCard(dna: dna, palette: palette),
        4 => WrappedTracksCard(dna: dna, palette: palette),
        5 => WrappedPaletteCard(dna: dna, palette: palette),
        _ => WrappedStreaksShareCard(
            dna: dna,
            palette: palette,
            sharing: _sharing,
            onShare: () => _share(dna),
          ),
      };
}

class _LiveRecordingBar extends StatelessWidget {
  final RecordingReactiveData reactive;
  const _LiveRecordingBar({required this.reactive});

  @override
  Widget build(BuildContext context) {
    final item = reactive.currentItem!;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: AppTheme.glassPill(radius: 18).copyWith(
        border: Border.all(
          color: reactive.palette.accent.withValues(alpha: 0.35),
          width: 0.9,
        ),
      ),
      child: Row(
        children: [
          AfterglowArtworkBox(
            imageUrl: reactive.artworkUrl,
            width: 34,
            height: 34,
            radius: 9,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryColor1,
                  ),
                ),
                Text(
                  item.artist ?? 'Playing now',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Gilroy',
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.64),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {
              try {
                final player =
                    context.read<BloomeePlayerCubit>().bloomeePlayer;
                if (reactive.isPlaying) {
                  unawaited(player.pause());
                } else {
                  unawaited(player.play());
                }
              } catch (_) {}
            },
            icon: Icon(
              reactive.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              color: reactive.palette.accent,
              size: 22,
            ),
          ),
        ],
      ),
    );
  }
}
