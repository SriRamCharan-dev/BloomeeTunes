import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Exact Afterglow motion curves from `src/index.css` & `src/App.tsx`.
class AfterglowMotion {
  AfterglowMotion._();

  static const Curve easeGlass = Cubic(0.18, 0.96, 0.24, 1.0);
  static const Curve sheetClose = Cubic(0.22, 0.88, 0.26, 1.0);
  static const Curve liquidSpring = Cubic(0.18, 1.15, 0.30, 1.0);

  static const Duration sheetOpenDuration = Duration(milliseconds: 560);
  static const Duration sheetCloseDuration = Duration(milliseconds: 520);
  static const Duration viewArrive = Duration(milliseconds: 300);
  static const Duration desktopViewArrive = Duration(milliseconds: 380);
  static const Duration detailArrive = Duration(milliseconds: 320);
  static const Duration glyphArrive = Duration(milliseconds: 280);
  static const Duration pillSlide = Duration(milliseconds: 480);
  static const Duration queueReorder = Duration(milliseconds: 360);
  static const Duration glassRelease = Duration(milliseconds: 480);
}

/// Persisted UI preferences introduced by the Afterglow Settings tab.
class AfterglowPrefs {
  AfterglowPrefs._();

  static const String liquidQueueKey = 'ui.liquidQueueAnimations';
  static final ValueNotifier<bool> liquidQueueAnimations =
      ValueNotifier<bool>(true);
}

/// Shared anchors for the mini-player-to-Now-Playing flying cover morph.
class PlayerMorphAnchors {
  PlayerMorphAnchors._();

  static final GlobalKey miniPlayerKey = GlobalKey(debugLabel: 'miniPlayer');
  static final GlobalKey miniArtKey = GlobalKey(debugLabel: 'miniArt');
  static final GlobalKey playerArtKey = GlobalKey(debugLabel: 'playerArt');

  /// Preserves the user's vertical drag offset when releasing a swipe-down
  /// gesture so the minimize morph continues smoothly without snapping to y=0.
  static double releaseDragY = 0.0;

  static double consumeReleaseDrag() {
    final dy = releaseDragY;
    releaseDragY = 0.0;
    return dy;
  }

  /// Measured on demand inside the root Stack coordinate space.
  static Rect? rectOf(GlobalKey key, BuildContext? rootContext) {
    final ctx = key.currentContext;
    if (ctx == null || !ctx.mounted) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize || box.size.isEmpty) {
      return null;
    }
    final rootBox = rootContext?.findRenderObject() as RenderBox?;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: rootBox);
    return topLeft & box.size;
  }
}

/// Custom brand wave mark matching Afterglow's `<path d="M3 10v4m4-8v12m5-16v20m5-16v12m4-8v4"/>`.
class AfterglowWaveIcon extends StatelessWidget {
  final double size;
  final Color color;

  const AfterglowWaveIcon({
    super.key,
    this.size = 15,
    this.color = const Color(0xFFFFE2EC),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _WavePainter(color),
    );
  }
}

