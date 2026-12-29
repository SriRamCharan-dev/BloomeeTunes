import 'dart:async';
import 'dart:math' as math;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Recording-reactive color set derived from [AmbientPaletteCache].
@immutable
class WrappedPalette {
  final Color glow;
  final Color spill;
  final Color accent;
  final Color rimSecondary;

  const WrappedPalette({
    required this.glow,
    required this.spill,
    required this.accent,
    required this.rimSecondary,
  });

  static const eclipse = WrappedPalette(
    glow: Color(0xFF88344F),
    spill: Color(0xFF462F78),
    accent: AppTheme.accentColor1,
    rimSecondary: Color(0xFFC4B5FD),
  );

  factory WrappedPalette.fromAmbient(AmbientPalette palette) {
    final accent = palette.resolvedProgressTint;
    final hsl = HSLColor.fromColor(palette.spill);
    final rim = hsl
        .withSaturation((hsl.saturation * 0.72).clamp(0.28, 0.56))
        .withLightness(0.76)
        .toColor();
    return WrappedPalette(
      glow: palette.glow,
      spill: palette.spill,
      accent: accent,
      rimSecondary: rim,
    );
  }

  static WrappedPalette lerp(WrappedPalette a, WrappedPalette b, double t) =>
      WrappedPalette(
        glow: Color.lerp(a.glow, b.glow, t)!,
        spill: Color.lerp(a.spill, b.spill, t)!,
        accent: Color.lerp(a.accent, b.accent, t)!,
        rimSecondary: Color.lerp(a.rimSecondary, b.rimSecondary, t)!,
      );
}

/// Live recording state injected into descendants of [RecordingReactiveScope].
@immutable
class RecordingReactiveData {
  final WrappedPalette palette;
  final audio.MediaItem? currentItem;
  final bool isPlaying;

  const RecordingReactiveData({
    this.palette = WrappedPalette.eclipse,
    this.currentItem,
    this.isPlaying = false,
  });

  String get artworkUrl => currentItem?.artUri?.toString() ?? '';
}

class _RecordingScopeInherited extends InheritedWidget {
  final RecordingReactiveData data;
  const _RecordingScopeInherited({
    required this.data,
    required super.child,
  });

  @override
  bool updateShouldNotify(covariant _RecordingScopeInherited oldWidget) =>
      oldWidget.data.palette != data.palette ||
      oldWidget.data.currentItem?.id != data.currentItem?.id ||
      oldWidget.data.isPlaying != data.isPlaying;
}

/// Subscribes safely to [BloomeePlayerCubit] (no-ops gracefully in isolated
/// tests without a player) and resolves the live [WrappedPalette] from the
/// active recording's artwork via [AmbientPaletteCache].
class RecordingReactiveScope extends StatefulWidget {
  final Widget child;
  const RecordingReactiveScope({super.key, required this.child});

  static RecordingReactiveData of(BuildContext context) {
    final found =
        context.dependOnInheritedWidgetOfExactType<_RecordingScopeInherited>();
    return found?.data ?? const RecordingReactiveData();
  }

  @override
  State<RecordingReactiveScope> createState() => _RecordingReactiveScopeState();
}

