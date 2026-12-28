import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Only for floating controls. Children are painted after the optical pass.
class LiquidSurface extends StatefulWidget {
  const LiquidSurface({super.key, required this.child});
  final Widget child;
  static final reduceTransparency = ValueNotifier(false);
  static const preferenceKey = 'ui.reduceTransparency';
  @override
  State<LiquidSurface> createState() => _LiquidSurfaceState();
}

class _LiquidSurfaceState extends State<LiquidSurface> {
  static Future<ui.FragmentProgram>? _program;
  ui.FragmentShader? _lens;
  Alignment _touch = Alignment.center;
  int? _pointer;

  @override
  void initState() {
    super.initState();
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
    _lens?.dispose();
    super.dispose();
  }

  void _light(PointerEvent event) {
    if (_pointer != event.pointer || !mounted) return;
    final size = context.size;
    if (size == null || size.isEmpty) return;
    final p = event.localPosition;
    setState(() => _touch = Alignment((2 * p.dx / size.width - 1).clamp(-1, 1),
        (2 * p.dy / size.height - 1).clamp(-1, 1)));
  }

  void _release(PointerEvent e) {
    if (_pointer == e.pointer) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) {
    final contrast = MediaQuery.highContrastOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    const shape = StadiumBorder();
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
                  : Duration(milliseconds: active ? 95 : 280),
              curve: Curves.easeOutCubic,
              scale: active && !reduce ? 1.012 : 1,
              child: DecoratedBox(
                decoration: const ShapeDecoration(shape: shape, shadows: [
                  BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 15,
                      offset: Offset(0, 5)),
                ]),
                child: ClipPath(
                  clipper: const ShapeBorderClipper(shape: shape),
                  child: Stack(fit: StackFit.passthrough, children: [
                    // Use one optical pass. A composed blur can expose a
                    // downsampled texture instead of the original backdrop.
                    if (lens == null)
                      Positioned.fill(
                          child: BackdropFilter(
                        enabled: !solid,
                        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                        child: const SizedBox.expand(),
                      ))
                    else
                      Positioned.fill(
                          child: _LensBounds(
                        shader: lens,
                        ratio: MediaQuery.devicePixelRatioOf(context),
                        child: BackdropFilter(
                            filter: ui.ImageFilter.shader(lens),
                            child: const SizedBox.expand()),
                      )),
                    DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: ShapeDecoration(
                          shape: StadiumBorder(
                              side: BorderSide(
                                  color: contrast
                                      ? Colors.white
                                      : active
                                          ? const Color(0x68FFFFFF)
                                          : const Color(0x38FFFFFF),
                                  width: contrast ? 1.6 : 0.8))),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: contrast
                                ? Colors.black
                                : opaque
                                    ? const Color(0xFF242532)
                                    : null,
                            gradient: solid
                                ? null
                                : const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                        Color(0x90363949),
                                        Color(0x86161722),
                                        Color(0x92272838)
                                      ])),
                        child: AnimatedContainer(
                          duration: reduce
                              ? Duration.zero
                              : Duration(milliseconds: active ? 65 : 300),
                          decoration: BoxDecoration(
                              gradient: RadialGradient(
                                  center: _touch,
                                  radius: 1.55,
                                  colors: [
                                active
                                    ? const Color(0x32D9EDFF)
                                    : Colors.transparent,
                                Colors.transparent
                              ])),
                          child: child,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          );
        });
  }
}

/// Impeller may supply either a clipped input or the full render target.
/// Describe the stadium in physical screen coordinates for the latter case.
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
