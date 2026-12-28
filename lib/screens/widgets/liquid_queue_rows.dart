import 'dart:ui' as ui;

import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/widgets/like_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/source_quality_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Exact Afterglow `QueueRows` for mobile Up Next:
/// - `Now playing` glass-pill banner at top
/// - `"Drag the handles to reorder. The top track plays next."`
/// - Liquid drag-to-reorder with `liquid-glass` + `lens-rim` + rose ring +
///   radial pink sheen while lifted, smooth sibling glide, and 450ms settle
///   shimmer controlled by [AfterglowPrefs.liquidQueueAnimations].
class LiquidQueueRows extends StatefulWidget {
  final ValueChanged<int>? onTrackSelected;

  const LiquidQueueRows({super.key, this.onTrackSelected});

  @override
  State<LiquidQueueRows> createState() => _LiquidQueueRowsState();
}

class _LiquidQueueRowsState extends State<LiquidQueueRows> {
  final Map<String, bool> _likedCache = {};

  Future<bool> _isLiked(Track track) async {
    final cached = _likedCache[track.id];
    if (cached != null) return cached;
    try {
      final liked =
          await context.read<LibraryItemsCubit>().isTrackLiked(track);
      if (mounted) {
        setState(() => _likedCache[track.id] = liked);
      }
      return liked;
    } catch (_) {
      return false;
    }
  }

