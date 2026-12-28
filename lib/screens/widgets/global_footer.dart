import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/screens/widgets/player_overlay_wrapper.dart';
import 'package:Bloomee/screens/widgets/mini_player_widget.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'dart:math' as math;
import 'package:icons_plus/icons_plus.dart';

/// Whether to show the bottom navigation bar (true) or the side rail (false).
///
/// Follows Android/Material guidance instead of a raw width cut-off:
/// - Phones and phablets (shortest side < 600dp, the `sw600dp` qualifier)
///   always get the bottom bar, in portrait AND landscape, and regardless of
///   a large "display size"/font-scale setting or foldable cover screens.
/// - Tablets (shortest side >= 600dp) get the rail.
/// - Desktop windows have no fixed device class, so they follow width:
///   below 600dp (Material "compact") they get the bottom bar.
bool _useBottomNav(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  switch (defaultTargetPlatform) {
    case TargetPlatform.windows:
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
      return size.width < 600;
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return size.shortestSide < 600;
  }
}

class GlobalFooter extends StatelessWidget {
  const GlobalFooter({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final isMobile = _useBottomNav(context);

    return PlayerOverlayWrapper(
      child: BackButtonListener(
        // FIX H-04: Back button priority order:
        // ① Navigator routes (FullscreenLyricsView, PlayerSettings, TimerView, etc.)
        // ② UpNext panel collapse
        // ③ Player overlay hide
        // ④ GoRouter shell navigation
        // ⑤ System exit
        //
        // Previously the handler short-circuited at step ③ whenever the player
        // was visible, swallowing Navigator pops and causing sub-screens to
        // appear orphaned over a hidden/collapsed player.
        onBackButtonPressed: () async {
          final overlayC = context.read<PlayerOverlayCubit>();
          final router = GoRouter.of(context);

          // ① Navigator MUST have first priority — always.
          if (router.canPop()) {
            router.pop();
            return true;
          }

          // ② Collapse UpNext panel if expanded (player must be visible).
          if (overlayC.state && overlayC.collapseUpNextPanel()) {
            return true;
          }

          // ③ Hide the player overlay.
          if (overlayC.state) {
            overlayC.hidePlayer();
            return true;
          }

          // ④ Let PopScope handle tab/exit navigation below.
          return false;
        },
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            await _handleHardwareBackPress(context);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Positioned.fill(
                child: AmbientField(followPlayer: true),
              ),
              Scaffold(
              backgroundColor: Colors.transparent,
              drawerScrimColor: Default_Theme.themeColor,
              // The shell must not resize for the keyboard: its body holds every
              // tab, so each keyboard frame would relayout all of them. The
              // active tab handles insets itself (see ShellBranchContainer).
              resizeToAvoidBottomInset: false,
              // Tabs switch instantly. A fade/scale transition here wrapped the
              // whole page in an offscreen layer for every frame of the switch,
              // which measured at 25-115ms raster frames per tab change.
              body: isMobile
                  ? navigationShell
                  : Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child:
                              VerticalNavBar(navigationShell: navigationShell),
                        ),
                        Expanded(
                          child: navigationShell,
                        ),
                      ],
                    ),
              extendBody: isMobile,
              bottomNavigationBar: DecoratedBox(
                decoration: const BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                      Colors.transparent,
                      Color(0x3D0B090E),
                      Color(0xCC0B090E)
                    ])),
                child: SafeArea(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MiniPlayerWidget(),
                      if (isMobile)
                        Container(
                          color: Colors.transparent,
                          margin: const EdgeInsets.symmetric(
                              vertical: 7, horizontal: 12),
                          child: HorizontalNavBar(
                              navigationShell: navigationShell),
                        ),
                    ],
                  ),
                ),
              )),
            ],
          ),
        ),
      ),
    );
  }

  /// Handles PopScope back presses using the same priority order as
  /// BackButtonListener above.
  Future<void> _handleHardwareBackPress(BuildContext context) async {
    final overlayC = context.read<PlayerOverlayCubit>();
    final router = GoRouter.of(context);

    // ① Navigator routes first
    if (router.canPop()) {
      router.pop();
      return;
    }

    // ② Collapse UpNext panel
    if (overlayC.state && overlayC.collapseUpNextPanel()) return;

    // ③ Hide player
    if (overlayC.state) {
      overlayC.hidePlayer();
      return;
    }

    // ④ Navigate to home tab
    if (navigationShell.currentIndex != 0) {
      navigationShell.goBranch(0);
      return;
    }

    // ⑤ Exit app
    if (context.mounted) {
      await SystemNavigator.pop();
    }
  }
}

class VerticalNavBar extends StatelessWidget {
  const VerticalNavBar({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Center(
        child: LiquidSurface(
            child: SizedBox(
                height: 352,
                child: NavigationRail(
                  backgroundColor: Colors.transparent,
                  destinations: [
                    NavigationRailDestination(
                        icon: const Icon(MingCute.home_4_fill),
                        label: Text(l10n.navHome)),
                    const NavigationRailDestination(
                        icon: Icon(Icons.explore_rounded),
                        label: Text('Explore')),
                    NavigationRailDestination(
                        icon: const Icon(MingCute.book_5_fill),
                        label: Text(l10n.navLibrary)),
                    NavigationRailDestination(
                        icon: const Icon(MingCute.search_2_fill),
                        label: Text(l10n.navSearch)),
                    NavigationRailDestination(
                        icon: const Icon(Icons.settings_rounded),
                        label: Text(l10n.settingsTitle)),
                  ],
                  selectedIndex: navigationShell.currentIndex,
                  minWidth: 70,
                  onDestinationSelected: navigationShell.goBranch,
                  groupAlignment: 0.0,
                  unselectedIconTheme:
                      const IconThemeData(color: Default_Theme.primaryColor2),
                  indicatorColor: const Color(0x38FFB2BE),
                  selectedIconTheme:
                      const IconThemeData(color: Default_Theme.accentColor1),
                  indicatorShape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(18)),
                  ),
                ))));
  }
}

