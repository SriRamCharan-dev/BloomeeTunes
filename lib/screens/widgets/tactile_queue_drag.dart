import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Shared motion state for tactile Up Next drag-to-reorder.
///
/// Tracks movement-driven tilt, dynamic glass sheen position, the live
/// glowing drop-slot rect, and the post-drop settle ripple without forcing
/// the surrounding queue list to rebuild on every pointer event.
///
/// Idle queues run zero ticks and schedule zero animation frames.
class TactileQueueDragController {
  TactileQueueDragController({required TickerProvider vsync}) {
    _ticker = vsync.createTicker(_onTick);
  }

  late final Ticker _ticker;

  final ValueNotifier<int?> dragIndex = ValueNotifier<int?>(null);
  final ValueNotifier<int?> targetSlot = ValueNotifier<int?>(null);
  final ValueNotifier<Rect?> dropSlotRect = ValueNotifier<Rect?>(null);
  final ValueNotifier<double> tilt = ValueNotifier<double>(0.0);
  final ValueNotifier<Alignment> sheen =
      ValueNotifier<Alignment>(const Alignment(-0.5, -1.0));
  final ValueNotifier<String?> settledRowId = ValueNotifier<String?>(null);
  final ValueNotifier<int> settledNonce = ValueNotifier<int>(0);

  String? draggedRowId;
  bool _liquidMotion = true;
  bool _isDragging = false;
  double _targetTilt = 0.0;
  Alignment _targetSheen = const Alignment(-0.5, -1.0);
  Duration _lastTick = Duration.zero;
  Offset? _lastPointerGlobal;
  bool _disposed = false;

  static const double maxTiltRad = 0.068; // ~3.9 deg
  static const Alignment _restSheen = Alignment(-0.5, -1.0);

  bool get isDragging => _isDragging;

  void setLiquidMotion(bool enabled) {
    _liquidMotion = enabled;
    if (!enabled) {
      _targetTilt = 0.0;
      _targetSheen = _restSheen;
      tilt.value = 0.0;
      sheen.value = _restSheen;
      _stopTicker();
    }
  }

  void recordPointerDown(Offset globalPosition) {
    _lastPointerGlobal = globalPosition;
  }

  Offset? get lastPointerGlobal => _lastPointerGlobal;

  void startDrag({
    required int index,
    required String? rowId,
    required Rect? initialSlotRect,
    Offset? pointerGlobal,
  }) {
    if (_disposed) return;
    _isDragging = true;
    dragIndex.value = index;
    targetSlot.value = index;
    dropSlotRect.value = initialSlotRect;
    draggedRowId = rowId;
    if (pointerGlobal != null) {
      _lastPointerGlobal = pointerGlobal;
    }
    _targetTilt = 0.0;
    _targetSheen = _restSheen;
    tilt.value = 0.0;
    sheen.value = _restSheen;
    if (_liquidMotion) {
      _ensureTicker();
    }
  }

  /// Updates velocity-driven tilt and glass sheen from a raw pointer move.
  /// Returns the frame delta from the previous pointer sample.
  Offset updatePointer(Offset globalPosition) {
    final prev = _lastPointerGlobal;
    _lastPointerGlobal = globalPosition;
    if (prev == null || !_isDragging || !_liquidMotion || _disposed) {
      return Offset.zero;
    }
    final delta = globalPosition - prev;
    final rawTilt = (delta.dx * 0.0048 + delta.dy * 0.0028)
        .clamp(-maxTiltRad, maxTiltRad);
    // Keep inertia smooth when a quick flick slows into a gentle drift.
    _targetTilt = rawTilt.abs() >= _targetTilt.abs()
        ? rawTilt
        : (_targetTilt * 0.45 + rawTilt * 0.55);
    _targetSheen = Alignment(
      (-0.5 + (delta.dx / 26.0)).clamp(-1.0, 1.0),
      (-0.85 + (delta.dy / 36.0)).clamp(-1.0, 0.8),
    );
    _ensureTicker();
    return delta;
  }

  void updateDropTarget({required int slot, required Rect? rect}) {
    if (_disposed || !_isDragging) return;
    if (targetSlot.value != slot) {
      targetSlot.value = slot;
    }
    if (dropSlotRect.value != rect) {
      dropSlotRect.value = rect;
    }
  }

