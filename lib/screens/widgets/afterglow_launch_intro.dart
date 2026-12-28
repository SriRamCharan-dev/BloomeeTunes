import 'dart:math' as math;

import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Seamless obsidian boot screen shown while the audio engine & DB start up,
/// replacing the old blue spinner so the handoff into [AfterglowLaunchIntro]
/// feels like a single continuous cinematic opening.
class AfterglowBootSplash extends StatefulWidget {
  final ValueNotifier<String> stage;
  const AfterglowBootSplash({super.key, required this.stage});

  @override
  State<AfterglowBootSplash> createState() => _AfterglowBootSplashState();
}

class _AfterglowBootSplashState extends State<AfterglowBootSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.themeColor,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-0.45, -0.35),
                radius: 1.2,
                colors: [Color(0x5588344F), Colors.transparent],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.6, -0.5),
                radius: 1.1,
                colors: [Color(0x45462F78), Colors.transparent],
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, __) => CustomPaint(
                    size: const Size(86, 86),
                    painter: _LaunchWavePainter(
                      progress: 0.36 + 0.08 * _pulse.value,
                      isBootLoop: true,
                      pulsePhase: _pulse.value,
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                ValueListenableBuilder<String>(
                  valueListenable: widget.stage,
                  builder: (_, label, __) => Text(
                    label,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.1,
                      color: AppTheme.mutedColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Netflix-style cinematic cold-launch animation for Bloomee's 5-bar wave mark.
///
/// Plays once over the already-mounted app and removes itself completely when
/// done so zero ongoing rendering overhead remains during playback:
/// 1. **0–340ms:** Staggered vertical strike of the 5 glowing rose-petal bars
/// 2. **340–840ms:** Warm obsidian rose/indigo flare + crisp `bloomee.` reveal
/// 3. **840–1500ms:** Chromatic ribbon zoom-through — bars stretch into soft
///    prismatic light streams and part apart while the dark stage melts away,
///    flying you straight into the live **Listen Now** screen!
class AfterglowLaunchIntro extends StatefulWidget {
  final Widget child;
  const AfterglowLaunchIntro({super.key, required this.child});

  @override
  State<AfterglowLaunchIntro> createState() => _AfterglowLaunchIntroState();
}

class _AfterglowLaunchIntroState extends State<AfterglowLaunchIntro>
    with SingleTickerProviderStateMixin {
  static bool _playedOnce = false;
  late final AnimationController _controller;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _visible = false);
        }
      });

    if (!_playedOnce) {
      _playedOnce = true;
      _visible = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (MediaQuery.disableAnimationsOf(context)) {
          setState(() => _visible = false);
        } else {
          _controller.forward();
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return widget.child;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value;
                  // Hold dark backdrop solidly until the zoom-through begins,
                  // then melt away cleanly over the last 36%.
                  final bgOpacity = t < 0.62
                      ? 1.0
                      : (1.0 -
                              Curves.easeInOutCubic
                                  .transform(((t - 0.62) / 0.38).clamp(0.0, 1.0)))
                          .clamp(0.0, 1.0);

                  // Wordmark fades in during hold, then gently zooms out.
                  final wordOpacity = t < 0.24
                      ? 0.0
                      : t < 0.42
                          ? Curves.easeOut.transform((t - 0.24) / 0.18)
                          : t < 0.62
                              ? 1.0
                              : (1.0 - (t - 0.62) / 0.16).clamp(0.0, 1.0);

                  // Subtle ambient glow swell behind the bars.
                  final glowIntensity = t < 0.56
                      ? Curves.easeOutCubic.transform((t / 0.56).clamp(0.0, 1.0))
                      : (1.0 - ((t - 0.56) / 0.44).clamp(0.0, 1.0));

                  // Wave canvas expands massively toward camera in final phase.
                  final zoomT = t < 0.56
                      ? 0.0
                      : Curves.easeInCubic
                          .transform(((t - 0.56) / 0.44).clamp(0.0, 1.0));
                  final scale = 1.0 + zoomT * 5.2;

                  return Opacity(
                    opacity: bgOpacity,
                    child: ColoredBox(
                      color: AppTheme.themeColor,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Expanding rose + indigo cinematic halo
                          Opacity(
                            opacity: (0.25 + 0.75 * glowIntensity).clamp(0.0, 1.0),
                            child: const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  center: Alignment(0.0, -0.04),
                                  radius: 0.95,
                                  colors: [
                                    Color(0x9988344F),
                                    Color(0x55462F78),
                                    Colors.transparent,
                                  ],
                                  stops: [0.0, 0.42, 1.0],
                                ),
                              ),
                            ),
                          ),
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Transform.scale(
                                  scale: scale,
                                  child: CustomPaint(
                                    size: const Size(116, 116),
                                    painter: _LaunchWavePainter(
                                      progress: t,
                                      isBootLoop: false,
                                      pulsePhase: 0.0,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Opacity(
                                  opacity: wordOpacity,
                                  child: Transform.translate(
                                    offset: Offset(0, (1 - wordOpacity) * 10),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'bloomee',
                                          style: TextStyle(
                                            fontFamily: 'Unageo',
                                            fontSize: 30,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -1.1,
                                            color: AppTheme.primaryColor1,
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                        Text(
                                          '.',
                                          style: TextStyle(
                                            fontFamily: 'Unageo',
                                            fontSize: 30,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.accentColor1,
                                            decoration: TextDecoration.none,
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
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LaunchWavePainter extends CustomPainter {
  final double progress;
  final bool isBootLoop;
  final double pulsePhase;

  const _LaunchWavePainter({
    required this.progress,
    required this.isBootLoop,
    required this.pulsePhase,
  });

  // Symmetrical 5-bar wave coordinates (matching the new launcher icon)
  static const _bars = <(double x, double y1, double y2, double stagger, Color ribbonTint)>[
    (3.0, 10.0, 14.0, 0.14, Color(0xFFDAD1FF)), // lavender ribbon edge
    (7.5, 6.0, 18.0, 0.07, Color(0xFFFFB2BE)), // rose petal
    (12.0, 2.0, 22.0, 0.00, Color(0xFFFFF4F8)), // white-rose core
    (16.5, 6.0, 18.0, 0.07, Color(0xFFFF93B7)), // warm pink
    (21.0, 10.0, 14.0, 0.14, Color(0xFFDAD1FF)), // lavender ribbon edge
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final strokeW = 2.15 * s;

    // Zoom-through ribbon phase (Netflix-style vertical stretch & parting)
    final zoomT = (!isBootLoop && progress > 0.56)
        ? Curves.easeInCubic.transform(((progress - 0.56) / 0.44).clamp(0.0, 1.0))
        : 0.0;

    for (var i = 0; i < _bars.length; i++) {
      final (bx, y1, y2, stagger, ribbonTint) = _bars[i];
      final barX = bx * s;
      final cy = 12.0 * s;
      final halfH = ((y2 - y1) * 0.5) * s;

      double grow;
      double driftX = 0;
      double stretchY = 1.0;
      double alpha = 1.0;

      if (isBootLoop) {
        final wave = math.sin((pulsePhase * math.pi) + i * 0.72);
        grow = 0.72 + 0.28 * wave.abs();
      } else {
        final localT = ((progress - stagger) / 0.20).clamp(0.0, 1.0);
        grow = AfterglowMotion.easeGlass.transform(localT);

        // Gentle breathing swell during hold (0.28 – 0.56)
        if (progress > 0.28 && progress <= 0.56) {
          final holdT = (progress - 0.28) / 0.28;
          stretchY = 1.0 + 0.08 * math.sin(holdT * math.pi * 2 + i * 0.55);
        }

        // Netflix-style parting & vertical ribbon elongation on exit
        if (zoomT > 0) {
          final fromCenter = (i - 2).toDouble();
          driftX = fromCenter * zoomT * size.width * 0.28;
          stretchY = 1.0 + zoomT * (3.8 + (2 - fromCenter.abs()) * 1.4);
          alpha = (1.0 - zoomT * 0.85).clamp(0.0, 1.0);
        }
      }

      if (grow <= 0.01 || alpha <= 0.01) continue;

      final drawnHalf = halfH * grow * stretchY;
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(barX + driftX, cy),
          width: strokeW * (1.0 + zoomT * 0.35),
          height: math.max(strokeW, drawnHalf * 2),
        ),
        Radius.circular(strokeW),
      );

      // Soft chromatic glow halo behind each bar
      final glowColor =
          Color.lerp(AppTheme.accentGlow, ribbonTint, zoomT * 0.65)!
              .withValues(alpha: (0.48 + 0.24 * zoomT) * alpha);
      canvas.drawRRect(
        rect,
        Paint()
          ..color = glowColor
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4.5 + zoomT * 7.0),
      );

      // Crisp gradient ribbon fill (#FFF8FC top -> #FFB2BE bottom -> prismatic on exit)
      final bottomColor =
          Color.lerp(AppTheme.accentColor1, ribbonTint, zoomT * 0.85)!;
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFFFF8FC).withValues(alpha: alpha),
            bottomColor.withValues(alpha: alpha),
          ],
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LaunchWavePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.isBootLoop != isBootLoop ||
      oldDelegate.pulsePhase != pulsePhase;
}
