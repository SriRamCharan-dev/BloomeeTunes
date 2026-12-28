import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayPauseButton extends StatelessWidget {
  final double size;
  final VoidCallback? onPlay;
  final VoidCallback? onPause;
  final bool isPlaying, silver;
  const PlayPauseButton({
    super.key,
    this.size = 60,
    this.silver = false,
    this.onPlay,
    this.onPause,
    this.isPlaying = false,
  });

  void _togglePlayPause() {
    if (isPlaying) {
      onPause?.call();
    } else {
      onPlay?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return AfterglowPressSurface(
      onTap: _togglePlayPause,
      pressScale: 0.90,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: silver
            ? AppTheme.glassPill(radius: 999, active: isPlaying)
            : BoxDecoration(
                shape: BoxShape.circle,
                color: isPlaying ? AppTheme.accentColor1 : Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: (isPlaying ? AppTheme.accentColor1 : Colors.white)
                        .withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
        width: size,
        height: size,
        child: Center(
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              return ScaleTransition(
                scale: Tween<double>(begin: 0.82, end: 1.0).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
                child: FadeTransition(
                  opacity: animation,
                  child: child,
                ),
              );
            },
            child: isPlaying
                ? Icon(
                    FontAwesome.pause_solid,
                    key: const ValueKey('pause'),
                    size: size * 0.42,
                    color: silver ? Colors.white : AppTheme.themeColor,
                  )
                : Icon(
                    MingCute.play_fill,
                    key: const ValueKey('play'),
                    size: size * 0.46,
                    color: silver ? Colors.white : AppTheme.themeColor,
                  ),
          ),
        ),
      ),
    );
  }
}