  /// Clears active drag state and hides the glowing drop slot while allowing
  /// any remaining tilt to gently settle back to 0.
  void endDrag() {
    if (_disposed) return;
    _isDragging = false;
    dragIndex.value = null;
    targetSlot.value = null;
    dropSlotRect.value = null;
    _targetTilt = 0.0;
    _targetSheen = _restSheen;
    if (!_liquidMotion) {
      tilt.value = 0.0;
      sheen.value = _restSheen;
      _stopTicker();
    } else if (tilt.value.abs() < 0.0008 &&
        (sheen.value.x - _restSheen.x).abs() < 0.01 &&
        (sheen.value.y - _restSheen.y).abs() < 0.01) {
      tilt.value = 0.0;
      sheen.value = _restSheen;
      _stopTicker();
    } else {
      _ensureTicker();
    }
  }

  void triggerSettle(String? rowId) {
    if (_disposed || rowId == null || !_liquidMotion) return;
    settledRowId.value = rowId;
    settledNonce.value = settledNonce.value + 1;
  }

  void _ensureTicker() {
    if (_disposed || _ticker.isActive) return;
    _lastTick = Duration.zero;
    _ticker.start();
  }

  void _stopTicker() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (_disposed) {
      _stopTicker();
      return;
    }
    final dt = _lastTick == Duration.zero
        ? (1.0 / 60.0)
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.001, 0.05);
    _lastTick = elapsed;

    // Decay velocity bias smoothly when the pointer pauses or lifts.
    final targetDecay = math.exp(-dt * (_isDragging ? 11.0 : 18.0));
    _targetTilt *= targetDecay;
    if (_targetTilt.abs() < 0.0004) _targetTilt = 0.0;

    final follow = 1.0 - math.exp(-dt * 18.0);
    final nextTilt = ui.lerpDouble(tilt.value, _targetTilt, follow)!;
    tilt.value = nextTilt.abs() < 0.0004 && _targetTilt == 0.0 ? 0.0 : nextTilt;

    final sheenDecay = 1.0 - math.exp(-dt * 10.0);
    _targetSheen = Alignment.lerp(_targetSheen, _restSheen, sheenDecay)!;
    sheen.value = Alignment.lerp(sheen.value, _targetSheen, follow)!;

    if (!_isDragging &&
        tilt.value == 0.0 &&
        (sheen.value.x - _restSheen.x).abs() < 0.01 &&
        (sheen.value.y - _restSheen.y).abs() < 0.01) {
      sheen.value = _restSheen;
      _stopTicker();
    }
  }

  void dispose() {
    _disposed = true;
    _ticker.dispose();
    dragIndex.dispose();
    targetSlot.dispose();
    dropSlotRect.dispose();
    tilt.dispose();
    sheen.dispose();
    settledRowId.dispose();
    settledNonce.dispose();
  }
}

/// Computes the nearest post-removal drop slot index and its top offset given
/// the dragged row's measured height, the non-dragged row heights in order,
/// and the dragged proxy's current vertical center (in the same local space).
({int slot, double top}) computeDropSlot({
  required List<double> nonDraggedHeights,
  required double draggedHeight,
  required double baseTop,
  required double proxyCenterY,
}) {
  final slotCount = nonDraggedHeights.length + 1;
  var cursor = baseTop;
  var bestSlot = 0;
  var bestTop = baseTop;
  var bestDistance = double.infinity;

  for (var s = 0; s < slotCount; s++) {
    final slotCenter = cursor + draggedHeight * 0.5;
    final distance = (proxyCenterY - slotCenter).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      bestSlot = s;
      bestTop = cursor;
    }
    if (s < nonDraggedHeights.length) {
      cursor += nonDraggedHeights[s];
    }
  }
  return (slot: bestSlot, top: bestTop);
}

