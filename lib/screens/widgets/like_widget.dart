import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';

/// Afterglow heart button with pop bounce, expanding pink ripple ring,
/// and 6 radiating sparkles when liked.
class LikeBtnWidget extends StatefulWidget {
  final bool isLiked;
  final bool isPlaying;
  final double iconSize;
  final VoidCallback? onLiked;
  final VoidCallback? onDisliked;
  const LikeBtnWidget({
    super.key,
    this.isLiked = false,
    this.isPlaying = false,
    this.iconSize = 50,
    this.onLiked,
    this.onDisliked,
  });

  @override
  State<LikeBtnWidget> createState() => _LikeBtnWidgetState();
}

class _LikeBtnWidgetState extends State<LikeBtnWidget>
    with SingleTickerProviderStateMixin {
  static const _sparks = <Offset>[
    Offset(-15, -10),
    Offset(-4, -17),
    Offset(12, -13),
    Offset(17, 4),
    Offset(8, 15),
    Offset(-13, 12),
  ];

  late final AnimationController _sparkController;
  bool _animatingLike = false;

  @override
  void initState() {
    super.initState();
    _sparkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
  }

  @override
  void dispose() {
    _sparkController.dispose();
    super.dispose();
  }

  void _handleTap() {
    final nextLiked = !widget.isLiked;
    _animatingLike = nextLiked;
    if (!MediaQuery.disableAnimationsOf(context)) {
      _sparkController.forward(from: 0);
    }
    if (widget.isLiked) {
      widget.onDisliked?.call();
    } else {
      widget.onLiked?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final iconColor =
        widget.isLiked ? AppTheme.accentColor1 : AppTheme.primaryColor1;

    return SizedBox(
      width: (widget.iconSize + 20).clamp(44.0, 72.0),
      height: (widget.iconSize + 20).clamp(44.0, 72.0),
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (!reduce)
            AnimatedBuilder(
              animation: _sparkController,
              builder: (_, __) {
                final t = _sparkController.value;
                if (!_animatingLike || t <= 0 || t >= 1) {
                  return const SizedBox.shrink();
                }
                final eased = Curves.easeOutCubic.transform(t);
                final rippleOpacity = (1 - t) * 0.72;
                final rippleScale = 0.45 + 0.80 * eased;
                final sparkOpacity = t < 0.24 ? t / 0.24 : (1 - t) / 0.76;
                final sparkScale = 0.35 + 0.30 * eased;
                return IgnorePointer(
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      Transform.scale(
                        scale: rippleScale,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppTheme.accentColor1
                                  .withValues(alpha: rippleOpacity * 0.65),
                              width: 1.4,
                            ),
                          ),
                        ),
                      ),
                      for (var i = 0; i < _sparks.length; i++)
                        Transform.translate(
                          offset: _sparks[i] * eased,
                          child: Transform.scale(
                            scale: sparkScale,
                            child: Container(
                              width: 3.4,
                              height: 3.4,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: (i.isEven
                                        ? const Color(0xFFFFE4EF)
                                        : const Color(0xFFFF93B7))
                                    .withValues(
                                        alpha: sparkOpacity.clamp(0.0, 0.95)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          AfterglowPressSurface(
            onTap: _handleTap,
            pressScale: 0.86,
            child: SizedBox(
              width: (widget.iconSize + 20).clamp(44.0, 72.0),
              height: (widget.iconSize + 20).clamp(44.0, 72.0),
              child: Center(
                child: AnimatedBuilder(
                  animation: _sparkController,
                  builder: (_, child) {
                    final t = _sparkController.value;
                    double scale = 1.0;
                    double glow = 0.0;
                    if (!reduce && t > 0 && t < 1) {
                      if (_animatingLike) {
                        if (t < 0.39) {
                          scale = 0.78 + (1.27 - 0.78) * (t / 0.39);
                          glow = t / 0.39;
                        } else if (t < 0.70) {
                          scale = 1.27 - (1.27 - 0.94) * ((t - 0.39) / 0.31);
                          glow = 1.0 - (t - 0.39) / 0.31;
                        } else {
                          scale = 0.94 + (1.0 - 0.94) * ((t - 0.70) / 0.30);
                        }
                      } else {
                        scale = t < 0.38
                            ? 1.0 - 0.20 * (t / 0.38)
                            : 0.80 + 0.20 * ((t - 0.38) / 0.62);
                      }
                    }
                    return Transform.scale(
                      scale: scale,
                      child: DecoratedBox(
                        decoration: glow > 0.01
                            ? BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: AppTheme.accentGlow
                                        .withValues(alpha: 0.55 * glow),
                                    blurRadius: 12,
                                  ),
                                ],
                              )
                            : const BoxDecoration(),
                        child: child,
                      ),
                    );
                  },
                  child: Icon(
                    widget.isLiked
                        ? AntDesign.heart_fill
                        : AntDesign.heart_outline,
                    color: iconColor,
                    size: widget.iconSize,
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
