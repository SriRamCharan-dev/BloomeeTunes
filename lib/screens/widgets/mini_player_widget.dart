import 'dart:ui';

import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/constants/route_paths.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/widgets/ambient_artwork_texture.dart';
import 'package:Bloomee/screens/widgets/media_metadata_links.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:responsive_framework/responsive_framework.dart';

class MiniPlayerWidget extends StatelessWidget {
  const MiniPlayerWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MiniPlayerCubit, MiniPlayerState>(
      builder: (context, state) {
        return AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 350),
          switchInCurve: AfterglowMotion.easeGlass,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1.5),
                end: Offset.zero,
              ).animate(CurvedAnimation(
                parent: animation,
                curve: AfterglowMotion.easeGlass,
              )),
              child: FadeTransition(
                opacity: animation,
                child: child,
              ),
            );
          },
          child: state.isVisible
              ? MiniPlayerCard(key: const ValueKey('mini_player'), state: state)
              : const SizedBox.shrink(key: ValueKey('empty')),
        );
      },
    );
  }
}

class MiniPlayerCard extends StatefulWidget {
  final MiniPlayerState state;
  const MiniPlayerCard({super.key, required this.state});

  @override
  State<MiniPlayerCard> createState() => _MiniPlayerCardState();
}

class _MiniPlayerCardState extends State<MiniPlayerCard>
    with SingleTickerProviderStateMixin {
  double _dragOffset = 0;
  double _snapStartOffset = 0;
  late final AnimationController _snapController;

  static const double _swipeThreshold = 80;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addListener(_onSnapTick);
  }

  void _onSnapTick() {
    setState(() {
      _dragOffset = lerpDouble(
        _snapStartOffset,
        0,
        AfterglowMotion.easeGlass.transform(_snapController.value),
      )!;
    });
  }

  @override
  void dispose() {
    _snapController
      ..removeListener(_onSnapTick)
      ..dispose();
    super.dispose();
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (_snapController.isAnimating) _snapController.stop();
    setState(() {
      _dragOffset += details.delta.dx * 0.85;
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    if (_dragOffset < -_swipeThreshold || velocity < -600) {
      HapticFeedback.mediumImpact();
      player.skipToNext();
    } else if (_dragOffset > _swipeThreshold || velocity > 600) {
      HapticFeedback.mediumImpact();
      player.skipToPrevious();
    }

    _snapStartOffset = _dragOffset;
    _snapController.forward(from: 0);
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if ((details.primaryVelocity ?? 0) < -200) {
      HapticFeedback.lightImpact();
      context.read<PlayerOverlayCubit>().showPlayer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.state.track!;
    final isDesktop = ResponsiveBreakpoints.of(context).isDesktop;
    final thumbUrl = song.thumbnail.urlHigh ?? song.thumbnail.url;
    final thumbFallback = song.thumbnail.urlLow ?? song.thumbnail.url;
    final cardHeight = isDesktop ? 68.0 : 72.0;
    final artSize = isDesktop ? 48.0 : 56.0;

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        context.read<PlayerOverlayCubit>().showPlayer();
      },
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onVerticalDragEnd: _onVerticalDragEnd,
      child: Transform.translate(
        offset: Offset(_dragOffset, 0),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isDesktop ? double.infinity : 520),
              child: LiquidSurface(
                key: isDesktop ? null : PlayerMorphAnchors.miniPlayerKey,
                borderRadius: BorderRadius.circular(isDesktop ? 34 : 25),
                child: SizedBox(
                  height: cardHeight,
                  child: Stack(
                    children: [
                      if (!MediaQuery.highContrastOf(context))
                        Positioned.fill(
                          child: ValueListenableBuilder<bool>(
                            valueListenable: LiquidSurface.reduceTransparency,
                            builder: (_, solid, child) =>
                                solid ? const SizedBox.shrink() : child!,
                            child: Opacity(
                              opacity: isDesktop ? 0.16 : 0.10,
                              child: RepaintBoundary(
                                child: AmbientArtworkTexture(imageUrl: thumbUrl),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: isDesktop ? 12 : 8),
                        child: Row(
                          children: [
                            _Artwork(
                              key: isDesktop ? null : PlayerMorphAnchors.miniArtKey,
                              imageUrl: thumbUrl,
                              fallbackUrl: thumbFallback,
                              size: artSize,
                              radius: isDesktop ? 10 : 16,
                            ),
                            SizedBox(width: isDesktop ? 12 : 11),
                            Expanded(
                              child: _TrackInfo(
                                song: song,
                                isPlaying: widget.state.isPlaying,
                                isDesktop: isDesktop,
                              ),
                            ),
                            if (!isDesktop)
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: Icon(
                                  Icons.keyboard_arrow_up_rounded,
                                  size: 19,
                                  color: AppTheme.primaryColor2,
                                ),
                              ),
                            if (isDesktop)
                              _ControlButton(
                                icon: FontAwesome.backward_step_solid,
                                size: 18,
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .skipToPrevious();
                                },
                              ),
                            _PlayPauseButton(state: widget.state),
                            if (isDesktop) ...[
                              _ControlButton(
                                icon: FontAwesome.forward_step_solid,
                                size: 18,
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .skipToNextDiscovery();
                                },
                              ),
                              _ControlButton(
                                icon: FontAwesome.plus_solid,
                                size: 17,
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  context
                                      .read<AddToPlaylistCubit>()
                                      .setTrack(song);
                                  context
                                      .pushNamed(RoutePaths.addToPlaylistScreen);
                                },
                              ),
                            ] else
                              AfterglowIconButton(
                                icon: Icons.skip_next_rounded,
                                iconSize: 24,
                                size: 42,
                                tooltip: 'Next track',
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .skipToNextDiscovery();
                                },
                              ),
                          ],
                        ),
                      ),
                      if (!widget.state.isCompleted) const _GlowingProgressBar(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  final String imageUrl;
  final String fallbackUrl;
  final double size;
  final double radius;

  const _Artwork({
    super.key,
    required this.imageUrl,
    required this.fallbackUrl,
    required this.size,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.9,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 0.8),
        child: LoadImageCached(
          imageUrl: imageUrl,
          fallbackUrl: fallbackUrl,
          fit: BoxFit.cover,
          width: size,
          height: size,
        ),
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  final dynamic song;
  final bool isPlaying;
  final bool isDesktop;

  const _TrackInfo({
    required this.song,
    required this.isPlaying,
    required this.isDesktop,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (isPlaying) ...[
              Icon(
                Icons.equalizer,
                color: isDesktop ? Colors.white : AppTheme.accentColor1,
                size: 16,
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                song.title,
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: isDesktop ? 14 : 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryColor1,
                  letterSpacing: isDesktop ? 0.0 : -0.3,
                  height: 1.15,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        TrackMetadataLinks(
          track: song,
          style: TextStyle(
            fontFamily: 'Unageo',
            fontWeight: FontWeight.w500,
            fontSize: isDesktop ? 12 : 13.5,
            color: AppTheme.primaryColor2,
            letterSpacing: 0.0,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final MiniPlayerState state;
  const _PlayPauseButton({required this.state});

  @override
  Widget build(BuildContext context) {
    if (state.isLoading || state.isResolving) {
      return const Padding(
        padding: EdgeInsets.all(11),
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: AppTheme.accentColor1,
          ),
        ),
      );
    }

    if (state.isCompleted) {
      return AfterglowIconButton(
        icon: FontAwesome.rotate_right_solid,
        iconSize: 18,
        size: 42,
        glassPill: true,
        onPressed: () {
          HapticFeedback.mediumImpact();
          context.read<BloomeePlayerCubit>().bloomeePlayer.rewind();
        },
      );
    }

    return AfterglowIconButton(
      icon: state.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      iconSize: 22,
      size: 42,
      glassPill: true,
      onPressed: () {
        HapticFeedback.lightImpact();
        state.isPlaying
            ? context.read<BloomeePlayerCubit>().bloomeePlayer.pause()
            : context.read<BloomeePlayerCubit>().bloomeePlayer.play();
      },
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onPressed;

  const _ControlButton({
    required this.icon,
    required this.size,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowIconButton(
      icon: icon,
      iconSize: size,
      size: 38,
      color: Colors.white.withValues(alpha: 0.88),
      onPressed: onPressed,
    );
  }
}

class _GlowingProgressBar extends StatelessWidget {
  const _GlowingProgressBar();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      height: 2,
      child: RepaintBoundary(
        child: StreamBuilder<ProgressBarStreams>(
          stream: PlayerViewActivity.isActive(context)
              ? context.read<BloomeePlayerCubit>().progressStreams
              : null,
          builder: (context, snapshot) {
            double fraction = 0;
            if (snapshot.hasData && snapshot.data!.duration != Duration.zero) {
              fraction = (snapshot.data!.position.inMilliseconds /
                      snapshot.data!.duration.inMilliseconds)
                  .clamp(0.0, 1.0);
            }
            return Transform.scale(
              alignment: Alignment.centerLeft,
              scaleX: fraction,
              child: const ColoredBox(color: AppTheme.accentColor1),
            );
          },
        ),
      ),
    );
  }
}