/// Lifted tinted-glass proxy card that scales up, tilts with movement, and
/// rolls a specular rose-lavender sheen across its rim.
Widget buildTactileQueueProxy({
  required Widget child,
  required Animation<double> animation,
  required TactileQueueDragController controller,
  required bool liquidMotion,
  double borderRadius = 14,
}) {
  if (!liquidMotion) return child;
  final radius = BorderRadius.circular(borderRadius);
  return AnimatedBuilder(
    animation: Listenable.merge([animation, controller.tilt, controller.sheen]),
    child: child,
    builder: (_, rowChild) {
      final t = AfterglowMotion.easeGlass.transform(animation.value);
      final scale = ui.lerpDouble(1.0, 1.028, t)!;
      final angle = controller.tilt.value * t;
      final liftY = -2.0 * t;

      return Transform.translate(
        offset: Offset(0, liftY),
        child: Transform.rotate(
          key: const ValueKey('tactile_drag_proxy_tilt'),
          angle: angle,
          child: Transform.scale(
            scale: scale,
            child: DecoratedBox(
              key: const ValueKey('tactile_drag_proxy'),
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: [
                  BoxShadow(
                    color: const Color(0x70000000).withValues(alpha: 0.44 * t),
                    blurRadius: 26 * t,
                    offset: Offset(0, 14 * t),
                  ),
                  BoxShadow(
                    color: AppTheme.accentColor1.withValues(alpha: 0.24 * t),
                    blurRadius: 20 * t,
                    spreadRadius: -2,
                  ),
                ],
              ),
              child: Material(
                color: Colors.transparent,
                child: LiquidSurface(
                  borderRadius: radius,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color:
                            AppTheme.accentColor1.withValues(alpha: 0.62 * t),
                        width: 1.15,
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.fromRGBO(255, 178, 190, 0.20 * t),
                          Color.fromRGBO(32, 22, 42, 0.28 * t),
                          Color.fromRGBO(218, 209, 255, 0.14 * t),
                        ],
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: radius,
                                gradient: RadialGradient(
                                  center: controller.sheen.value,
                                  radius: 1.35,
                                  colors: [
                                    Color.fromRGBO(255, 230, 240, 0.34 * t),
                                    Color.fromRGBO(255, 255, 255, 0.08 * t),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.42, 0.85],
                                ),
                              ),
                            ),
                          ),
                        ),
                        rowChild!,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Glowing drop slot shown underneath the queue rows at the active landing
/// position. Displays `"Plays next"` when targeting the top upcoming slot.
class TactileDropSlot extends StatelessWidget {
  const TactileDropSlot({
    super.key,
    required this.controller,
    required this.liquidMotion,
    required this.isPlaysNextSlot,
    this.borderRadius = 14,
    this.horizontalInset = 4,
    this.verticalInset = 3,
    this.animatePosition = true,
  });

  final TactileQueueDragController controller;
  final bool liquidMotion;
  final bool Function(int slot, int dragIndex) isPlaysNextSlot;
  final double borderRadius;
  final double horizontalInset;
  final double verticalInset;
  final bool animatePosition;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            controller.dragIndex,
            controller.targetSlot,
            controller.dropSlotRect,
          ]),
          builder: (context, _) {
            final dragIdx = controller.dragIndex.value;
            final slot = controller.targetSlot.value;
            final rect = controller.dropSlotRect.value;
            if (dragIdx == null || slot == null || rect == null) {
              return const SizedBox.shrink();
            }

            final playsNext = isPlaysNextSlot(slot, dragIdx);
            final radius = BorderRadius.circular(borderRadius);
            final left = rect.left + horizontalInset;
            final top = rect.top + verticalInset;
            final width = math.max(0.0, rect.width - horizontalInset * 2);
            final height = math.max(0.0, rect.height - verticalInset * 2);

            final body = AnimatedContainer(
              key: const ValueKey('tactile_drop_slot'),
              duration: liquidMotion
                  ? const Duration(milliseconds: 160)
                  : Duration.zero,
              curve: AfterglowMotion.easeGlass,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: AppTheme.accentColor1
                      .withValues(alpha: playsNext ? 0.88 : 0.62),
                  width: playsNext ? 1.35 : 1.1,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: playsNext
                      ? const [
                          Color(0x30FFB2BE),
                          Color(0x1CDAD1FF),
                          Color(0x26FF8BB8),
                        ]
                      : const [
                          Color(0x1EFFB2BE),
                          Color(0x0FDAD1FF),
                          Color(0x16FF8BB8),
                        ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.accentColor1
                        .withValues(alpha: playsNext ? 0.36 : 0.22),
                    blurRadius: playsNext ? 22 : 14,
                    spreadRadius: -2,
                  ),
                  BoxShadow(
                    color: const Color(0xFFDAD1FF)
                        .withValues(alpha: playsNext ? 0.18 : 0.10),
                    blurRadius: 12,
                    spreadRadius: -4,
                  ),
                ],
              ),
              child: Center(
                child: liquidMotion
                    ? AnimatedSwitcher(
                        duration: const Duration(milliseconds: 150),
                        switchInCurve: AfterglowMotion.easeGlass,
                        switchOutCurve: Curves.easeOut,
                        child: playsNext
                            ? _playsNextBadge()
                            : _standardDropHairline(),
                      )
                    : (playsNext ? _playsNextBadge() : _standardDropHairline()),
              ),
            );

            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (liquidMotion && animatePosition)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 165),
                    curve: AfterglowMotion.easeGlass,
                    left: left,
                    top: top,
                    width: width,
                    height: height,
                    child: body,
                  )
                else
                  Positioned(
                    left: left,
                    top: top,
                    width: width,
                    height: height,
                    child: body,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
  static Widget _playsNextBadge() => Container(
        key: const ValueKey('tactile_plays_next_badge'),
        padding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: const Color(0x33FFB2BE),
          border: Border.all(
            color: AppTheme.accentColor1.withValues(alpha: 0.52),
            width: 0.85,
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.play_arrow_rounded,
              size: 14,
              color: AppTheme.accentColor1light,
            ),
            SizedBox(width: 4),
            Text(
              'Plays next',
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.15,
                color: AppTheme.accentColor1light,
              ),
            ),
          ],
        ),
      );

  static Widget _standardDropHairline() => Container(
        key: const ValueKey('tactile_std_drop_line'),
        height: 2.5,
        margin: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: LinearGradient(
            colors: [
              Colors.transparent,
              AppTheme.accentColor1.withValues(alpha: 0.65),
              AppTheme.accentColor1light.withValues(alpha: 0.8),
              AppTheme.accentColor1.withValues(alpha: 0.65),
              Colors.transparent,
            ],
          ),
        ),
      );
}

