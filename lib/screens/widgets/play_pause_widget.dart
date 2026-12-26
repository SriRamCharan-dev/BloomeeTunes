// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:flutter/material.dart';

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayPauseButton extends StatelessWidget {
  final double size;
  final VoidCallback? onPlay;
  final VoidCallback? onPause;
  final bool isPlaying;
  const PlayPauseButton({
    super.key,
    this.size = 60,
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
        : const Duration(milliseconds: 200);

    return GestureDetector(
      onTap: _togglePlayPause,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: AppTheme.glass(size / 2, selected: isPlaying, opaque: true),
        width: size,
        height: size,
        child: Center(
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              return RotationTransition(
                turns: Tween<double>(begin: 0.5, end: 1.0).animate(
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
                    size: size * 0.5,
                    color: Default_Theme.primaryColor1,
                  )
                : Icon(
                    MingCute.play_fill,
                    key: const ValueKey('play'),
                    size: size * 0.5,
                    color: Default_Theme.primaryColor1,
                  ),
          ),
        ),
      ),
    );
  }
}