class HorizontalNavBar extends StatelessWidget {
  const HorizontalNavBar({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return LayoutBuilder(builder: (context, constraints) {
      final labels = [
        l10n.navHome,
        'Explore',
        l10n.navLibrary,
        l10n.navSearch,
        l10n.settingsTitle,
      ];
      return LiquidDock(
          labels: labels,
          selected: navigationShell.currentIndex,
          onSelect: (index) => navigationShell.goBranch(index));
    });
  }
}

class LiquidDock extends StatefulWidget {
  const LiquidDock(
      {super.key,
      required this.labels,
      required this.selected,
      required this.onSelect})
      : assert(labels.length == 5),
        assert(selected >= 0 && selected < 5);
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  State<LiquidDock> createState() => _LiquidDockState();
}

class _LiquidDockState extends State<LiquidDock>
    with SingleTickerProviderStateMixin {
  static const icons = [
    Icons.home_outlined,
    Icons.explore_outlined,
    Icons.library_music_outlined,
    Icons.search_rounded,
    Icons.settings_outlined,
  ];
  static const activeIcons = [
    Icons.home_rounded,
    Icons.explore_rounded,
    Icons.library_music_rounded,
    Icons.search_rounded,
    Icons.settings_rounded,
  ];
  double? _drag;
  late final AnimationController _pillController;
  double _pillFrom = 0;
  double _pillTo = 0;

  @override
  void initState() {
    super.initState();
    _pillFrom = widget.selected.toDouble();
    _pillTo = widget.selected.toDouble();
    _pillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant LiquidDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      final currentPos = _currentPillPos();
      _pillFrom = currentPos;
      _pillTo = widget.selected.toDouble();
      if (MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.highContrastOf(context)) {
        _pillController.value = 1.0;
      } else {
        _pillController.forward(from: 0);
      }
    }
  }

  double _currentPillPos() {
    final t = const Cubic(0.18, 1.08, 0.30, 1.0).transform(_pillController.value);
    return _pillFrom + (_pillTo - _pillFrom) * t;
  }

  @override
  void dispose() {
    _pillController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: LiquidSurface(
            borderRadius: BorderRadius.circular(25),
            child: SizedBox(
                height: 66,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: Listener(
                    onPointerCancel: (_) => setState(() => _drag = null),
                    child: LayoutBuilder(builder: _layout),
                  ),
                )),
          ),
        ));
  }

  Widget _layout(BuildContext context, BoxConstraints bounds) {
    final width = bounds.maxWidth / icons.length;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final last = icons.length - 1;
    final target = _drag ?? widget.selected.toDouble();
    final contrast = MediaQuery.highContrastOf(context);
    void track(Offset offset) {
      final pos = (offset.dx / width - .5).clamp(0.0, last.toDouble());
      setState(() => _drag = rtl ? last - pos : pos);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (d) => track(d.localPosition),
      onHorizontalDragUpdate: (d) => track(d.localPosition),
      onHorizontalDragCancel: () => setState(() => _drag = null),
      onHorizontalDragEnd: (_) {
        final index = _drag?.round();
        setState(() => _drag = null);
        if (index != null) widget.onSelect(index);
      },
      child: Stack(fit: StackFit.expand, children: [
        AnimatedBuilder(
          animation: _pillController,
          builder: (_, child) {
            final value = _drag ?? _currentPillPos();
            final stretch = (contrast || reduce || _drag != null)
                ? 0.0
                : 0.22 * math.sin(_pillController.value * math.pi).abs();
            return Align(
              alignment: AlignmentDirectional(value * 2 / last - 1, 0),
              child: Transform.scale(
                scaleX: 1 + stretch,
                scaleY: 1 - stretch * 0.36,
                child: SizedBox(
                  width: width,
                  height: bounds.maxHeight,
                  child: child,
                ),
              ),
            );
          },
          child: DecoratedBox(
            decoration: contrast
                ? const ShapeDecoration(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(Radius.circular(20))),
                    color: Colors.white,
                  )
                : AppTheme.glassPill(radius: 20, active: _drag != null),
          ),
        ),
        Row(
            children: List.generate(
                icons.length, (i) => _tab(i, target.round(), reduce))),
      ]),
    );
  }

  Widget _tab(int i, int highlighted, bool reduce) {
    final active = highlighted == i;
    final contrast = MediaQuery.highContrastOf(context);
    final iconColor = contrast
        ? (active ? Colors.black : Colors.white)
        : active
            ? AppTheme.accentColor1
            : AppTheme.primaryColor2;
    final textColor = contrast
        ? (active ? Colors.black : Colors.white)
        : active
            ? AppTheme.primaryColor1
            : AppTheme.primaryColor2;
    return Expanded(
        child: Semantics(
      selected: widget.selected == i,
      button: true,
      child: Tooltip(
        message: widget.labels[i],
        excludeFromSemantics: true,
        child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              onTap: () => widget.onSelect(i),
              child: SizedBox.expand(
                  child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    AnimatedScale(
                        scale: active ? 1.1 : 1,
                        duration: reduce
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        child: Icon(
                            active ? activeIcons[i] : icons[i],
                            size: 21,
                            color: iconColor)),
                    const SizedBox(height: 3),
                    Flexible(
                        child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(widget.labels[i],
                                    maxLines: 1,
                                    style: TextStyle(
                                        color: textColor,
                                        fontFamily: "Unageo",
                                        fontSize: 11.5,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500))))),
                  ])),
            )),
      ),
    ));
  }
}
