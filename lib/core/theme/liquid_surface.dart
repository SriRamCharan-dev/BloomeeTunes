import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Afterglow Liquid Glass surface for floating controls and panels.
///
/// Combines:
/// - Single-pass optical backdrop refraction/blur (`shaders/liquid.frag` on Impeller,
///   `ImageFilter.blur(sigma: 25)` fallback)
/// - Multi-layered directional highlights & obsidian-violet tint (`rgb(15 12 20 / .52)`)
/// - Iridescent conic-gradient `lens-rim` chromatic border (`#DAD1FF` -> `#FFC8DB` -> white)
/// - Touch-point radial light bloom with `glass-release` fade animation & spring press feedback
///
/// Children are painted after the optical pass so text/icons stay crisp.
class LiquidSurface extends StatefulWidget {
  const LiquidSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.lensRim = true,
  });

  final Widget child;

  /// Optional corner radius. When null, uses a full pill ([StadiumBorder]).
  final BorderRadius? borderRadius;

  /// Draws the subtle iridescent conic-gradient rim inspired by Afterglow `.lens-rim`.
  final bool lensRim;

  static final reduceTransparency = ValueNotifier(false);
  static const preferenceKey = 'ui.reduceTransparency';

  @override
  State<LiquidSurface> createState() => _LiquidSurfaceState();
}