class _WavePainter extends CustomPainter {
  final Color color;
  const _WavePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round;
    const bars = <(double, double, double)>[
      (3, 10, 14),
      (7, 6, 18),
      (12, 2, 22),
      (17, 6, 18),
      (21, 10, 14),
    ];
    for (final (x, y1, y2) in bars) {
      canvas.drawLine(Offset(x * s, y1 * s), Offset(x * s, y2 * s), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Afterglow clean top header: subtle `bloomee.` rose eyebrow + big bold title.
class AfterglowHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const AfterglowHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 14),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AfterglowWaveIcon(size: 15, color: Color(0xFFFFE2EC)),
                    SizedBox(width: 6),
                    Text(
                      'bloomee',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        height: 1.2,
                        color: Color(0xFFFFE2EC),
                      ),
                    ),
                    Text(
                      '.',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        color: AppTheme.accentColor1,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : AfterglowMotion.detailArrive,
                  switchInCurve: AfterglowMotion.easeGlass,
                  child: Text(
                    title,
                    key: ValueKey(title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.4,
                      height: 1.12,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Interactive button with Afterglow `.liquid-interactions`:
/// touch-point radial light bloom, `press-scale: 0.965`, and `440ms glass-release` flash.
class AfterglowPressSurface extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;
  final double pressScale;
  final bool enabled;

  const AfterglowPressSurface({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.pressScale = 0.93,
    this.enabled = true,
  });

  @override
  State<AfterglowPressSurface> createState() => _AfterglowPressSurfaceState();
}

class _AfterglowPressSurfaceState extends State<AfterglowPressSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _release;
  Alignment _light = Alignment.center;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _release = AnimationController(
      vsync: this,
      duration: AfterglowMotion.glassRelease,
    );
  }

  @override
  void dispose() {
    _release.dispose();
    super.dispose();
  }

  void _updateLight(Offset localPosition) {
    final size = context.size;
    if (size == null || size.isEmpty) return;
    _light = Alignment(
      (localPosition.dx / size.width * 2 - 1).clamp(-1.0, 1.0),
      (localPosition.dy / size.height * 2 - 1).clamp(-1.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final active = widget.enabled && widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: active
          ? (d) {
              _release.stop();
              setState(() {
                _pressed = true;
                _updateLight(d.localPosition);
              });
            }
          : null,
      onTapUp: active
          ? (_) {
              setState(() => _pressed = false);
              if (!reduce) _release.forward(from: 0);
            }
          : null,
      onTapCancel: active
          ? () {
              setState(() => _pressed = false);
              if (!reduce) _release.forward(from: 0);
            }
          : null,
      onTap: active ? widget.onTap : null,
      child: AnimatedScale(
        scale: _pressed && !reduce ? widget.pressScale : 1.0,
        duration: reduce
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 110 : 420),
        curve: _pressed ? Curves.easeOutQuad : AfterglowMotion.liquidSpring,
        child: ClipRRect(
          borderRadius: widget.borderRadius,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              widget.child,
              if (!reduce)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _release,
                      builder: (_, __) {
                        double op = 0;
                        if (_pressed) {
                          op = 0.42;
                        } else if (_release.isAnimating ||
                            (_release.value > 0 && _release.value < 1)) {
                          final t = _release.value;
                          op = t < 0.24
                              ? ui.lerpDouble(0.22, 0.42, t / 0.24)!
                              : ui.lerpDouble(0.42, 0.0, (t - 0.24) / 0.76)!;
                        }
                        if (op <= 0.01) return const SizedBox.shrink();
                        return Opacity(
                          opacity: op.clamp(0.0, 1.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: _light,
                                radius: 1.35,
                                colors: const [
                                  Color(0x26FFFFFF),
                                  Color(0x14FFB2BE),
                                  Colors.transparent,
                                ],
                                stops: const [0.0, 0.45, 0.82],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Circular liquid-glass icon button matching Afterglow's `IconButton` with
/// `liquid-glass` or `glass-pill` surface and `glyph-arrive` transition.
class AfterglowIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final bool active;
  final bool glassPill;
  final bool liquidGlass;
  final Color? color;

  const AfterglowIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.size = 44,
    this.iconSize = 20,
    this.active = false,
    this.glassPill = false,
    this.liquidGlass = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final fg = color ??
        (active ? AppTheme.accentColor1 : AppTheme.primaryColor1);

    Widget content = SizedBox(
      width: size,
      height: size,
      child: Center(
        child: AnimatedSwitcher(
          duration: reduce ? Duration.zero : AfterglowMotion.glyphArrive,
          switchInCurve: AfterglowMotion.easeGlass,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.82, end: 1.0).animate(anim),
              child: child,
            ),
          ),
          child: Icon(
            icon,
            key: ValueKey(icon),
            size: iconSize,
            color: onPressed == null ? fg.withValues(alpha: 0.45) : fg,
          ),
        ),
      ),
    );

    if (liquidGlass) {
      content = LiquidSurface(
        lensRim: false,
        child: content,
      );
    } else if (glassPill) {
      content = DecoratedBox(
        decoration: AppTheme.glassPill(radius: 999, active: active),
        child: content,
      );
    } else if (active) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.08),
        ),
        child: content,
      );
    }

    Widget button = AfterglowPressSurface(
      onTap: onPressed,
      enabled: onPressed != null,
      child: content,
    );

    if (tooltip != null) {
      button = Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

/// Afterglow `glass-pill` `"See all →"` button.
class AfterglowSeeAllButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const AfterglowSeeAllButton({
    super.key,
    this.label = 'See all',
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: AppTheme.glassPill(radius: 999),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'Unageo',
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.arrow_forward_rounded,
              size: 16,
              color: Colors.white,
            ),
          ],
        ),
      ),
    );
  }
}

