import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:palette_generator/palette_generator.dart';

/// Afterglow dynamic ambient field colors.
@immutable
class AmbientPalette {
  final Color glow;
  final Color spill;
  final Color? progressTint;

  const AmbientPalette({
    required this.glow,
    required this.spill,
    this.progressTint,
  });

  /// Default Eclipse Theory palette from Afterglow `src/App.tsx`.
  static const eclipse = AmbientPalette(
    glow: Color(0xFF88344F),
    spill: Color(0xFF462F78),
    progressTint: Color(0xFFC98F9E),
  );

  /// Fallback jewel-tone palettes matching Afterglow's 6 track moods.
  static const presets = <AmbientPalette>[
    AmbientPalette(glow: Color(0xFF88344F), spill: Color(0xFF462F78)), // Eclipse Theory
    AmbientPalette(glow: Color(0xFF6C3D9E), spill: Color(0xFF323C88)), // After Midnight
    AmbientPalette(glow: Color(0xFF245F87), spill: Color(0xFF2A397F)), // Liquid State
    AmbientPalette(glow: Color(0xFF873C25), spill: Color(0xFF6B2440)), // Red Horizon
    AmbientPalette(glow: Color(0xFF426729), spill: Color(0xFF235850)), // Evergreen
    AmbientPalette(glow: Color(0xFF853377), spill: Color(0xFF45348C)), // Ultraviolet
  ];

  /// Single muted, legible color derived from the cover for the mobile
  /// playback line progress fill.
  Color get resolvedProgressTint => progressTint ?? tuneProgressTint(glow);

  static AmbientPalette lerp(AmbientPalette a, AmbientPalette b, double t) =>
      AmbientPalette(
        glow: Color.lerp(a.glow, b.glow, t)!,
        spill: Color.lerp(a.spill, b.spill, t)!,
        progressTint:
            Color.lerp(a.resolvedProgressTint, b.resolvedProgressTint, t),
      );

