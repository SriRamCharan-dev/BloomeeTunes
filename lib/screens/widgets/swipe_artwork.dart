import 'dart:math' as math;

import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:icons_plus/icons_plus.dart';

/// Exact Afterglow `SwipeArtwork` (`cover-lens`):
/// - Horizontal swipe reveals `[previous, current, next]` cards side-by-side
///   with gentle scale (`0.94`) & opacity (`0.80`) so no black gap opens
/// - Subtle horizontal flex stretch `1 + min(0.045, |offset|/w * 0.09)`
/// - Radial light streak tracking swipe direction (`--cover-light`)
/// - Commits on `> 22%` width drag or flick (`distance >= 26 && velocity > 480 px/s`)
/// - Double-tap likes the track with a glowing Afterglow heart + sparkle burst
/// - Swipe-up smoothly opens Lyrics
class SwipeArtwork extends StatefulWidget {
  final String currentUrl;
  final String? currentFallback;
  final String? previousUrl;
  final String? nextUrl;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onSwipeUp;
  final Key? artKey;
  final bool hideForFlight;

  const SwipeArtwork({
    super.key,
    required this.currentUrl,
    this.currentFallback,
    this.previousUrl,
    this.nextUrl,
    required this.onNext,
    required this.onPrevious,
    this.onDoubleTap,
    this.onSwipeUp,
    this.artKey,
    this.hideForFlight = false,
  });

  @override
  State<SwipeArtwork> createState() => _SwipeArtworkState();
}

