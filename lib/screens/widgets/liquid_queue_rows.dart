import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/like_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/source_quality_badge.dart';
import 'package:Bloomee/screens/widgets/tactile_queue_drag.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Exact Afterglow `QueueRows` for mobile Up Next:
/// - `Now playing` glass-pill banner at top
/// - `"Drag the handles to reorder. The top track plays next."`
/// - Tactile drag-to-reorder: lifted tinted-glass card with movement tilt,
///   glowing drop slot (labeled `"Plays next"` at the top slot), and soft
///   settle ripple on drop — works with mouse and touch while leaving
///   keyboard/accessibility reordering and reduced-motion support intact.
class LiquidQueueRows extends StatefulWidget {
  final ValueChanged<int>? onTrackSelected;

  const LiquidQueueRows({super.key, this.onTrackSelected});

  @override
  State<LiquidQueueRows> createState() => _LiquidQueueRowsState();
}

class _LiquidQueueRowsState extends State<LiquidQueueRows>
    with SingleTickerProviderStateMixin {
  final Map<String, bool> _likedCache = {};
  final GlobalKey _listStackKey = GlobalKey(debugLabel: 'liquidQueueStack');
  final Map<String, GlobalKey> _rowKeys = {};
  late final TactileQueueDragController _dragController =
      TactileQueueDragController(vsync: this);

  List<String> _currentRowIds = const [];
  List<String> _activeRowIds = const [];
  List<double> _nonDraggedHeights = const [];
  double _baseTop = 0.0;
  double _draggedHeight = 56.0;
  double _stackWidth = 0.0;
  double _grabOffsetY = 28.0;
  int? _activeDragIndex;
  Offset? _pointerDownGlobal;
  Offset? _latestPointerGlobal;

  @override
  void dispose() {
    _dragController.dispose();
    super.dispose();
  }

  List<String> _buildStableRowIds(List<Track> tracks, List<int> upcoming) {
    final seen = <String, int>{};
    return [
      for (final absIdx in upcoming)
        'queue_${tracks[absIdx].id}#${seen.update(tracks[absIdx].id, (n) => n + 1, ifAbsent: () => 0)}',
    ];
  }

  GlobalKey _keyForRow(String rowId) =>
      _rowKeys.putIfAbsent(rowId, () => GlobalKey(debugLabel: rowId));

  void _pruneRowKeys(List<String> activeIds) {
    final keep = activeIds.toSet();
    _rowKeys.removeWhere((key, _) => !keep.contains(key));
  }

  void _handleReorderStart(int localIdx) {
    HapticFeedback.mediumImpact();
    _activeRowIds = List<String>.from(_currentRowIds);
    _activeDragIndex = localIdx;

    final stackBox =
        _listStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null ||
        !stackBox.attached ||
        !stackBox.hasSize ||
        localIdx < 0 ||
        localIdx >= _activeRowIds.length) {
      _dragController.startDrag(
        index: localIdx,
        rowId: localIdx >= 0 && localIdx < _activeRowIds.length
            ? _activeRowIds[localIdx]
            : null,
        initialSlotRect: null,
      );
      return;
    }

    _stackWidth = stackBox.size.width;
    final heights = <double>[];
    final tops = <double>[];
    for (final rowId in _activeRowIds) {
      final box = _rowKeys[rowId]?.currentContext?.findRenderObject()
          as RenderBox?;
      if (box != null && box.attached && box.hasSize) {
        heights.add(box.size.height);
        tops.add(box.localToGlobal(Offset.zero, ancestor: stackBox).dy);
      } else {
        final fallbackTop =
            tops.isEmpty ? 0.0 : (tops.last + heights.last);
        heights.add(56.0);
        tops.add(fallbackTop);
      }
    }

    _baseTop = tops.isEmpty ? 0.0 : tops.first;
    _draggedHeight = heights[localIdx];
    _nonDraggedHeights = [
      for (var i = 0; i < heights.length; i++)
        if (i != localIdx) heights[i],
    ];

    final downPtr = _pointerDownGlobal;
    if (downPtr != null) {
      final localDownY = stackBox.globalToLocal(downPtr).dy;
      _grabOffsetY =
          (localDownY - tops[localIdx]).clamp(0.0, _draggedHeight);
    } else {
      _grabOffsetY = _draggedHeight * 0.5;
    }

    final currentPtr = _latestPointerGlobal ?? downPtr;
    final initialSlot = currentPtr != null
        ? computeDropSlot(
            nonDraggedHeights: _nonDraggedHeights,
            draggedHeight: _draggedHeight,
            baseTop: _baseTop,
            proxyCenterY: (stackBox.globalToLocal(currentPtr).dy - _grabOffsetY) +
                _draggedHeight * 0.5,
          )
        : (
            slot: localIdx,
            top: _baseTop +
                _nonDraggedHeights
                    .take(localIdx)
                    .fold<double>(0.0, (sum, h) => sum + h),
          );
    _dragController.startDrag(
      index: localIdx,
      rowId: _activeRowIds[localIdx],
      initialSlotRect:
          Rect.fromLTWH(0, initialSlot.top, _stackWidth, _draggedHeight),
      pointerGlobal: currentPtr,
    );
    _dragController.updateDropTarget(
      slot: initialSlot.slot,
      rect: Rect.fromLTWH(0, initialSlot.top, _stackWidth, _draggedHeight),
    );
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _latestPointerGlobal = event.position;
    if (!_dragController.isDragging || _activeDragIndex == null) return;
    _dragController.updatePointer(event.position);
    final stackBox =
        _listStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || !stackBox.attached || !stackBox.hasSize) return;
    final localY = stackBox.globalToLocal(event.position).dy;
    final proxyCenterY = (localY - _grabOffsetY) + _draggedHeight * 0.5;
    final slot = computeDropSlot(
      nonDraggedHeights: _nonDraggedHeights,
      draggedHeight: _draggedHeight,
      baseTop: _baseTop,
      proxyCenterY: proxyCenterY,
    );
    _dragController.updateDropTarget(
      slot: slot.slot,
      rect: Rect.fromLTWH(0, slot.top, stackBox.size.width, _draggedHeight),
    );
  }

  void _handleReorderEnd(int insertIndex) {
    final dragIdx = _activeDragIndex;
    final draggedId = _dragController.draggedRowId;
    _activeDragIndex = null;
    if (dragIdx != null &&
        draggedId != null &&
        (insertIndex == dragIdx || insertIndex == dragIdx + 1)) {
      // Dropped back in its original slot: onReorderItem won't fire, so play
      // the soft settle ripple here.
      _dragController.triggerSettle(draggedId);
    }
    _dragController.endDrag();
  }

  void _handlePointerCancel(PointerCancelEvent _) {
    _activeDragIndex = null;
    _dragController.endDrag();
  }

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
        final rowIds = _buildStableRowIds(tracks, upcomingIndices);
        _currentRowIds = rowIds;
        _pruneRowKeys(rowIds);

        return ValueListenableBuilder<bool>(
          valueListenable: AfterglowPrefs.liquidQueueAnimations,
          builder: (context, animateReorder, _) {
            final liquidMotion =
                animateReorder && !MediaQuery.disableAnimationsOf(context);
            _dragController.setLiquidMotion(liquidMotion);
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
                    child: Listener(
                      onPointerDown: (e) {
                        _pointerDownGlobal = e.position;
                        _latestPointerGlobal = e.position;
                        _dragController.recordPointerDown(e.position);
                      },
                      onPointerMove: _handlePointerMove,
                      onPointerCancel: _handlePointerCancel,
                      child: Stack(
                        key: _listStackKey,
                        children: [
                          TactileDropSlot(
                            controller: _dragController,
                            liquidMotion: liquidMotion,
                            isPlaysNextSlot: (slot, _) => slot == 0,
                            borderRadius: 14,
                            horizontalInset: 2,
                            verticalInset: 3,
                          ),
                          ReorderableListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            buildDefaultDragHandles: false,
                            itemCount: upcomingIndices.length,
                            onReorderStart: _handleReorderStart,
                            onReorderEnd: _handleReorderEnd,
                            proxyDecorator: (child, index, animation) =>
                                buildTactileQueueProxy(
                              child: child,
                              animation: animation,
                              controller: _dragController,
                              liquidMotion: liquidMotion,
                              borderRadius: 14,
                            ),
                            onReorderItem: (oldLocal, newLocal) {
                              if (oldLocal == newLocal) return;
                              final fromAbs = upcomingIndices[oldLocal];
                              // ReorderableListView.onReorderItem passes the
                              // post-removal index, while QueueManager.moveTrack
                              // expects the pre-removal index.
                              final toAbs = oldLocal < newLocal
                                  ? upcomingIndices[newLocal] + 1
                                  : upcomingIndices[newLocal];
                              final movedRowId = _dragController.draggedRowId ??
                                  (oldLocal >= 0 && oldLocal < rowIds.length
                                      ? rowIds[oldLocal]
                                      : null);
                              HapticFeedback.selectionClick();
                              player.moveQueueItem(fromAbs, toAbs);
                              _dragController.triggerSettle(movedRowId);
                            },
                            itemBuilder: (context, localIdx) {
                              final absIdx = upcomingIndices[localIdx];
                              final track = tracks[absIdx];
                              final rowId = rowIds[localIdx];
                              final artists =
                                  track.artists.map((a) => a.name).join(', ');
                              final dur = Duration(
                                  milliseconds: track.durationMs?.toInt() ?? 0);
                              return KeyedSubtree(
                                key: ValueKey(rowId),
                                child: Container(
                                  key: _keyForRow(rowId),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Divider(
                                        height: 1,
                                        thickness: 0.8,
                                        color: localIdx > 0
                                            ? const Color(0x14FFFFFF)
                                            : Colors.transparent,
                                        indent: 12,
                                        endIndent: 12,
                                      ),
                                      TactileSettleRipple(
                                        rowId: rowId,
                                        controller: _dragController,
                                        liquidMotion: liquidMotion,
                                        borderRadius: 14,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 2),
                                          child: Row(
                                            children: [
                                              ValueListenableBuilder<int?>(
                                                valueListenable:
                                                    _dragController.dragIndex,
                                                builder: (_, activeDrag, __) =>
                                                    MouseRegion(
                                                  cursor: activeDrag == localIdx
                                                      ? SystemMouseCursors
                                                          .grabbing
                                                      : SystemMouseCursors.grab,
                                                  child:
                                                      ReorderableDragStartListener(
                                                    index: localIdx,
                                                    child: Semantics(
                                                      label:
                                                          'Reorder ${track.title}',
                                                      child: const ColoredBox(
                                                        color:
                                                            Colors.transparent,
                                                        child: SizedBox(
                                                          width: 40,
                                                          height: 52,
                                                          child: Icon(
                                                            Icons
                                                                .drag_indicator_rounded,
                                                            color: AppTheme
                                                                .mutedColor,
                                                            size: 20,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Expanded(
                                                child: AfterglowPressSurface(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  pressScale: 0.985,
                                                  onTap: () {
                                                    HapticFeedback
                                                        .selectionClick();
                                                    player.skipToQueueItem(
                                                        absIdx);
                                                    widget.onTrackSelected
                                                        ?.call(absIdx);
                                                  },
                                                  child: Padding(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 4,
                                                      vertical: 6,
                                                    ),
                                                    child: Row(
                                                      children: [
                                                        AfterglowArtworkBox(
                                                          imageUrl: track
                                                                  .thumbnail
                                                                  .urlLow ??
                                                              track.thumbnail
                                                                  .url,
                                                          fallbackUrl: track
                                                              .thumbnail.url,
                                                          width: 44,
                                                          height: 44,
                                                          radius: 10,
                                                        ),
                                                        const SizedBox(
                                                            width: 10),
                                                        Expanded(
                                                          child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            children: [
                                                              Text(
                                                                track.title,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style:
                                                                    const TextStyle(
                                                                  fontFamily:
                                                                      'Unageo',
                                                                  fontSize:
                                                                      14.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  letterSpacing:
                                                                      -0.2,
                                                                  color: AppTheme
                                                                      .primaryColor1,
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                  height: 1),
                                                              Text(
                                                                artists,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style:
                                                                    const TextStyle(
                                                                  fontFamily:
                                                                      'Gilroy',
                                                                  fontSize: 13,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w500,
                                                                  color: AppTheme
                                                                      .primaryColor2,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        if (dur.inSeconds >
                                                            0) ...[
                                                          const SizedBox(
                                                              width: 8),
                                                          Text(
                                                            afterglowClock(dur),
                                                            style:
                                                                const TextStyle(
                                                              fontFamily:
                                                                  'Gilroy',
                                                              fontSize: 13,
                                                              fontFeatures: [
                                                                FontFeature
                                                                    .tabularFigures()
                                                              ],
                                                              color: AppTheme
                                                                  .primaryColor2,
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
                                                initialData:
                                                    _likedCache[track.id] ??
                                                        false,
                                                builder: (_, snap) =>
                                                    LikeBtnWidget(
                                                  isLiked: snap.data ?? false,
                                                  iconSize: 18,
                                                  onLiked: () =>
                                                      _toggleLike(track),
                                                  onDisliked: () =>
                                                      _toggleLike(track),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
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
