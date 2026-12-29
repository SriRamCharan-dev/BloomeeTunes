import 'dart:async';

import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_bloc.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_event.dart';
import 'package:Bloomee/plugins/blocs/chart/chart_state.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_state.dart';
import 'package:Bloomee/screens/screen/chart/chart_view.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

/// Charts from the selected (or first) chart-provider plugin, as a sliding carousel.
class ChartCarousel extends StatefulWidget {
  final HomeMetrics metrics;
  final String? pluginId;
  final int refreshTick;
  final double topPadding;

  const ChartCarousel({
    super.key,
    required this.metrics,
    this.pluginId,
    this.refreshTick = 0,
    this.topPadding = 20,
  });

  @override
  State<ChartCarousel> createState() => _ChartCarouselState();
}

class _ChartCarouselState extends State<ChartCarousel> {
  late final ChartBloc _charts =
      ChartBloc(pluginService: ServiceLocator.pluginService);

  @override
  void initState() {
    super.initState();
    _load(context.read<PluginBloc>().state);
  }

  @override
  void didUpdateWidget(covariant ChartCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginId != widget.pluginId ||
        oldWidget.refreshTick != widget.refreshTick) {
      _load(
        context.read<PluginBloc>().state,
        force: oldWidget.refreshTick != widget.refreshTick,
      );
    }
  }

  void _load(PluginState plugins, {bool force = false}) {
    final providers = plugins.loadedChartProviders;
    if (providers.isEmpty) {
      _charts.add(const ClearCharts());
      return;
    }
    final preferred = widget.pluginId;
    final targetId = (preferred != null &&
            preferred.isNotEmpty &&
            providers.any((p) => p.manifest.id == preferred))
        ? preferred
        : providers.first.manifest.id;
    if (force ||
        _charts.state.activePluginId != targetId ||
        _charts.state.chartsStatus == ChartStatus.initial) {
      _charts.add(LoadCharts(pluginId: targetId));
    }
  }

  @override
  void dispose() {
    _charts.close();
    super.dispose();
  }

  void _open(ChartSummary chart) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChartScreen(
          pluginId: _charts.state.activePluginId ?? '',
          chartId: chart.id,
          chartTitle: chart.title,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics;
    return BlocListener<PluginBloc, PluginState>(
      listenWhen: (a, b) =>
          a.loadedChartProviders.map((p) => p.manifest.id).join() !=
          b.loadedChartProviders.map((p) => p.manifest.id).join(),
      listener: (context, plugins) => _load(plugins),
      child: BlocBuilder<ChartBloc, ChartState>(
        bloc: _charts,
        builder: (context, state) {
          if (state.charts.isEmpty) {
            // Keep the space while charts load so the page doesn't jump.
            return state.chartsStatus == ChartStatus.loading
                ? Padding(
                    padding: EdgeInsets.only(top: widget.topPadding),
                    child: _CarouselSkeleton(metrics: m),
                  )
                : const SizedBox.shrink();
          }
          return BlocSelector<SettingsCubit, SettingsState, (bool, Map)>(
            selector: (s) => (s.autoSlideCharts, s.chartMap),
            builder: (context, settings) {
              final (autoPlay, shown) = settings;
              final charts = [
                for (final c in state.charts)
                  if (shown[c.title] ?? true) c,
              ];
              if (charts.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsets.only(top: widget.topPadding),
                child: ChartCarouselView(
                  charts: charts,
                  height: m.chartHeight,
                  viewportFraction: m.chartFraction,
                  enlargeCenter: m.isMobile,
                  autoPlay: autoPlay,
                  onOpen: _open,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// The carousel itself, independent of where charts come from.
///
/// Slides endlessly every [interval] when [autoPlay] is on, starting
/// [startDelay] after it appears so app startup stays smooth. Sliding
/// pauses only when it would be wasted or in the way: while the user
/// touches or drags it, while Home is covered or in another tab, while the
/// carousel is scrolled off screen, and while the app is minimised, in the
/// tray or in the background.
class ChartCarouselView extends StatefulWidget {
  final List<ChartSummary> charts;
  final double height;
  final double viewportFraction;

  /// Neighbouring cards shrink (phones).
  final bool enlargeCenter;
  final bool autoPlay;
  final ValueChanged<ChartSummary> onOpen;
  final Duration interval;
  final Duration startDelay;

  const ChartCarouselView({
    super.key,
    required this.charts,
    required this.height,
    required this.viewportFraction,
    required this.onOpen,
    this.enlargeCenter = false,
    this.autoPlay = true,
    this.interval = const Duration(seconds: 3),
    this.startDelay = const Duration(seconds: 3),
  });

  @override
  State<ChartCarouselView> createState() => ChartCarouselViewState();
}

@visibleForTesting
class ChartCarouselViewState extends State<ChartCarouselView> {
  late PageController _controller = _newController();
  Timer? _warmup;
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;
  bool _appVisible = true;
  bool _tickersOn = true;
  bool _touching = false;
  bool _warm = false;
  final _hovered = ValueNotifier<bool>(false);

  int get _count => widget.charts.length;
  bool get _loops => _count > 1;

  /// Whether autoplay is running right now (for tests).
  @visibleForTesting
  bool get isAutoPlaying => _timer?.isActive ?? false;

  /// The chart in the middle (for tests).
  @visibleForTesting
  int get activeIndex =>
      _controller.hasClients ? (_controller.page ?? 0).round() % _count : 0;

  PageController _newController() => PageController(
        viewportFraction: widget.viewportFraction,
        initialPage: _loops ? _count * 1000 : 0,
      );

  @override
  void initState() {
    super.initState();
    _appVisible = _isVisible(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      _appVisible = _isVisible(state);
      _sync();
    });
    _warmup = Timer(widget.startDelay, () {
      _warm = true;
      _sync();
    });
  }

  /// Focus does not matter, only whether the window can be seen: an
  /// unfocused window beside another app keeps sliding.
  static bool _isVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickersOn = TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(covariant ChartCarouselView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewportFraction != widget.viewportFraction ||
        oldWidget.charts.length != _count) {
      final old = _controller;
      _controller = _newController();
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    if (oldWidget.autoPlay != widget.autoPlay ||
        oldWidget.interval != widget.interval ||
        oldWidget.charts.length != _count) {
      _restart();
    }
  }

  @override
  void dispose() {
    _warmup?.cancel();
    _timer?.cancel();
    _lifecycle.dispose();
    _controller.dispose();
    _hovered.dispose();
    super.dispose();
  }

  bool get _shouldPlay =>
      widget.autoPlay &&
      _loops &&
      _warm &&
      _appVisible &&
      _tickersOn &&
      !_touching;

  void _sync() {
    if (!_warm) return;
    final running = _timer?.isActive ?? false;
    if (_shouldPlay && !running) {
      _timer = Timer.periodic(widget.interval, (_) => _advance());
    } else if (!_shouldPlay && running) {
      _timer!.cancel();
      _timer = null;
    }
  }

  /// A fresh full interval, e.g. after the user moved the carousel.
  void _restart() {
    if (!_warm) return;
    _timer?.cancel();
    _timer = null;
    _sync();
  }

  void _advance() {
    if (!_controller.hasClients || !_isOnScreen()) return;
    _controller.nextPage(
      duration: const Duration(milliseconds: 650),
      curve: Curves.fastOutSlowIn,
    );
  }

  bool _isOnScreen() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return false;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    return top + box.size.height > 0 && top < screen;
  }

  void _step(int direction) {
    _controller.animateToPage(
      (_controller.page ?? 0).round() + direction,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    _restart();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return MouseRegion(
      onEnter: (_) => _hovered.value = true,
      onExit: (_) => _hovered.value = false,
      child: Listener(
        onPointerDown: (_) {
          _touching = true;
          _sync();
        },
        onPointerUp: (_) {
          _touching = false;
          _restart();
        },
        onPointerCancel: (_) {
          _touching = false;
          _restart();
        },
        child: SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              PageView.builder(
                controller: controller,
                itemCount: _loops ? null : _count,
                itemBuilder: (context, index) {
                  final chart = widget.charts[index % _count];
                  final card = Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: _ChartCard(
                      chart: chart,
                      onTap: () => widget.onOpen(chart),
                    ),
                  );
                  if (!widget.enlargeCenter) return card;
                  // Paint-only scaling: no relayout while sliding.
                  return AnimatedBuilder(
                    animation: controller,
                    builder: (context, child) {
                      final page = controller.position.haveDimensions
                          ? controller.page ?? index.toDouble()
                          : controller.initialPage.toDouble();
                      final distance = (page - index).abs().clamp(0.0, 1.0);
                      return Transform.scale(
                        scale: MediaQuery.disableAnimationsOf(context)
                            ? 1
                            : 1 - distance * 0.08,
                        child: child,
                      );
                    },
                    child: card,
                  );
                },
              ),
              if (_loops && HomeMetrics.showsScrollButtons)
                ValueListenableBuilder<bool>(
                  valueListenable: _hovered,
                  builder: (context, hovered, _) => hovered
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            _ArrowButton(
                              alignment: Alignment.centerLeft,
                              icon: MingCute.left_line,
                              onTap: () => _step(-1),
                            ),
                            _ArrowButton(
                              alignment: Alignment.centerRight,
                              icon: MingCute.right_line,
                              onTap: () => _step(1),
                            ),
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Afterglow Featured Release hero card matching `src/App.tsx`:
/// `rounded-[28px]`, `border white/20%`, inset top highlight, deep shadow,
/// rich obsidian bottom scrim, top-left `glass-pill` badge with rose dot,
/// bold tight-tracked title, subtitle, and `glass-pill` action buttons.
class _ChartCard extends StatelessWidget {
  final ChartSummary chart;
  final VoidCallback onTap;
  const _ChartCard({required this.chart, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final art = chart.thumbnail;
    final url = art?.urlHigh ?? art?.url ?? art?.urlLow ?? '';
    const radius = BorderRadius.all(Radius.circular(28));
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: const Color(0xFF291323),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 1.0,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x7009050F),
                  blurRadius: 36,
                  offset: Offset(0, 14),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(27)),
              child: LayoutBuilder(
                builder: (context, box) => Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url.isNotEmpty)
                      LoadImageCached(
                        imageUrl: url,
                        fallbackUrl: art?.url,
                        width: box.maxWidth,
                        height: box.maxHeight,
                        fit: BoxFit.cover,
                      )
                    else
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: Alignment(0.6, -0.2),
                            radius: 1.1,
                            colors: [Color(0xFF994461), Color(0xFF201020)],
                          ),
                        ),
                        child: Center(
                          child: Icon(
                            MingCute.music_2_fill,
                            size: 56,
                            color: Color(0x2EFFFFFF),
                          ),
                        ),
                      ),
                    // Afterglow rich obsidian fade:
                    // linear-gradient(0deg,#100914 0%,#100914ed 14%,#10091474 50%,transparent 78%)
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Color(0xFF100914),
                            Color(0xED100914),
                            Color(0x74100914),
                            Color(0x00100914),
                          ],
                          stops: [0.0, 0.14, 0.50, 0.78],
                        ),
                      ),
                    ),
                    // Subtle inner top specular rim (inset 0 1px 0 #ffffff40)
                    const Positioned(
                      top: 0,
                      left: 18,
                      right: 18,
                      height: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0x00FFFFFF),
                              Color(0x55FFFFFF),
                              Color(0x00FFFFFF),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Top-left Afterglow `FEATURED` glass-pill badge
                    Positioned(
                      top: 14,
                      left: 14,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 5.5),
                        decoration: AppTheme.glassPill(radius: 999),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTheme.accentColor1,
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x99FF9EBD),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 7),
                            const Text(
                              'FEATURED CHART',
                              style: TextStyle(
                                color: Color(0xFFFFE0E7),
                                fontFamily: 'Unageo',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Bottom-left title + subtitle + glass-pill action row
                    Positioned(
                      left: 18,
                      right: 18,
                      bottom: 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            chart.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.primaryColor1,
                              fontFamily: 'Unageo',
                              fontSize: 30,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.1,
                              height: 1.04,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 15, vertical: 9),
                                decoration: AppTheme.glassPill(
                                    radius: 999, active: true),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'Listen Now',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontFamily: 'Unageo',
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                width: 38,
                                height: 38,
                                decoration: AppTheme.glassPill(radius: 999),
                                child: const Icon(
                                  Icons.arrow_forward_rounded,
                                  color: Colors.white,
                                  size: 17,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  final Alignment alignment;
  final IconData icon;
  final VoidCallback onTap;
  const _ArrowButton(
      {required this.alignment, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: IconButton.filled(
            onPressed: onTap,
            iconSize: 18,
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: 0.55),
              foregroundColor: Colors.white,
              hoverColor: Colors.black.withValues(alpha: 0.7),
            ),
            icon: Icon(icon),
          ),
        ),
      );
}

/// Grey blocks the size of the cards, shown while charts load.
class _CarouselSkeleton extends StatelessWidget {
  final HomeMetrics metrics;
  const _CarouselSkeleton({required this.metrics});

  @override
  Widget build(BuildContext context) {
    final page = metrics.width * metrics.chartFraction;
    return SizedBox(
      height: metrics.chartHeight,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        // Centred like the carousel's first card.
        padding: EdgeInsets.only(left: (metrics.width - page) / 2),
        itemExtent: page,
        itemCount: 4,
        itemBuilder: (_, __) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: HomeSkeleton(
              width: page, height: metrics.chartHeight, radius: 28),
        ),
      ),
    );
  }
}