class _LiquidSurfaceState extends State<LiquidSurface>
    with SingleTickerProviderStateMixin {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _lens;
  Alignment _touch = Alignment.center;
  int? _pointer;
  late final AnimationController _releaseController;

  @override
  void initState() {
    super.initState();
    _releaseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
    );
    if (ui.ImageFilter.isShaderFilterSupported) _loadLens();
  }

  Future<void> _loadLens() async {
    try {
      final program = await (_program ??=
          ui.FragmentProgram.fromAsset('shaders/liquid.frag'));
      if (mounted) setState(() => _lens = program.fragmentShader());
    } catch (e) {
      debugPrint('Using frosted navigation fallback: $e');
    }
  }

  @override
  void dispose() {
    _releaseController.dispose();
    _lens?.dispose();
    super.dispose();
  }

  void _light(PointerEvent event) {
    if (_pointer != event.pointer || !mounted) return;
    final size = context.size;
    if (size == null || size.isEmpty) return;
    final p = event.localPosition;
    setState(() => _touch = Alignment(
          (2 * p.dx / size.width - 1).clamp(-1.0, 1.0),
          (2 * p.dy / size.height - 1).clamp(-1.0, 1.0),
        ));
  }

  void _release(PointerEvent e) {
    if (_pointer == e.pointer) {
      setState(() => _pointer = null);
      if (!MediaQuery.disableAnimationsOf(context)) {
        _releaseController.forward(from: 0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final contrast = MediaQuery.highContrastOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final shape = widget.borderRadius != null
        ? RoundedRectangleBorder(borderRadius: widget.borderRadius!)
        : const StadiumBorder() as OutlinedBorder;
    final active = _pointer != null;

    return ValueListenableBuilder<bool>(
      valueListenable: LiquidSurface.reduceTransparency,
      child: widget.child,
      builder: (context, opaque, child) {
        final solid = contrast || opaque;
        final lens = solid ? null : _lens;
        return Listener(
          onPointerDown: (e) {
            if (_pointer == null) {
              _releaseController.stop();
              _pointer = e.pointer;
              _light(e);
            }
          },
          onPointerUp: _release,
          onPointerCancel: _release,
          onPointerMove: reduce ? null : _light,
          child: AnimatedScale(
            duration: reduce
                ? Duration.zero
                : Duration(milliseconds: active ? 105 : 420),
            curve: active
                ? Curves.easeOutQuad
                : const Cubic(0.18, 1.15, 0.30, 1.0),
            scale: active && !reduce ? 0.972 : 1,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: shape,
                shadows: const [
                  BoxShadow(
                    color: Color(0x47000000),
                    blurRadius: 28,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: ClipPath(
                clipper: ShapeBorderClipper(shape: shape),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    // Single optical pass. A composed blur can expose a
                    // downsampled texture instead of the original backdrop.
                    if (lens == null)
                      Positioned.fill(
                        child: BackdropFilter(
                          enabled: !solid,
                          filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                          child: const SizedBox.expand(),
                        ),
                      )
                    else
                      Positioned.fill(
                        child: _LensBounds(
                          shader: lens,
                          ratio: MediaQuery.devicePixelRatioOf(context),
                          child: BackdropFilter(
                            filter: ui.ImageFilter.shader(lens),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    // Obsidian-violet tint + directional specular glass highlights
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: contrast
                            ? Colors.black
                            : opaque
                                ? const Color(0xFF1A1522)
                                : const Color(0x850F0C14),
                        gradient: solid
                            ? null
                            : const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color(0x18FFFFFF),
                                  Color(0x05FFFFFF),
                                  Color(0x12FFFFFF),
                                ],
                                stops: [0.0, 0.45, 1.0],
                              ),
                      ),
                      child: Stack(
                        fit: StackFit.passthrough,
                        children: [
                          if (!solid)
                            const Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: Alignment(-0.92, -1.35),
                                      radius: 1.25,
                                      colors: [
                                        Color(0x36FFFFFF),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (!solid)
                            const Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: Alignment(0.84, 1.65),
                                      radius: 1.0,
                                      colors: [
                                        Color(0x1EFFFFFF),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // Touch-point light bloom + Afterglow glass-release flash
                          AnimatedBuilder(
                            animation: _releaseController,
                            builder: (_, __) {
                              double releaseOpacity = 0;
                              if (_releaseController.isAnimating ||
                                  (_releaseController.value > 0 &&
                                      _releaseController.value < 1)) {
                                final t = _releaseController.value;
                                releaseOpacity = t < 0.23
                                    ? ui.lerpDouble(0.32, 0.85, t / 0.23)!
                                    : ui.lerpDouble(
                                        0.85, 0.0, (t - 0.23) / 0.77)!;
                              }
                              final opacity = active ? 0.72 : releaseOpacity;
                              if (opacity <= 0.01) {
                                return const SizedBox.shrink();
                              }
                              return Positioned.fill(
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: opacity.clamp(0.0, 1.0),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: RadialGradient(
                                          center: _touch,
                                          radius: 1.25,
                                          colors: const [
                                            Color(0x55FFFFFF),
                                            Color(0x22FFC5DF),
                                            Colors.transparent,
                                          ],
                                          stops: const [0.0, 0.48, 0.82],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          // Actual control children
                          child!,
                        ],
                      ),
                    ),
                    // Crisp inner border + iridescent conic-gradient lens rim
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _LensRimPainter(
                            borderRadius: widget.borderRadius,
                            contrast: contrast,
                            active: active,
                            chromatic: !solid && widget.lensRim,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Draws Afterglow's 1px iridescent chromatic rim (`conic-gradient` from 18deg)
/// plus the subtle specular top/bottom edge highlights.
class _LensRimPainter extends CustomPainter {
  const _LensRimPainter({
    required this.borderRadius,
    required this.contrast,
    required this.active,
    required this.chromatic,
  });

  final BorderRadius? borderRadius;
  final bool contrast;
  final bool active;
  final bool chromatic;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius != null
        ? borderRadius!.toRRect(rect).deflate(0.5)
        : RRect.fromRectAndRadius(
            rect.deflate(0.5),
            Radius.circular(math.min(size.width, size.height) * 0.5),
          );

    // Base glass edge border
    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = contrast ? 1.6 : 0.9
      ..color = contrast
          ? Colors.white
          : active
              ? const Color(0x66FFFFFF)
              : const Color(0x2EFFFFFF);
    canvas.drawRRect(rrect, basePaint);

    if (!chromatic) return;

    // Chromatic conic gradient matching CSS `.lens-rim`
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..shader = const SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        transform: GradientRotation(18 * math.pi / 180),
        colors: [
          Color(0x00FFFFFF),
          Color(0x77DAD1FF), // lavender
          Color(0x00FFFFFF),
          Color(0x8FFFC8DB), // rose petal
          Color(0x00FFFFFF),
          Color(0x99FFFFFF), // white specular
          Color(0x00FFFFFF),
          Color(0x66FFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: [0.0, 0.15, 0.27, 0.37, 0.53, 0.69, 0.83, 0.94, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, rimPaint);

    // Top specular edge line (inset 0 1px 0 rgb(255 255 255 / .38))
    final inset = rrect.outerRect.height * 0.5;
    final leftX = borderRadius != null
        ? borderRadius!.topLeft.x.clamp(8.0, size.width * 0.45)
        : inset.clamp(8.0, size.width * 0.45);
    final rightX = size.width -
        (borderRadius != null
            ? borderRadius!.topRight.x.clamp(8.0, size.width * 0.45)
            : inset.clamp(8.0, size.width * 0.45));
    if (rightX > leftX) {
      final topSheen = Paint()
        ..strokeWidth = 1.0
        ..shader = const LinearGradient(
          colors: [
            Color(0x00FFFFFF),
            Color(0x58FFFFFF),
            Color(0x00FFFFFF),
          ],
        ).createShader(Rect.fromLTRB(leftX, 0, rightX, 2));
      canvas.drawLine(Offset(leftX, 1.0), Offset(rightX, 1.0), topSheen);
    }
  }

  @override
  bool shouldRepaint(covariant _LensRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.contrast != contrast ||
      oldDelegate.active != active ||
      oldDelegate.chromatic != chromatic;
}

/// Impeller may supply either a clipped input or the full render target.
/// Describe the rounded rect in physical screen coordinates for the latter case.
class _LensBounds extends SingleChildRenderObjectWidget {
  const _LensBounds(
      {required this.shader, required this.ratio, required super.child});
  final ui.FragmentShader shader;
  final double ratio;
  @override
  _LensBox createRenderObject(BuildContext context) => _LensBox(shader, ratio);
  @override
  void updateRenderObject(BuildContext context, _LensBox renderObject) {
    renderObject
      ..shader = shader
      ..ratio = ratio
      ..markNeedsPaint();
  }
}

class _LensBox extends RenderProxyBox {
  _LensBox(this.shader, this.ratio);
  ui.FragmentShader shader;
  double ratio;
  @override
  void paint(PaintingContext context, Offset offset) {
    final origin = localToGlobal(Offset.zero) * ratio;
    shader
      ..setFloat(2, origin.dx)
      ..setFloat(3, origin.dy)
      ..setFloat(4, size.width * ratio)
      ..setFloat(5, size.height * ratio);
    super.paint(context, offset);
  }
}