/// Exact Afterglow `SelectionGlass`: horizontal pill bar where a `glass-pill`
/// indicator smoothly glides to the selected option over `350ms ease-glass`.
class AfterglowSelectionPillRail extends StatefulWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry padding;

  const AfterglowSelectionPillRail({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  State<AfterglowSelectionPillRail> createState() =>
      _AfterglowSelectionPillRailState();
}

class _AfterglowSelectionPillRailState
    extends State<AfterglowSelectionPillRail> {
  final GlobalKey _rowKey = GlobalKey();
  late List<GlobalKey> _itemKeys;
  Rect? _pillRect;

  @override
  void initState() {
    super.initState();
    _itemKeys = List.generate(widget.labels.length, (_) => GlobalKey());
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant AfterglowSelectionPillRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.labels.length != widget.labels.length) {
      _itemKeys = List.generate(widget.labels.length, (_) => GlobalKey());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  void _measure() {
    if (!mounted) return;
    final idx = widget.selectedIndex;
    if (idx < 0 || idx >= _itemKeys.length) return;
    final rowBox = _rowKey.currentContext?.findRenderObject() as RenderBox?;
    final itemBox =
        _itemKeys[idx].currentContext?.findRenderObject() as RenderBox?;
    if (rowBox == null || itemBox == null || !itemBox.hasSize) return;
    final offset = itemBox.localToGlobal(Offset.zero, ancestor: rowBox);
    final rect = offset & itemBox.size;
    if (_pillRect != rect) {
      setState(() => _pillRect = rect);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : AfterglowMotion.pillSlide;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: widget.padding,
      child: Stack(
        key: _rowKey,
        children: [
          if (_pillRect != null)
            AnimatedPositioned(
              duration: dur,
              curve: AfterglowMotion.easeGlass,
              left: _pillRect!.left,
              top: _pillRect!.top,
              width: _pillRect!.width,
              height: _pillRect!.height,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: AppTheme.glassPill(radius: 999, active: true),
                ),
              ),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.labels.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _buildPill(i),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPill(int i) {
    final selected = i == widget.selectedIndex;
    return AfterglowPressSurface(
      key: _itemKeys[i],
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onSelected(i);
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.15),
          ),
          color: selected
              ? Colors.transparent
              : Colors.white.withValues(alpha: 0.05),
        ),
        child: Text(
          widget.labels[i],
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppTheme.mutedColor,
          ),
        ),
      ),
    );
  }
}

/// Exact Afterglow `Range` slider: `3px` fill track over `#FFFFFF45`,
/// crisp white circular thumb (`10px` at rest), `44px` touch target.
///
/// When [expandThumbOnDrag] is true, the handle grows to `16px` only while
/// actively dragging; setting [showOverlay] to false removes the Material halo
/// and floating value indicator.
class AfterglowRange extends StatefulWidget {
  final double value;
  final double max;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String? semanticLabel;
  final Color activeTrackColor;
  final Color inactiveTrackColor;
  final Color thumbColor;
  final bool expandThumbOnDrag;
  final bool showOverlay;

  const AfterglowRange({
    super.key,
    required this.value,
    required this.max,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.semanticLabel,
    this.activeTrackColor = Colors.white,
    this.inactiveTrackColor = const Color(0x45FFFFFF),
    this.thumbColor = Colors.white,
    this.expandThumbOnDrag = false,
    this.showOverlay = true,
  });

  @override
  State<AfterglowRange> createState() => _AfterglowRangeState();
}

class _AfterglowRangeState extends State<AfterglowRange> {
  static const double _restThumbRadius = 5.0;
  static const double _dragThumbRadius = 8.0;
  bool _dragging = false;

  void _setDragging(bool next) {
    if (_dragging == next || !mounted) return;
    setState(() => _dragging = next);
  }