/// Soft rose-white ripple and micro-cushion played on the track row right as
/// it settles into its new slot.
class TactileSettleRipple extends StatefulWidget {
  const TactileSettleRipple({
    super.key,
    required this.rowId,
    required this.controller,
    required this.liquidMotion,
    required this.child,
    this.borderRadius = 14,
  });

  final String rowId;
  final TactileQueueDragController controller;
  final bool liquidMotion;
  final Widget child;
  final double borderRadius;

  @override
  State<TactileSettleRipple> createState() => _TactileSettleRippleState();
}

class _TactileSettleRippleState extends State<TactileSettleRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ripple;
  int _seenNonce = 0;

  @override
  void initState() {
    super.initState();
    _ripple = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
    _seenNonce = widget.controller.settledNonce.value;
    widget.controller.settledNonce.addListener(_onSettle);
  }

  @override
  void didUpdateWidget(covariant TactileSettleRipple oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.settledNonce.removeListener(_onSettle);
      _seenNonce = widget.controller.settledNonce.value;
      widget.controller.settledNonce.addListener(_onSettle);
    }
    if (!widget.liquidMotion && _ripple.isAnimating) {
      _ripple.stop();
      _ripple.value = 0;
    }
  }

  void _onSettle() {
    final nonce = widget.controller.settledNonce.value;
    if (nonce == _seenNonce) return;
    _seenNonce = nonce;
    if (!widget.liquidMotion) return;
    if (widget.controller.settledRowId.value == widget.rowId && mounted) {
      _ripple.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    widget.controller.settledNonce.removeListener(_onSettle);
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    return AnimatedBuilder(
      animation: _ripple,
      child: widget.child,
      builder: (context, child) {
        final v = _ripple.value;
        final active = widget.liquidMotion && (_ripple.isAnimating || v > 0 && v < 1);
        if (!active) return child!;

        // Quick soft cushion settle (1.0 -> 1.014 -> 1.0).
        final scale = v < 0.28
            ? ui.lerpDouble(1.0, 1.014, Curves.easeOut.transform(v / 0.28))!
            : ui.lerpDouble(
                1.014, 1.0, AfterglowMotion.easeGlass.transform((v - 0.28) / 0.72))!;

        return Transform.scale(
          scale: scale,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              child!,
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: CustomPaint(
                      key: const ValueKey('tactile_settle_ripple'),
                      painter: _SettleRipplePainter(
                        progress: AfterglowMotion.easeGlass.transform(v),
                        borderRadius: widget.borderRadius,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SettleRipplePainter extends CustomPainter {
  const _SettleRipplePainter({
    required this.progress,
    required this.borderRadius,
  });

  final double progress;
  final double borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final rect = Offset.zero & size;

    // Soft rose-white ambient wash fading smoothly.
    final washPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.35 + progress * 1.15,
        colors: [
          AppTheme.accentColor1light.withValues(alpha: 0.24 * fade),
          AppTheme.accentColor1.withValues(alpha: 0.14 * fade),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, washPaint);

    // Expanding soft ripple ring.
    final center = rect.center;
    final maxRx = size.width * 0.68;
    final maxRy = size.height * 1.15;
    final ringRect = Rect.fromCenter(
      center: center,
      width: (size.width * 0.16 + maxRx * 2.0 * progress),
      height: (size.height * 0.30 + maxRy * 1.45 * progress),
    );
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * (0.4 + 0.6 * fade)
      ..color = AppTheme.accentColor1light.withValues(alpha: 0.42 * fade);
    canvas.drawOval(ringRect, ringPaint);

    // Crisp fading rim pulse hugging the settled card.
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = AppTheme.accentColor1.withValues(alpha: 0.52 * fade);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(0.6),
        Radius.circular(borderRadius),
      ),
      rimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _SettleRipplePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.borderRadius != borderRadius;
}
