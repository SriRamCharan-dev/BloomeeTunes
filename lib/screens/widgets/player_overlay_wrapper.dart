import 'dart:async';
import 'dart:ui' as ui;

import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Owns player preparation and smooth liquid sheet transitions independently
/// of navigation rebuilds.
///
/// - Mobile (`width <= 800`): liquid rounded sheet expansion/collapse directly
///   from the mini-player rect (`round 25px`) to fullscreen (`round 0px`) using
///   Afterglow's exact `cubic-bezier(.22, 1, .36, 1)` open / `cubic-bezier(.26, .74, .24, 1)` close
///   curves — with NO flying cover overlay floating detached above the sheet.
/// - Desktop (`width > 800`): retained-layer slide + `SnapshotWidget`.
class PlayerOverlayWrapper extends StatefulWidget {
  final Widget child;
  const PlayerOverlayWrapper({super.key, required this.child});

  @override
  State<PlayerOverlayWrapper> createState() => _PlayerOverlayWrapperState();
}

class _PlayerOverlayWrapperState extends State<PlayerOverlayWrapper>
    with SingleTickerProviderStateMixin {
  final GlobalKey _rootKey = GlobalKey();
  late final AnimationController _animation;
  late final Animation<Offset> _slide;
  late final PlayerOverlayCubit _overlay;
  final SnapshotController _transitionSnapshot = SnapshotController();
  StreamSubscription<MiniPlayerState>? _miniSubscription;
  bool _prepared = false;
  bool _rendered = false;
  bool _requested = false;
  bool _preparationScheduled = false;
  bool _playerActive = false;
  Timer? _preparationTimer;

  bool _mobileSheetMorph = false;
  Rect? _dockRect;
  double _releaseDrag = 0.0;

  @override
  void initState() {
    super.initState();
    _overlay = context.read<PlayerOverlayCubit>();
    _requested = _overlay.state;
    _prepared = _rendered = _playerActive = _requested;
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: _requested ? 1 : 0,
    )..addStatusListener(_onStatus);
    _slide = Tween(begin: const Offset(0, 1), end: Offset.zero)
        .chain(CurveTween(curve: Curves.easeOutCubic))
        .animate(_animation);
    final mini = context.read<MiniPlayerCubit>();
    if (mini.state.isVisible) {
      _prepareAfterPlaybackSettles();
    } else {
      _miniSubscription = mini.stream.listen((state) {
        if (state.isVisible) {
          _prepareAfterPlaybackSettles();
          _miniSubscription?.cancel();
          _miniSubscription = null;
        }
      });
    }
  }

  void _prepareAfterPlaybackSettles() {
    if (_prepared || _preparationScheduled) return;
    _preparationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _prepared) return;
      _preparationTimer = Timer(const Duration(milliseconds: 120), () {
        if (mounted && !_prepared) setState(() => _prepared = true);
      });
    });
  }

  void _onStatus(AnimationStatus status) {
    final moving =
        status == AnimationStatus.forward || status == AnimationStatus.reverse;
    _transitionSnapshot.allowSnapshotting =
        !kIsWeb && !_mobileSheetMorph && moving;
    if (status == AnimationStatus.dismissed && !_requested && _rendered) {
      setState(() {
        _rendered = false;
        _mobileSheetMorph = false;
      });
    }
    if (status == AnimationStatus.completed && _requested && !_playerActive) {
      setState(() {
        _playerActive = true;
        _mobileSheetMorph = false;
      });
    }
  }

  void _onVisibility(bool visible) {
    final wasPrepared = _prepared;
    _preparationTimer?.cancel();

    final isMobile = MediaQuery.sizeOf(context).width <= 800;
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (isMobile && !reduce) {
      _dockRect = PlayerMorphAnchors.rectOf(
        PlayerMorphAnchors.miniPlayerKey,
        _rootKey.currentContext,
      );
      _mobileSheetMorph = _dockRect != null;
      _releaseDrag = visible ? 0.0 : PlayerMorphAnchors.consumeReleaseDrag();
    } else {
      PlayerMorphAnchors.releaseDragY = 0.0;
      _releaseDrag = 0.0;
      _mobileSheetMorph = false;
    }

    setState(() {
      _requested = visible;
      if (visible) _prepared = _rendered = true;
      if (!visible) _playerActive = false;
    });

    if (reduce) {
      _animation.duration = Duration.zero;
    } else if (_mobileSheetMorph) {
      _animation.duration = visible
          ? const Duration(milliseconds: 560)
          : const Duration(milliseconds: 560);
    } else {
      _animation.duration = const Duration(milliseconds: 300);
    }

    if (visible) {
      FocusManager.instance.primaryFocus?.unfocus();
      if (!wasPrepared) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _requested) _animation.forward();
        });
      } else {
        _animation.forward();
      }
    } else {
      _animation.reverse();
      if (_animation.isDismissed && _rendered) {
        setState(() {
          _rendered = false;
          _mobileSheetMorph = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _preparationTimer?.cancel();
    _miniSubscription?.cancel();
    _animation.removeStatusListener(_onStatus);
    _animation.dispose();
    _transitionSnapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<PlayerOverlayCubit, bool>(
      listener: (context, visible) => _onVisibility(visible),
      child: Stack(
        key: _rootKey,
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: _rendered,
            child: ExcludeFocus(
              excluding: _rendered,
              child: TickerMode(
                enabled: !_rendered,
                child: PlayerViewActivity(
                  active: !_rendered,
                  child: RepaintBoundary(child: widget.child),
                ),
              ),
            ),
          ),
          if (_prepared)
            Offstage(
              offstage: !_rendered,
              child: IgnorePointer(
                ignoring: !_requested,
                child: ExcludeFocus(
                  excluding: !_requested,
                  child: TickerMode(
                    enabled: _playerActive,
                    child: PlayerViewActivity(
                      active: _playerActive,
                      child: AnimatedBuilder(
                        animation: _animation,
                        builder: (context, playerChild) {
                          if (!_mobileSheetMorph || _dockRect == null) {
                            return SlideTransition(
                              position: _slide,
                              child: SnapshotWidget(
                                controller: _transitionSnapshot,
                                mode: SnapshotMode.permissive,
                                autoresize: true,
                                child: playerChild!,
                              ),
                            );
                          }

                          final closing = !_requested;
                          final raw = _animation.value;
                          // IMPORTANT: When reversing (`raw: 1 -> 0`), evaluate
                          // the ease-out curve on `closeT = 1 - raw` so the
                          // sheet glides immediately from fullscreen and
                          // cushions softly into the mini-player pill — rather
                          // than stalling near 99% and vanishing on a cliff.
                          final closeT = (1.0 - raw).clamp(0.0, 1.0);
                          final curved = (closing
                                  ? 1.0 -
                                      const Cubic(0.22, 0.82, 0.28, 1.0)
                                          .transform(closeT)
                                  : AfterglowMotion.easeGlass.transform(raw))
                              .clamp(0.0, 1.0);
                          final size = MediaQuery.sizeOf(context);
                          final fullRect = Offset.zero & size;
                          final baseRect = Rect.lerp(
                            _dockRect!,
                            fullRect,
                            curved,
                          )!;
                          // Carry through any downward swipe-release offset so
                          // drag-to-minimize flows with zero snapback.
                          final dragCarry = closing ? _releaseDrag * curved : 0.0;
                          final shiftedTop = (baseRect.top + dragCarry)
                              .clamp(0.0, _dockRect!.top);
                          final morphedRect = Rect.fromLTWH(
                            baseRect.left,
                            shiftedTop,
                            baseRect.width,
                            (baseRect.height - (shiftedTop - baseRect.top))
                                .clamp(_dockRect!.height, fullRect.height),
                          );
                          final radius = ui.lerpDouble(25.0, 0.0, curved)!;

                          // Move and compact the entire player together as ONE
                          // cohesive liquid-glass tile down into the pill.
                          final contentDy =
                              (morphedRect.center.dy - fullRect.center.dy) * 0.62;
                          final contentScale =
                              ui.lerpDouble(0.78, 1.0, curved)!;

                          // Tie handoff opacity to time (`closeT`), NOT `curved`,
                          // so the tile remains 100% solid all the way down
                          // until it is parked directly over the mini-player
                          // pill (`closeT >= 0.68`), then gently melts into it.
                          final double opacity;
                          if (closing) {
                            opacity = closeT <= 0.68
                                ? 1.0
                                : 1.0 -
                                    Curves.easeInOut
                                        .transform((closeT - 0.68) / 0.32);
                          } else {
                            opacity = raw <= 0.24
                                ? ui.lerpDouble(0.28, 1.0, raw / 0.24)!
                                : 1.0;
                          }

                          final rimAlpha =
                              ((1.0 - curved) * 0.42 * opacity).clamp(0.0, 0.42);
                          final shadowAlpha =
                              ((1.0 - curved) * 0.38 * opacity).clamp(0.0, 0.38);
                          final rrect = BorderRadius.circular(radius);

                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              IgnorePointer(
                                child: ColoredBox(
                                  color: const Color(0xFF0A070D)
                                      .withValues(alpha: 0.56 * curved),
                                ),
                              ),
                              Opacity(
                                opacity: opacity.clamp(0.0, 1.0),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (shadowAlpha > 0.01)
                                      Positioned.fromRect(
                                        rect: morphedRect,
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              borderRadius: rrect,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: shadowAlpha),
                                                  blurRadius: 30 * (1.0 - curved),
                                                  offset: Offset(
                                                      0, 10 * (1.0 - curved)),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ClipPath(
                                      clipper: _SheetRectClipper(
                                        rect: morphedRect,
                                        radius: radius,
                                      ),
                                      child: Transform.translate(
                                        offset: Offset(0, contentDy),
                                        child: Transform.scale(
                                          scale: contentScale,
                                          alignment: Alignment.center,
                                          child: playerChild!,
                                        ),
                                      ),
                                    ),
                                    if (rimAlpha > 0.01)
                                      Positioned.fromRect(
                                        rect: morphedRect,
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              borderRadius: rrect,
                                              border: Border.all(
                                                color: Colors.white
                                                    .withValues(alpha: rimAlpha),
                                                width: 1.0,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                        child: const RepaintBoundary(child: AudioPlayerView()),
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

class _SheetRectClipper extends CustomClipper<Path> {
  final Rect rect;
  final double radius;

  const _SheetRectClipper({required this.rect, required this.radius});

  @override
  Path getClip(Size size) => Path()
    ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));

  @override
  bool shouldReclip(covariant _SheetRectClipper oldClipper) =>
      oldClipper.rect != rect || oldClipper.radius != radius;
}