class _RecordingReactiveScopeState extends State<RecordingReactiveScope>
    with SingleTickerProviderStateMixin {
  StreamSubscription<audio.MediaItem?>? _itemSub;
  StreamSubscription<audio.PlaybackState>? _stateSub;
  VoidCallback? _cancelResolve;

  late final AnimationController _colorCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
    value: 1.0,
  );

  WrappedPalette _from = WrappedPalette.eclipse;
  WrappedPalette _to = WrappedPalette.eclipse;
  audio.MediaItem? _item;
  bool _playing = false;
  String _lastArt = '';

  @override
  void initState() {
    super.initState();
    _attachPlayer();
  }

  void _attachPlayer() {
    BloomeePlayerCubit? cubit;
    try {
      cubit = context.read<BloomeePlayerCubit>();
    } catch (_) {
      return;
    }
    final player = cubit.bloomeePlayer;
    _onItem(player.mediaItem.valueOrNull);
    _itemSub = player.mediaItem.listen(_onItem);
    _stateSub = player.playbackState.listen((s) {
      if (!mounted || _playing == s.playing) return;
      setState(() => _playing = s.playing);
    });
    _playing = player.playbackState.valueOrNull?.playing ?? false;
  }

  void _onItem(audio.MediaItem? item) {
    if (!mounted) return;
    _item = item;
    final art = item?.artUri?.toString() ?? '';
    if (art == _lastArt) {
      setState(() {});
      return;
    }
    _lastArt = art;
    _cancelResolve?.call();
    _cancelResolve = null;

    if (art.isEmpty) {
      _transitionTo(WrappedPalette.eclipse);
      return;
    }

    final cached = AmbientPaletteCache.get(art);
    if (cached != null) {
      _transitionTo(WrappedPalette.fromAmbient(cached));
      return;
    }

    AmbientPaletteCache.resolve(
      art,
      onCancelReady: (cancel) => _cancelResolve = cancel,
    ).then((resolved) {
      if (!mounted || _lastArt != art) return;
      _transitionTo(WrappedPalette.fromAmbient(resolved));
    });
  }

  void _transitionTo(WrappedPalette next) {
    final current = WrappedPalette.lerp(_from, _to, _colorCtrl.value);
    _from = current;
    _to = next;
    final reduce =
        mounted ? MediaQuery.disableAnimationsOf(context) : false;
    if (reduce) {
      _colorCtrl.value = 1.0;
      setState(() {});
    } else {
      _colorCtrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _cancelResolve?.call();
    _itemSub?.cancel();
    _stateSub?.cancel();
    _colorCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _colorCtrl,
      builder: (context, child) {
        final palette = WrappedPalette.lerp(
          _from,
          _to,
          Curves.easeInOutCubic.transform(_colorCtrl.value),
        );
        return _RecordingScopeInherited(
          data: RecordingReactiveData(
            palette: palette,
            currentItem: _item,
            isPlaying: _playing,
          ),
          child: child!,
        );
      },
      child: widget.child,
    );
  }
}

/// Subtle organic liquid caustic blobs floating behind the Wrapped deck,
/// drifting slowly when audio plays and settling calmly when paused.
class LiquidCausticBackdrop extends StatefulWidget {
  final WrappedPalette palette;
  final bool isPlaying;

  const LiquidCausticBackdrop({
    super.key,
    required this.palette,
    required this.isPlaying,
  });

  @override
  State<LiquidCausticBackdrop> createState() => _LiquidCausticBackdropState();
}