  @override
  Widget build(BuildContext context) {
    final safeMax = widget.max <= 0 ? 1.0 : widget.max;
    final safeVal = widget.value.clamp(0.0, safeMax);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final targetRadius = widget.expandThumbOnDrag && _dragging
        ? _dragThumbRadius
        : _restThumbRadius;

    return Semantics(
      label: widget.semanticLabel,
      child: SizedBox(
        height: 44,
        child: Listener(
          onPointerUp: (_) => _setDragging(false),
          onPointerCancel: (_) => _setDragging(false),
          child: TweenAnimationBuilder<double>(
            duration: reduce || !widget.expandThumbOnDrag
                ? Duration.zero
                : const Duration(milliseconds: 140),
            curve: AfterglowMotion.easeGlass,
            tween: Tween<double>(end: targetRadius),
            builder: (context, thumbRadius, _) {
              return SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  activeTrackColor: widget.activeTrackColor,
                  inactiveTrackColor: widget.inactiveTrackColor,
                  thumbColor: widget.thumbColor,
                  overlayColor: widget.showOverlay
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.transparent,
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: thumbRadius,
                  ),
                  overlayShape: widget.showOverlay
                      ? const RoundSliderOverlayShape(overlayRadius: 16)
                      : SliderComponentShape.noOverlay,
                  showValueIndicator: ShowValueIndicator.never,
                  trackShape: const _EdgeToEdgeTrackShape(),
                ),
                child: Slider(
                  value: safeVal,
                  max: safeMax,
                  onChangeStart: (v) {
                    _setDragging(true);
                    widget.onChangeStart?.call(v);
                  },
                  onChanged: widget.onChanged,
                  onChangeEnd: (v) {
                    _setDragging(false);
                    widget.onChangeEnd?.call(v);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _EdgeToEdgeTrackShape extends RoundedRectSliderTrackShape {
  const _EdgeToEdgeTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final height = sliderTheme.trackHeight ?? 3.0;
    final top = offset.dy + (parentBox.size.height - height) / 2;
    return Rect.fromLTWH(offset.dx + 4, top, parentBox.size.width - 8, height);
  }
}

/// Exact Afterglow `SettingSwitch` row: `36×36` tinted icon badge, bold title,
/// muted description, and `40×24` rose pill switch (`#FFB2BE` / `#321323`).
class AfterglowSettingSwitch extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final bool checked;
  final VoidCallback onToggle;

  const AfterglowSettingSwitch({
    super.key,
    required this.icon,
    required this.label,
    required this.description,
    required this.checked,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 300);
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(16),
      pressScale: 0.985,
      onTap: () {
        HapticFeedback.selectionClick();
        onToggle();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Icon(icon, size: 18, color: AppTheme.accentColor1),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: const TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 13,
                        height: 1.32,
                        color: AppTheme.mutedColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: dur,
                curve: AfterglowMotion.easeGlass,
                width: 40,
                height: 24,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: checked
                      ? AppTheme.accentColor1
                      : const Color(0xFF2C2432),
                  border: Border.all(
                    color: checked
                        ? AppTheme.accentColor1
                        : Colors.white.withValues(alpha: 0.40),
                    width: 1,
                  ),
                ),
                child: AnimatedAlign(
                  duration: dur,
                  curve: AfterglowMotion.easeGlass,
                  alignment:
                      checked ? Alignment.centerRight : Alignment.centerLeft,
                  child: AnimatedContainer(
                    duration: dur,
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: checked ? const Color(0xFF321323) : Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Afterglow `Settings` navigation link row matching `SettingSwitch`'s exact geometry.
class AfterglowSettingLink extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final Widget? trailing;
  final VoidCallback onTap;

  const AfterglowSettingLink({
    super.key,
    required this.icon,
    required this.label,
    required this.description,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(16),
      pressScale: 0.985,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Icon(icon, size: 18, color: AppTheme.accentColor1),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 13,
                        height: 1.32,
                        color: AppTheme.mutedColor,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: Color(0x70E0D9E6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Framed Afterglow cover artwork with subtle white/14% border and shadow.
class AfterglowArtworkBox extends StatelessWidget {
  final String imageUrl;
  final String? fallbackUrl;
  final double radius;
  final double? width;
  final double? height;
  final Color borderColor;
  final List<BoxShadow>? shadows;

  const AfterglowArtworkBox({
    super.key,
    required this.imageUrl,
    this.fallbackUrl,
    this.radius = 17,
    this.width,
    this.height,
    this.borderColor = const Color(0x24FFFFFF),
    this.shadows,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor, width: 1),
        color: const Color(0xFF170F1D),
        boxShadow: shadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular((radius - 1).clamp(0.0, radius)),
        child: imageUrl.isNotEmpty
            ? LoadImageCached(
                imageUrl: imageUrl,
                fallbackUrl: fallbackUrl ?? imageUrl,
                width: width,
                height: height,
                fit: BoxFit.cover,
              )
            : const Center(
                child: Icon(
                  Icons.music_note_rounded,
                  color: Color(0x55FFFFFF),
                ),
              ),
      ),
    );
  }
}

/// Exact Afterglow `trackListStyle` container (`rounded-[19px]`, `border white/9%`,
/// `bg white/2.5%`, hairline `white/8%` dividers).
class AfterglowTrackListContainer extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  const AfterglowTrackListContainer({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: const Color(0x17FFFFFF)),
        color: const Color(0x06FFFFFF),
      ),
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              const Divider(
                height: 1,
                thickness: 0.8,
                color: Color(0x14FFFFFF),
                indent: 8,
                endIndent: 8,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Formats seconds/Duration into Afterglow's tabular `m:ss` clock format.
String afterglowClock(Duration d) {
  final total = d.inSeconds.clamp(0, 359999);
  final mins = total ~/ 60;
  final secs = (total % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

/// iOS 26-inspired origin-anchored **Liquid Bubble** morph reveal.
///
/// Expands a glossy, rounded liquid-glass droplet outward from a corner
/// [origin] (such as the top-right circular Up Next button) with:
/// - Calm, velvety liquid spring curve (`Cubic(0.24, 1.02, 0.34, 1.0)`) on open
/// - Asymmetric billowing droplet radius (tight trailing neck at the button,
///   spherical billowing leading corner) dissolving completely once settled so
///   no tall empty outer rectangle surrounds the queue content
/// - Gentle lavender/rose/white iridescent rim & radial button-origin sheen
///   that fade smoothly to `0.0` once open (zero flashy white burst)
/// - Smooth reverse retraction straight back into the source droplet on close
///
/// Zero nested [BackdropFilter]s so it stays locked at 60/120fps on mobile.
class LiquidBubbleReveal extends StatelessWidget {
  final Animation<double> animation;
  final Widget child;
  final Alignment origin;
  final double startDiameter;
  final double endRadius;

  const LiquidBubbleReveal({
    super.key,
    required this.animation,
    required this.child,
    this.origin = Alignment.topRight,
    this.startDiameter = 44.0,
    this.endRadius = 24.0,
  });

  static const Curve openCurve = Cubic(0.24, 1.02, 0.34, 1.0);
  static const Curve closeCurve = Cubic(0.26, 0.0, 0.24, 1.0);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, builtChild) {
        final raw = animation.value;
        if (raw <= 0.001) {
          return Offstage(offstage: true, child: builtChild);
        }
        final reverse = animation.status == AnimationStatus.reverse;
        final eased = reverse
            ? 1.0 - closeCurve.transform(1.0 - raw)
            : openCurve.transform(raw);
        final clamped = eased.clamp(0.0, 1.0);
        final overshoot = (eased - clamped).clamp(0.0, 0.04);
        // Transient bubble sheen: peaks mid-flight and returns strictly to 0.0
        // when settled open so NO rectangular box/border wraps Up Next.
        final pulse = math.sin(clamped * math.pi).clamp(0.0, 1.0);

        final contentOpacity = Curves.easeInOutCubic
            .transform(((clamped - 0.04) / 0.66).clamp(0.0, 1.0));
        final contentScale = ui.lerpDouble(0.88, 1.0, eased.clamp(0.0, 1.02))!;
        final bubbleShellOpacity = (clamped / 0.20).clamp(0.0, 1.0);

        return IgnorePointer(
          ignoring: raw < 0.85,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              if (w <= 0 || h <= 0) return const SizedBox.shrink();

              // When fully settled open, paint zero bubble chrome/border/clip.
              if (raw >= 0.999) {
                return builtChild!;
              }

              final startRect = origin.inscribe(
                Size.square(startDiameter),
                Offset.zero & Size(w, h),
              );
              final endRect = Offset.zero & Size(w, h);
              final rect = Rect.lerp(startRect, endRect, clamped)!;

              final maxBubble = math.min(w, h) * 0.56;
              final baseRadius = clamped <= 0.38
                  ? ui.lerpDouble(
                      startDiameter * 0.5,
                      maxBubble * 0.64,
                      clamped / 0.38,
                    )!
                  : ui.lerpDouble(
                      maxBubble * 0.64,
                      endRadius,
                      (clamped - 0.38) / 0.62,
                    )!;

              // Asymmetric droplet feel: tight neck trailing the button,
              // extra-round billowing corner leading outward diagonally.
              final neckRadius =
                  ui.lerpDouble(baseRadius * 0.72, endRadius, clamped)!;
              final leadRadius =
                  ui.lerpDouble(baseRadius * 1.18, endRadius, clamped)!;
              final borderRadius = origin.x >= 0
                  ? BorderRadius.only(
                      topRight: Radius.circular(neckRadius),
                      topLeft: Radius.circular(baseRadius),
                      bottomRight: Radius.circular(baseRadius),
                      bottomLeft: Radius.circular(leadRadius),
                    )
                  : BorderRadius.only(
                      topLeft: Radius.circular(neckRadius),
                      topRight: Radius.circular(baseRadius),
                      bottomLeft: Radius.circular(baseRadius),
                      bottomRight: Radius.circular(leadRadius),
                    );

              final rrect = borderRadius.toRRect(rect);
              final fillAlpha = 0.14 * pulse;
              final rimAlpha = (0.34 * pulse).clamp(0.0, 0.36);
              final bloomAlpha = (0.18 * pulse * (1.0 - clamped * 0.35))
                  .clamp(0.0, 0.18);

              return Transform.scale(
                scale: 1.0 + overshoot * 0.4,
                alignment: origin,
                child: Opacity(
                  opacity: bubbleShellOpacity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Subtle expanding shadow only while bubble is in motion
                      if (pulse > 0.02)
                        IgnorePointer(
                          child: CustomPaint(
                            painter: _BubbleShadowPainter(
                              rrect: rrect,
                              alpha: 0.22 * pulse,
                            ),
                          ),
                        ),
                      // Clipped bubble interior (transient glass wash + content)
                      ClipPath(
                        clipper: _RRectBubbleClipper(rrect),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (fillAlpha > 0.005)
                              IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: origin,
                                      end: -origin,
                                      colors: [
                                        const Color(0xFF1D1528)
                                            .withValues(alpha: fillAlpha * 1.2),
                                        const Color(0xFF0E0A14)
                                            .withValues(alpha: fillAlpha),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            if (bloomAlpha > 0.005)
                              IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: origin,
                                      radius: 0.65 + clamped * 0.90,
                                      colors: [
                                        const Color(0xFFFFE6F0)
                                            .withValues(alpha: bloomAlpha * 0.7),
                                        AppTheme.accentColor1
                                            .withValues(alpha: bloomAlpha * 0.3),
                                        Colors.transparent,
                                      ],
                                      stops: const [0.0, 0.42, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                            Opacity(
                              opacity: contentOpacity,
                              child: Transform.scale(
                                scale: contentScale,
                                alignment: origin,
                                child: builtChild!,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Transient iridescent bubble rim (fades to 0 once settled)
                      if (rimAlpha > 0.01)
                        IgnorePointer(
                          child: CustomPaint(
                            painter: _BubbleRimPainter(
                              rrect: rrect,
                              alpha: rimAlpha,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _RRectBubbleClipper extends CustomClipper<Path> {
  final RRect rrect;
  const _RRectBubbleClipper(this.rrect);

  @override
  Path getClip(Size size) => Path()..addRRect(rrect);

  @override
  bool shouldReclip(covariant _RRectBubbleClipper oldClipper) =>
      oldClipper.rrect != rrect;
}

class _BubbleShadowPainter extends CustomPainter {
  final RRect rrect;
  final double alpha;
  const _BubbleShadowPainter({required this.rrect, required this.alpha});

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPath = Path()..addRRect(rrect.shift(const Offset(0, 10)));
    canvas.drawPath(
      shadowPath,
      Paint()
        ..color = Colors.black.withValues(alpha: alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24),
    );
  }

  @override
  bool shouldRepaint(covariant _BubbleShadowPainter oldDelegate) =>
      oldDelegate.rrect != rrect || oldDelegate.alpha != alpha;
}

class _BubbleRimPainter extends CustomPainter {
  final RRect rrect;
  final double alpha;
  const _BubbleRimPainter({required this.rrect, required this.alpha});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = rrect.outerRect;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        transform: const GradientRotation(24 * math.pi / 180),
        colors: [
          Colors.white.withValues(alpha: 0.16 * alpha),
          const Color(0xFFDAD1FF).withValues(alpha: 0.72 * alpha),
          const Color(0xFFFFC8DB).withValues(alpha: 0.85 * alpha),
          Colors.white.withValues(alpha: 0.90 * alpha),
          Colors.white.withValues(alpha: 0.22 * alpha),
          Colors.white.withValues(alpha: 0.16 * alpha),
        ],
        stops: const [0.0, 0.20, 0.42, 0.62, 0.82, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.65), paint);
  }

  @override
  bool shouldRepaint(covariant _BubbleRimPainter oldDelegate) =>
      oldDelegate.rrect != rrect || oldDelegate.alpha != alpha;
}
