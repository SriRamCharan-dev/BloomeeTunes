import 'dart:math' as math;

import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:flutter/widgets.dart';

/// Container for the [StatefulShellRoute] branch navigators.
///
/// Combines branch preservation + keyboard-inset optimization with a fast,
/// directional liquid transition synced with the bottom navigation bar's
/// pace:
/// * Outgoing tabs clear quickly (~95ms fade + slight directional slide) and
///   flip [Offstage] immediately so a tab painted later in the [Stack] (such
///   as Search over Library) never lingers across the incoming screen.
/// * Incoming tabs arrive from the nav direction immediately on frame 0 with
///   zero delay, settling smoothly on [AfterglowMotion.easeGlass].
/// * At most one outgoing tab is ever rendered during rapid multi-tab taps,
///   and idle tabs bypass offscreen compositing completely.
class ShellBranchContainer extends StatefulWidget {
  const ShellBranchContainer({
    super.key,
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<ShellBranchContainer> createState() => _ShellBranchContainerState();
}

class _ShellBranchContainerState extends State<ShellBranchContainer>
    with SingleTickerProviderStateMixin {
  static const Duration _transitionDuration = Duration(milliseconds: 260);
  static const double _exitEndT = 0.36;

  late final AnimationController _controller;
  int? _exitingIndex;
  double _direction = 1.0;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _transitionDuration,
      value: 1.0,
    )..addStatusListener(_onAnimationStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _exitingIndex != null && mounted) {
      setState(() => _exitingIndex = null);
    }
  }

  @override
  void didUpdateWidget(covariant ShellBranchContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      // Dismiss lingering keyboard/search focus when leaving the active tab.
      FocusManager.instance.primaryFocus?.unfocus();
      final prev = oldWidget.currentIndex;
      final next = widget.currentIndex;
      _direction = next > prev ? 1.0 : -1.0;
      if (_reduceMotion) {
        _exitingIndex = null;
        _controller.value = 1.0;
      } else {
        _exitingIndex = prev;
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final noInsets = mediaQuery.copyWith(viewInsets: EdgeInsets.zero);

    return LayoutBuilder(
      builder: (context, constraints) {
        final coveredBelow = constraints.maxHeight.isFinite
            ? math.max(0.0, mediaQuery.size.height - constraints.maxHeight)
            : 0.0;
        final activeInsets = mediaQuery.viewInsets.copyWith(
          bottom: math.max(0.0, mediaQuery.viewInsets.bottom - coveredBelow),
        );
        final activeData = mediaQuery.copyWith(viewInsets: activeInsets);

        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              _buildBranch(
                index: i,
                isActive: i == widget.currentIndex,
                isExiting: i == _exitingIndex && i != widget.currentIndex,
                mediaQuery: i == widget.currentIndex ? activeData : noInsets,
                child: widget.children[i],
              ),
          ],
        );
      },
    );
  }

  Widget _buildBranch({
    required int index,
    required bool isActive,
    required bool isExiting,
    required MediaQueryData mediaQuery,
    required Widget child,
  }) {
    final animating = isActive || isExiting;
    // Keep the exact same wrapper hierarchy for every branch at all times so
    // switching tabs never unmounts/remounts a branch Navigator or loses state.
    final branchContent = IgnorePointer(
      ignoring: !isActive,
      child: TickerMode(
        enabled: isActive,
        child: MediaQuery(
          data: mediaQuery,
          child: child,
        ),
      ),
    );

    return AnimatedBuilder(
      animation: animating ? _controller : const AlwaysStoppedAnimation<double>(1.0),
      child: branchContent,
      builder: (context, builtChild) {
        if (!isActive && !isExiting) {
          return Offstage(
            offstage: true,
            child: Opacity(
              opacity: 1.0,
              child: Transform.translate(
                offset: Offset.zero,
                child: builtChild,
              ),
            ),
          );
        }

        final t = _controller.value;

        if (isExiting) {
          if (t >= _exitEndT) {
            return Offstage(
              offstage: true,
              child: Opacity(
                opacity: 0.0,
                child: Transform.translate(
                  offset: Offset.zero,
                  child: builtChild,
                ),
              ),
            );
          }
          final p = (t / _exitEndT).clamp(0.0, 1.0);
          final eased = Curves.easeOutCubic.transform(p);
          return Offstage(
            offstage: false,
            child: Opacity(
              opacity: 1.0 - eased,
              child: Transform.translate(
                offset: Offset(-_direction * 18.0 * eased, 0.0),
                child: builtChild,
              ),
            ),
          );
        }

        // Active (incoming) branch starts immediately at frame 0 with no delay.
        final opacityT = (t / 0.62).clamp(0.0, 1.0);
        final opacity = Curves.easeOutCubic.transform(opacityT);
        final slideEased = AfterglowMotion.easeGlass.transform(t);
        final dx = _direction * 22.0 * (1.0 - slideEased);
        return Offstage(
          offstage: false,
          child: Opacity(
            opacity: opacity,
            child: Transform.translate(
              offset: Offset(dx.abs() < 0.05 ? 0.0 : dx, 0.0),
              child: builtChild,
            ),
          ),
        );
      },
    );
  }
}