class _SwipeArtworkState extends State<SwipeArtwork>
    with TickerProviderStateMixin {
  static const _burstSparks = <Offset>[
    Offset(-44, -28),
    Offset(-14, -52),
    Offset(26, -46),
    Offset(52, -8),
    Offset(44, 34),
    Offset(12, 54),
    Offset(-32, 42),
    Offset(-54, 6),
  ];

  late final AnimationController _settle;
  late final AnimationController _heartBurst;
  double _dragOffset = 0;
  double _verticalDrag = 0;
  double _settleFrom = 0;
  double _settleTo = 0;
  bool _dragging = false;
  int _pendingDir = 0;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    )..addListener(() {
        final t = AfterglowMotion.easeGlass.transform(_settle.value);
        setState(() {
          _dragOffset = _settleFrom + (_settleTo - _settleFrom) * t;
        });
      });
    _heartBurst = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
    );
  }

  @override
  void dispose() {
    _settle.dispose();
    _heartBurst.dispose();
    super.dispose();
  }

  void _triggerHeartBurst() {
    HapticFeedback.mediumImpact();
    widget.onDoubleTap?.call();
    if (!MediaQuery.disableAnimationsOf(context)) {
      _heartBurst.forward(from: 0);
    }
  }

  void _onDragStart(DragStartDetails details) {
    if (_settle.isAnimating) return;
    setState(() {
      _dragging = true;
      _dragOffset = 0;
    });
  }

  void _onDragUpdate(DragUpdateDetails details, double width) {
    if (!_dragging || width <= 0) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dx * 0.9).clamp(-width, width);
    });
  }

  void _onDragEnd(DragEndDetails details, double width) {
    if (!_dragging) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final velocity = details.primaryVelocity ?? 0;
    final distance = _dragOffset.abs();
    final flick = distance >= 26 && velocity.abs() > 480;
    final commit = distance > width * 0.22 || flick;
    final direction =
        _dragOffset < 0 || (velocity < -480 && _dragOffset <= 0) ? 1 : -1;

    _dragging = false;
    _pendingDir = commit ? direction : 0;

    if (reduce) {
      setState(() => _dragOffset = 0);
      if (commit) {
        HapticFeedback.selectionClick();
        if (direction > 0) {
          widget.onNext();
        } else {
          widget.onPrevious();
        }
      }
      return;
    }

    _settleFrom = _dragOffset;
    _settleTo = commit ? -direction * width : 0;
    _settle.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      final dir = _pendingDir;
      _pendingDir = 0;
      if (dir != 0) {
        HapticFeedback.selectionClick();
        if (dir > 0) {
          widget.onNext();
        } else {
          widget.onPrevious();
        }
      }
      setState(() => _dragOffset = 0);
    });
  }

  void _onVerticalDragStart(DragStartDetails details) {
    _verticalDrag = 0;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _verticalDrag += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (widget.onSwipeUp != null && (_verticalDrag < -56 || velocity < -450)) {
      HapticFeedback.lightImpact();
      widget.onSwipeUp!();
    }
    _verticalDrag = 0;
  }

  @override
  Widget build(BuildContext context) {
    return Visibility(
      visible: !widget.hideForFlight,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth > 0 ? constraints.maxWidth : 300.0;
          final showRail =
              _dragging || _settle.isAnimating || _dragOffset.abs() > 0.5;
          final ratio = (_dragOffset / width).clamp(-1.0, 1.0);
          final flex = 1.0 + math.min(0.045, ratio.abs() * 0.09);
          final lightX = (ratio * 1.44).clamp(-1.0, 1.0);

          final urls = <String>[
            widget.previousUrl ?? '',
            widget.currentUrl,
            widget.nextUrl ?? '',
          ];

          return GestureDetector(
            key: widget.artKey,
            onDoubleTap: widget.onDoubleTap != null ? _triggerHeartBurst : null,
            onVerticalDragStart:
                widget.onSwipeUp != null ? _onVerticalDragStart : null,
            onVerticalDragUpdate:
                widget.onSwipeUp != null ? _onVerticalDragUpdate : null,
            onVerticalDragEnd:
                widget.onSwipeUp != null ? _onVerticalDragEnd : null,
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: (d) => _onDragUpdate(d, width),
            onHorizontalDragEnd: (d) => _onDragEnd(d, width),
            onHorizontalDragCancel: () {
              if (!_dragging) return;
              _dragging = false;
              _settleFrom = _dragOffset;
              _settleTo = 0;
              _settle.forward(from: 0);
            },
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(27),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.20),
                    width: 1,
                  ),
                  color: const Color(0xFF170F1D),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x8C090510),
                      blurRadius: 60,
                      offset: Offset(0, 24),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (!showRail)
                        AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 500),
                          child: AfterglowArtworkBox(
                            key: ValueKey(widget.currentUrl),
                            imageUrl: widget.currentUrl,
                            fallbackUrl: widget.currentFallback,
                            radius: 26,
                            borderColor: Colors.transparent,
                            width: width,
                            height: width,
                          ),
                        )
                      else
                        Transform.scale(
                          scaleX: flex,
                          scaleY: 1.0,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              for (var slot = 0; slot < 3; slot++)
                                _buildRailCard(
                                  slot: slot,
                                  width: width,
                                  ratio: ratio,
                                  url: urls[slot],
                                  fallback: slot == 1
                                      ? widget.currentFallback
                                      : urls[slot],
                                ),
                            ],
                          ),
                        ),
                      // Afterglow `cover-lens` moving specular light streak
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _dragging ? 1.0 : 0.0,
                          duration:
                              Duration(milliseconds: _dragging ? 100 : 360),
                          curve: AfterglowMotion.easeGlass,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(26),
                              border: const Border(
                                top: BorderSide(
                                    color: Color(0x99FFFFFF), width: 1),
                                bottom: BorderSide(
                                    color: Color(0x85C6B5FF), width: 1),
                              ),
                              gradient: RadialGradient(
                                center: Alignment(lightX, 0),
                                radius: 1.1,
                                colors: const [
                                  Color(0x44FFFFFF),
                                  Color(0x15FFB2BE),
                                  Colors.transparent,
                                ],
                                stops: const [0.0, 0.30, 0.64],
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Double-tap glowing Afterglow heart + sparkle burst
                      IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _heartBurst,
                          builder: (_, __) {
                            final t = _heartBurst.value;
                            if (t <= 0 || t >= 1) {
                              return const SizedBox.shrink();
                            }
                            final eased = Curves.easeOutCubic.transform(t);
                            final heartScale = t < 0.28
                                ? 0.35 + (1.28 - 0.35) * (t / 0.28)
                                : t < 0.50
                                    ? 1.28 - (1.28 - 0.96) * ((t - 0.28) / 0.22)
                                    : t < 0.72
                                        ? 0.96 +
                                            (1.04 - 0.96) * ((t - 0.50) / 0.22)
                                        : 1.04 - 0.24 * ((t - 0.72) / 0.28);
                            final heartOpacity = t < 0.16
                                ? t / 0.16
                                : t < 0.68
                                    ? 1.0
                                    : (1.0 - (t - 0.68) / 0.32).clamp(0.0, 1.0);
                            final rippleOpacity =
                                (1.0 - eased).clamp(0.0, 1.0) * 0.72;
                            final sparkOpacity = t < 0.22
                                ? t / 0.22
                                : (1.0 - (t - 0.22) / 0.78).clamp(0.0, 1.0);

                            return Stack(
                              alignment: Alignment.center,
                              children: [
                                Transform.scale(
                                  scale: 0.45 + 1.35 * eased,
                                  child: Container(
                                    width: 96,
                                    height: 96,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: AppTheme.accentColor1
                                            .withValues(alpha: rippleOpacity),
                                        width: 2.0,
                                      ),
                                    ),
                                  ),
                                ),
                                for (var i = 0; i < _burstSparks.length; i++)
                                  Transform.translate(
                                    offset: _burstSparks[i] * eased,
                                    child: Opacity(
                                      opacity: sparkOpacity,
                                      child: Container(
                                        width: i.isEven ? 6 : 4.5,
                                        height: i.isEven ? 6 : 4.5,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: i.isEven
                                              ? const Color(0xFFFFE4EF)
                                              : const Color(0xFFFF93B7),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Color(0xAAFF8BB8),
                                              blurRadius: 8,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                Opacity(
                                  opacity: heartOpacity,
                                  child: Transform.scale(
                                    scale: heartScale,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppTheme.accentGlow
                                                .withValues(alpha: 0.65),
                                            blurRadius: 32,
                                            spreadRadius: 4,
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        AntDesign.heart_fill,
                                        size: 84,
                                        color: AppTheme.accentColor1,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRailCard({
    required int slot,
    required double width,
    required double ratio,
    required String url,
    String? fallback,
  }) {
    final depth = ((slot - 1) + ratio).abs().clamp(0.0, 1.0);
    // Gentle scale keeps neighbor artwork full-bleed inside the curved square
    // frame so no harsh black gap opens between swipes.
    final scale = 1.0 - depth * 0.06;
    final opacity = (1.0 - depth * 0.20).clamp(0.0, 1.0);
    final dx = (slot - 1) * width + _dragOffset;
    return Transform.translate(
      offset: Offset(dx, 0),
      child: Transform.scale(
        scale: scale,
        child: Opacity(
          opacity: opacity,
          child: AfterglowArtworkBox(
            imageUrl: url,
            fallbackUrl: fallback,
            radius: 26,
            borderColor: Colors.transparent,
            width: width,
            height: width,
          ),
        ),
      ),
    );
  }
}