class _LiquidCausticBackdropState extends State<LiquidCausticBackdrop>
    with SingleTickerProviderStateMixin {
  AnimationController? _drift;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant LiquidCausticBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying != widget.isPlaying) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final animate = widget.isPlaying &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (animate) {
      _drift ??= AnimationController(
        vsync: this,
        duration: const Duration(seconds: 14),
      );
      if (!_drift!.isAnimating) _drift!.repeat();
    } else {
      _drift?.stop();
    }
  }

  @override
  void dispose() {
    _drift?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final drift = _drift;
    if (drift == null) {
      return CustomPaint(
        painter: _CausticPainter(palette: widget.palette, phase: 0.2),
        child: const SizedBox.expand(),
      );
    }
    return AnimatedBuilder(
      animation: drift,
      builder: (_, __) => CustomPaint(
        painter: _CausticPainter(
          palette: widget.palette,
          phase: drift.value,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _CausticPainter extends CustomPainter {
  final WrappedPalette palette;
  final double phase;
  const _CausticPainter({required this.palette, required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final theta = phase * math.pi * 2;
    void drawOrb(Offset center, double radius, Color color, double alpha) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: alpha), Colors.transparent],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    drawOrb(
      Offset(
        size.width * (0.18 + 0.12 * math.sin(theta)),
        size.height * (0.20 + 0.08 * math.cos(theta)),
      ),
      size.shortestSide * 0.62,
      palette.glow,
      0.34,
    );
    drawOrb(
      Offset(
        size.width * (0.86 + 0.09 * math.cos(theta * 0.85)),
        size.height * (0.28 + 0.10 * math.sin(theta * 0.85)),
      ),
      size.shortestSide * 0.56,
      palette.spill,
      0.28,
    );
    drawOrb(
      Offset(
        size.width * (0.48 + 0.14 * math.sin(theta + 1.4)),
        size.height * (0.84 + 0.06 * math.cos(theta + 1.2)),
      ),
      size.shortestSide * 0.58,
      palette.accent,
      0.16,
    );
  }

  @override
  bool shouldRepaint(covariant _CausticPainter old) =>
      old.phase != phase || old.palette != palette;
}

/// Parallax + gentle 3D tilt + specular sheen peaking mid-swipe across a
/// horizontal [PageView] drag.
class LiquidCardTransition extends StatelessWidget {
  final double pageOffset; // index - currentPage (0 when centered)
  final WrappedPalette palette;
  final Widget child;

  const LiquidCardTransition({
    super.key,
    required this.pageOffset,
    required this.palette,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) return child;

    final distance = pageOffset.abs().clamp(0.0, 1.0);
    final scale = 1.0 - (distance * 0.065);
    final tilt = (pageOffset * -0.075).clamp(-0.085, 0.085);
    final shiftX = pageOffset * 20.0;
    final sheen = (math.sin(distance * math.pi) * 0.09).clamp(0.0, 0.09);

    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0012)
        ..translateByDouble(shiftX, 0.0, 0.0, 1.0)
        ..rotateY(tilt)
        ..scaleByDouble(scale, scale, 1.0, 1.0),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          if (sheen > 0.01)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(-1.0 + distance * 1.4, -0.8),
                        end: Alignment(0.4 + distance * 1.4, 0.8),
                        colors: [
                          Colors.transparent,
                          palette.rimSecondary.withValues(alpha: sheen),
                          Colors.transparent,
                        ],
                        stops: const [0.2, 0.5, 0.8],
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

/// Smoothly rolling numeric readout with tabular numerals.
class FluidCounter extends StatelessWidget {
  final int value;
  final String prefix;
  final String suffix;
  final TextStyle style;
  final Duration duration;

  const FluidCounter({
    super.key,
    required this.value,
    this.prefix = '',
    this.suffix = '',
    required this.style,
    this.duration = const Duration(milliseconds: 560),
  });

  @override
  Widget build(BuildContext context) {
    final tabular = style.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      return Text('$prefix$value$suffix', style: tabular);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (_, val, __) => Text('$prefix${val.round()}$suffix', style: tabular),
    );
  }
}

/// Story-style segmented progress bar at the top of the Wrapped deck.
class LiquidProgressPillBar extends StatelessWidget {
  final int count;
  final int activeIndex;
  final double activeProgress; // 0..1
  final WrappedPalette palette;
  final ValueChanged<int>? onTapSegment;

  const LiquidProgressPillBar({
    super.key,
    required this.count,
    required this.activeIndex,
    required this.activeProgress,
    required this.palette,
    this.onTapSegment,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTapSegment == null ? null : () => onTapSegment!(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: SizedBox(
                    height: 3.5,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Colors.white.withValues(alpha: 0.16)),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: i < activeIndex
                              ? 1.0
                              : (i == activeIndex
                                  ? activeProgress.clamp(0.08, 1.0)
                                  : 0.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [palette.accent, palette.rimSecondary],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Compact live-sync pill badge with a gentle pulsing dot when audio plays.
class LiveSyncBadge extends StatelessWidget {
  final bool isDemo;
  final bool isRefreshing;
  final bool isPlaying;
  final WrappedPalette palette;

  const LiveSyncBadge({
    super.key,
    required this.isDemo,
    required this.isRefreshing,
    required this.isPlaying,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final label = isDemo
        ? 'Demo insights'
        : isRefreshing
            ? 'Syncing'
            : (isPlaying ? 'Live · Synced' : 'Live history');
    final dotColor = isDemo ? palette.rimSecondary : palette.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: dotColor.withValues(alpha: isDemo ? 0.16 : 0.12),
        border: Border.all(
          color: dotColor.withValues(alpha: 0.45),
          width: 0.85,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
              boxShadow: isPlaying && !isDemo
                  ? [
                      BoxShadow(
                        color: dotColor.withValues(alpha: 0.7),
                        blurRadius: 7,
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.25,
              color: isDemo ? const Color(0xFFE7E0FF) : AppTheme.primaryColor1,
            ),
          ),
        ],
      ),
    );
  }
}