  void _toggleLike(Track track) async {
    final prev = _likedCache[track.id] ?? false;
    setState(() => _likedCache[track.id] = !prev);
    try {
      await context.read<LibraryItemsCubit>().setTrackLiked(track, !prev);
      SnackbarService.showMessage(
        !prev ? 'Added ${track.title} to favorites' : 'Removed ${track.title}',
      );
    } catch (_) {
      if (mounted) setState(() => _likedCache[track.id] = prev);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    return StreamBuilder(
      stream: player.queue,
      builder: (context, _) {
        final tracks = player.queueTracks;
        final currentIndex = player.currentQueueIndex;
        if (tracks.isEmpty) {
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(19),
              border: Border.all(color: const Color(0x1AFFFFFF)),
              color: const Color(0x06FFFFFF),
            ),
            child: const Text(
              'Queue is empty. Play a track to get started.',
              style: TextStyle(color: AppTheme.mutedColor, fontSize: 14),
            ),
          );
        }

        final currentTrack = (currentIndex >= 0 && currentIndex < tracks.length)
            ? tracks[currentIndex]
            : tracks.first;
        // Build upcoming indices starting right after the currently playing track
        final upcomingIndices = <int>[];
        for (var i = currentIndex + 1; i < tracks.length; i++) {
          upcomingIndices.add(i);
        }

        return ValueListenableBuilder<bool>(
          valueListenable: AfterglowPrefs.liquidQueueAnimations,
          builder: (context, animateReorder, _) {
            final liquidMotion =
                animateReorder && !MediaQuery.disableAnimationsOf(context);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Active `Now playing` glass-pill banner
                Container(
                  margin: const EdgeInsets.only(bottom: 18),
                  padding: const EdgeInsets.all(10),
                  decoration: AppTheme.glassPill(radius: 20, active: true),
                  child: Row(
                    children: [
                      AfterglowArtworkBox(
                        imageUrl: currentTrack.thumbnail.urlLow ??
                            currentTrack.thumbnail.url,
                        fallbackUrl: currentTrack.thumbnail.url,
                        width: 48,
                        height: 48,
                        radius: 12,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'NOW PLAYING',
                              style: TextStyle(
                                fontFamily: 'Unageo',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.9,
                                color: AppTheme.accentColor1,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              currentTrack.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Unageo',
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryColor1,
                              ),
                            ),
                            const SourceQualityBadge(
                              padding: EdgeInsets.only(top: 4),
                              compact: true,
                            ),
                          ],
                        ),
                      ),
                      StreamBuilder<bool>(
                        stream: player.engine.playingStream,
                        initialData: player.engine.playing,
                        builder: (_, snap) {
                          final playing = snap.data ?? false;
                          return AfterglowIconButton(
                            icon: playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            iconSize: 24,
                            onPressed: () {
                              if (playing) {
                                player.pause();
                              } else {
                                player.play();
                              }
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(6, 0, 6, 10),
                  child: Text(
                    'Drag the handles to reorder. The top track plays next.',
                    style: TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 13.5,
                      color: AppTheme.mutedColor,
                    ),
                  ),
                ),
                if (upcomingIndices.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(color: const Color(0x17FFFFFF)),
                      color: const Color(0x06FFFFFF),
                    ),
                    child: const Text(
                      'No more tracks queued after this one.',
                      style: TextStyle(color: AppTheme.mutedColor, fontSize: 14),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(color: const Color(0x17FFFFFF)),
                      color: const Color(0x06FFFFFF),
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      itemCount: upcomingIndices.length,
                      onReorderStart: (_) => HapticFeedback.mediumImpact(),
                      proxyDecorator: (child, index, animation) {
                        if (!liquidMotion) return child;
                        return AnimatedBuilder(
                          animation: animation,
                          builder: (_, __) {
                            final t = AfterglowMotion.easeGlass
                                .transform(animation.value);
                            final scale = ui.lerpDouble(1.0, 0.985, t)!;
                            return Transform.scale(
                              scale: scale,
                              child: Material(
                                color: Colors.transparent,
                                child: LiquidSurface(
                                  borderRadius: BorderRadius.circular(14),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: AppTheme.accentColor1
                                            .withValues(alpha: 0.45),
                                        width: 1.0,
                                      ),
                                      gradient: const RadialGradient(
                                        center: Alignment(-0.5, -1.0),
                                        radius: 1.4,
                                        colors: [
                                          Color(0x52FFE6F0),
                                          Colors.transparent,
                                        ],
                                      ),
                                    ),
                                    child: child,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                      onReorderItem: (oldLocal, newLocal) {
                        if (oldLocal == newLocal) return;
                        final fromAbs = upcomingIndices[oldLocal];
                        final toAbs = upcomingIndices[newLocal];
                        HapticFeedback.selectionClick();
                        player.moveQueueItem(fromAbs, toAbs);
                      },
                      itemBuilder: (context, localIdx) {
                        final absIdx = upcomingIndices[localIdx];
                        final track = tracks[absIdx];
                        final artists =
                            track.artists.map((a) => a.name).join(', ');
                        final dur = Duration(
                            milliseconds: track.durationMs?.toInt() ?? 0);
                        return Column(
                          key: ValueKey('queue_${track.id}_$absIdx'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (localIdx > 0)
                              const Divider(
                                height: 1,
                                thickness: 0.8,
                                color: Color(0x14FFFFFF),
                                indent: 12,
                                endIndent: 12,
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  ReorderableDragStartListener(
                                    index: localIdx,
                                    child: const SizedBox(
                                      width: 40,
                                      height: 52,
                                      child: Icon(
                                        Icons.drag_indicator_rounded,
                                        color: AppTheme.mutedColor,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: AfterglowPressSurface(
                                      borderRadius: BorderRadius.circular(12),
                                      pressScale: 0.985,
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        player.skipToQueueItem(absIdx);
                                        widget.onTrackSelected?.call(absIdx);
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4, vertical: 6),
                                        child: Row(
                                          children: [
                                            AfterglowArtworkBox(
                                              imageUrl:
                                                  track.thumbnail.urlLow ??
                                                      track.thumbnail.url,
                                              fallbackUrl: track.thumbnail.url,
                                              width: 44,
                                              height: 44,
                                              radius: 10,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    track.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontFamily: 'Unageo',
                                                      fontSize: 14.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      letterSpacing: -0.2,
                                                      color: AppTheme
                                                          .primaryColor1,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    artists,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontFamily: 'Gilroy',
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: AppTheme
                                                          .primaryColor2,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (dur.inSeconds > 0) ...[
                                              const SizedBox(width: 8),
                                              Text(
                                                afterglowClock(dur),
                                                style: const TextStyle(
                                                  fontFamily: 'Gilroy',
                                                  fontSize: 13,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures()
                                                  ],
                                                  color: AppTheme.primaryColor2,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  FutureBuilder<bool>(
                                    future: _isLiked(track),
                                    initialData: _likedCache[track.id] ?? false,
                                    builder: (_, snap) => LikeBtnWidget(
                                      isLiked: snap.data ?? false,
                                      iconSize: 18,
                                      onLiked: () => _toggleLike(track),
                                      onDisliked: () => _toggleLike(track),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