  /// Tunes a cover swatch into a calm, muted accent readable on dark ambient
  /// backgrounds. Greyscale covers stay soft neutral silver.
  static Color tuneProgressTint(Color raw) {
    final hsl = HSLColor.fromColor(raw);
    if (hsl.saturation < 0.12) {
      return const Color(0xFFD5D2DC);
    }
    final sat = (hsl.saturation * 0.62).clamp(0.24, 0.46);
    final light = hsl.lightness.clamp(0.64, 0.74);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  /// Normalizes any artwork swatch into Afterglow's rich, deep jewel-tone
  /// range so bright/white covers never wash out the UI and dark covers never
  /// disappear into black.
  static Color tuneGlow(Color raw, {required bool isSpill}) {
    final hsl = HSLColor.fromColor(raw);
    final sat = hsl.saturation.clamp(isSpill ? 0.38 : 0.40, 0.72);
    final light = hsl.lightness.clamp(isSpill ? 0.24 : 0.28, isSpill ? 0.36 : 0.40);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  /// Derives a complementary spill hue when the artwork only exposes one
  /// dominant color (mirroring Eclipse's rose + indigo pairing).
  static Color deriveSpill(Color glow) {
    final hsl = HSLColor.fromColor(glow);
    final double offset;
    if (hsl.hue < 45 || hsl.hue > 345) {
      offset = -42;
    } else if (hsl.hue >= 240 && hsl.hue <= 345) {
      offset = -80;
    } else {
      offset = 48;
    }
    final shiftedHue = (hsl.hue + offset) % 360;
    return HSLColor.fromAHSL(
      1.0,
      shiftedHue < 0 ? shiftedHue + 360 : shiftedHue,
      (hsl.saturation * 0.92).clamp(0.40, 0.68),
      0.32,
    ).toColor();
  }
}

/// Shared cache so switching between Home and Player never re-extracts the
/// same album cover palette.
class AmbientPaletteCache {
  static final Map<String, AmbientPalette> _cache = {};

  static AmbientPalette? get(String key) => _cache[key];

  static Future<AmbientPalette> resolve(
    String imageUrl, {
    String? fallbackUrl,
    void Function(VoidCallback cancel)? onCancelReady,
  }) async {
    final key = imageUrl.isNotEmpty ? imageUrl : (fallbackUrl ?? '');
    if (key.isEmpty) return AmbientPalette.eclipse;
    final cached = _cache[key];
    if (cached != null) return cached;

    try {
      final provider = ResizeImage.resizeIfNeeded(
        96,
        96,
        getImageProviderSync(imageUrl, fallbackUrl: fallbackUrl),
      );
      final completer = Completer<ImageInfo?>();
      final stream = provider.resolve(const ImageConfiguration());
      Timer? timer;
      late final ImageStreamListener listener;
      void finish(ImageInfo? info) {
        timer?.cancel();
        stream.removeListener(listener);
        if (!completer.isCompleted) {
          completer.complete(info);
        } else {
          info?.dispose();
        }
      }

      listener = ImageStreamListener(
        (info, _) => finish(info),
        onError: (_, __) => finish(null),
      );
      timer = Timer(const Duration(seconds: 4), () => finish(null));
      onCancelReady?.call(() => finish(null));
      stream.addListener(listener);
      final info = await completer.future;
      if (info == null) return AmbientPalette.eclipse;
      final PaletteGenerator palette;
      try {
        palette = await PaletteGenerator.fromImage(
          info.image,
          maximumColorCount: 12,
        );
      } finally {
        info.dispose();
      }

      final primaryRaw = palette.vibrantColor?.color ??
          palette.dominantColor?.color ??
          palette.mutedColor?.color ??
          palette.darkVibrantColor?.color;

      if (primaryRaw == null) return AmbientPalette.eclipse;

      final glow = AmbientPalette.tuneGlow(primaryRaw, isSpill: false);

      // Pick a secondary swatch with meaningful hue separation for the top-right spill.
      final glowHue = HSLColor.fromColor(glow).hue;
      Color? secondaryRaw;
      double bestScore = -1;
      for (final swatch in palette.paletteColors) {
        final hsl = HSLColor.fromColor(swatch.color);
        if (hsl.saturation < 0.18 || hsl.lightness < 0.12 || hsl.lightness > 0.85) {
          continue;
        }
        final diff = _hueDistance(glowHue, hsl.hue);
        if (diff >= 22) {
          final score = diff * 0.5 + hsl.saturation * 45 + math.min(swatch.population, 120) * 0.1;
          if (score > bestScore) {
            bestScore = score;
            secondaryRaw = swatch.color;
          }
        }
      }

      final spill = secondaryRaw != null
          ? AmbientPalette.tuneGlow(secondaryRaw, isSpill: true)
          : AmbientPalette.deriveSpill(glow);

      final progressRaw = palette.mutedColor?.color ??
          palette.lightMutedColor?.color ??
          primaryRaw;
      final progressTint = AmbientPalette.tuneProgressTint(progressRaw);

      final result = AmbientPalette(
        glow: glow,
        spill: spill,
        progressTint: progressTint,
      );
      if (_cache.length > 64) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = result;
      return result;
    } catch (_) {
      return AmbientPalette.eclipse;
    }
  }

  static double _hueDistance(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }
}

/// Exact Flutter translation of Afterglow's `AmbientField`:
/// ```css
/// background:
///   linear-gradient(180deg, #0b090e09, #0b090e78 69%, #0b090e25),
///   radial-gradient(ellipse at 88% 5%, var(--ambient-spill) 0%, transparent 55%),
///   radial-gradient(ellipse at 15% 17%, var(--ambient-glow) 0%, transparent 62%),
///   radial-gradient(ellipse at 45% 113%, var(--ambient-glow) 0%, transparent 55%);
/// ```
/// Smoothly transitions both colors over 1000ms whenever the track changes.
class AmbientField extends StatefulWidget {
  final String? imageUrl;
  final String? fallbackUrl;
  final AmbientPalette? palette;
  final bool followPlayer;
  final double intensity;

  const AmbientField({
    super.key,
    this.imageUrl,
    this.fallbackUrl,
    this.palette,
    this.followPlayer = false,
    this.intensity = 1.0,
  });

  @override
  State<AmbientField> createState() => _AmbientFieldState();
}

class _AmbientFieldState extends State<AmbientField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  AmbientPalette _from = AmbientPalette.eclipse;
  AmbientPalette _to = AmbientPalette.eclipse;
  StreamSubscription<MediaItem?>? _mediaSub;
  VoidCallback? _cancelResolve;
  String? _lastKey;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
      value: 1.0,
    );
    if (widget.palette != null) {
      _from = widget.palette!;
      _to = widget.palette!;
    } else if (widget.followPlayer) {
      _subscribeToPlayer();
    } else if (widget.imageUrl != null && widget.imageUrl!.isNotEmpty) {
      _resolveUrl(widget.imageUrl!, fallbackUrl: widget.fallbackUrl);
    }
  }

  void _subscribeToPlayer() {
    BloomeePlayerCubit? cubit;
    try {
      cubit = context.read<BloomeePlayerCubit>();
    } catch (_) {
      return;
    }
    final player = cubit.bloomeePlayer;
    _handleMediaItem(player.mediaItem.valueOrNull);
    _mediaSub = player.mediaItem.listen(_handleMediaItem);
  }

  void _handleMediaItem(MediaItem? item) {
    if (!mounted) return;
    final art = item?.artUri?.toString() ?? '';
    if (art.isEmpty) {
      _transitionTo(AmbientPalette.eclipse);
      return;
    }
    _resolveUrl(art);
  }

  @override
  void didUpdateWidget(covariant AmbientField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.palette != null && widget.palette != oldWidget.palette) {
      _transitionTo(widget.palette!);
    } else if (!widget.followPlayer &&
        (widget.imageUrl != oldWidget.imageUrl ||
            widget.fallbackUrl != oldWidget.fallbackUrl)) {
      if (widget.imageUrl != null && widget.imageUrl!.isNotEmpty) {
        _resolveUrl(widget.imageUrl!, fallbackUrl: widget.fallbackUrl);
      } else {
        _transitionTo(AmbientPalette.eclipse);
      }
    }
  }

  Future<void> _resolveUrl(String url, {String? fallbackUrl}) async {
    final key = '$url|$fallbackUrl';
    if (key == _lastKey) return;
    _lastKey = key;
    _cancelResolve?.call();
    _cancelResolve = null;
    final cached = AmbientPaletteCache.get(url);
    if (cached != null) {
      _transitionTo(cached);
      return;
    }
    final gen = ++_generation;
    final resolved = await AmbientPaletteCache.resolve(
      url,
      fallbackUrl: fallbackUrl,
      onCancelReady: (cancel) {
        if (gen == _generation) _cancelResolve = cancel;
      },
    );
    if (!mounted || gen != _generation) return;
    _cancelResolve = null;
    _transitionTo(resolved);
  }

  void _transitionTo(AmbientPalette target) {
    if (_to.glow == target.glow && _to.spill == target.spill) return;
    final current = _currentPalette();
    setState(() {
      _from = current;
      _to = target;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
    } else {
      _controller.forward(from: 0);
    }
  }

  AmbientPalette _currentPalette() => AmbientPalette.lerp(
        _from,
        _to,
        Curves.easeInOut.transform(_controller.value),
      );

  @override
  void dispose() {
    _generation++;
    _cancelResolve?.call();
    _cancelResolve = null;
    _mediaSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final palette = _currentPalette();
              return CustomPaint(
                painter: _AmbientFieldPainter(
                  glow: palette.glow,
                  spill: palette.spill,
                  intensity: widget.intensity,
                ),
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _AmbientFieldPainter extends CustomPainter {
  final Color glow;
  final Color spill;
  final double intensity;

  const _AmbientFieldPainter({
    required this.glow,
    required this.spill,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // Base obsidian midnight (#0B090E)
    canvas.drawRect(rect, Paint()..color = const Color(0xFF0B090E));

    final scale = math.max(size.width, size.height);
    final k = intensity.clamp(0.0, 1.0);

    // 1. Top-left primary glow: ellipse at 15% 17%, glow 0% -> transparent 62%
    _drawEllipseGlow(
      canvas: canvas,
      size: size,
      center: Offset(size.width * 0.15, size.height * 0.17),
      rx: scale * 0.65,
      ry: size.height * 0.50,
      color: glow.withValues(alpha: 1.0 * k),
    );

    // 2. Top-right secondary spill: ellipse at 88% 5%, spill 0% -> transparent 55%
    _drawEllipseGlow(
      canvas: canvas,
      size: size,
      center: Offset(size.width * 0.88, size.height * 0.06),
      rx: scale * 0.58,
      ry: size.height * 0.45,
      color: spill.withValues(alpha: 0.96 * k),
    );

    // 3. Bottom-center ambient pool: ellipse at 45% 113%, glow 0% -> transparent 55%
    _drawEllipseGlow(
      canvas: canvas,
      size: size,
      center: Offset(size.width * 0.45, size.height * 1.06),
      rx: scale * 0.62,
      ry: size.height * 0.46,
      color: glow.withValues(alpha: 0.92 * k),
    );

    // 4. Vertical obsidian wash matching linear-gradient(180deg,#0b090e09,#0b090e78 69%,#0b090e25)
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x090B090E),
            Color(0x660B090E),
            Color(0x220B090E),
          ],
          stops: [0.0, 0.69, 1.0],
        ).createShader(rect),
    );
  }

  void _drawEllipseGlow({
    required Canvas canvas,
    required Size size,
    required Offset center,
    required double rx,
    required double ry,
    required Color color,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(rx / math.max(ry, 1.0), 1.0);
    final shader = RadialGradient(
      colors: [color, color.withValues(alpha: 0.0)],
      stops: const [0.0, 1.0],
    ).createShader(Rect.fromCircle(center: Offset.zero, radius: ry));
    canvas.drawCircle(Offset.zero, ry, Paint()..shader = shader);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AmbientFieldPainter oldDelegate) =>
      oldDelegate.glow != glow ||
      oldDelegate.spill != spill ||
      oldDelegate.intensity != intensity;
}
