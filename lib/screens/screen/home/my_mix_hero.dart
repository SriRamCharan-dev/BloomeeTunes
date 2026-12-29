import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:flutter/material.dart';

/// Fixed-shape skeleton matching [MyMixHero] so Listen Now does not jump when
/// `personalMixDetailed` completes.
class MyMixHeroSkeleton extends StatelessWidget {
  const MyMixHeroSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.panel(24),
      constraints: const BoxConstraints(minHeight: MyMixHero.minHeight),
      child: const Row(
        children: [
          HomeSkeleton(width: 108, height: 108, radius: 14),
          SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HomeSkeleton(width: 96, height: 12, radius: 6),
                SizedBox(height: 10),
                HomeSkeleton(width: 132, height: 24, radius: 8),
                SizedBox(height: 8),
                HomeSkeleton(width: 180, height: 13, radius: 6),
                SizedBox(height: 16),
                Row(
                  children: [
                    HomeSkeleton(width: 82, height: 34, radius: 999),
                    SizedBox(width: 8),
                    HomeSkeleton(width: 96, height: 34, radius: 999),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 2×2 cover collage when at least 4 distinct track artworks exist, otherwise
/// a single crisp cover card.
class MyMixArtworkCollage extends StatelessWidget {
  final List<Track> tracks;
  final double size;
  final double radius;

  const MyMixArtworkCollage({
    super.key,
    required this.tracks,
    this.size = 108,
    this.radius = 14,
  });

  List<(String, String?)> _uniqueArtwork() {
    final seen = <String>{};
    final arts = <(String, String?)>[];
    for (final t in tracks) {
      final url = t.thumbnail.url;
      if (url.isEmpty || !seen.add(url)) continue;
      arts.add((url, t.thumbnail.urlLow));
      if (arts.length == 4) break;
    }
    return arts;
  }

  @override
  Widget build(BuildContext context) {
    final arts = _uniqueArtwork();
    if (arts.length < 4) {
      final lead = arts.isNotEmpty ? arts.first : ('', null);
      return AfterglowArtworkBox(
        imageUrl: lead.$1,
        fallbackUrl: lead.$2,
        width: size,
        height: size,
        radius: radius,
        shadows: const [
          BoxShadow(
            color: Color(0x52000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      );
    }

    const gap = 3.0;
    final cell = (size - gap) / 2;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: const Color(0x28FFFFFF), width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x52000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular((radius - 1).clamp(0.0, radius)),
        child: Column(
          children: [
            Row(
              children: [
                _cell(arts[0], cell),
                const SizedBox(width: gap),
                _cell(arts[1], cell),
              ],
            ),
            const SizedBox(height: gap),
            Row(
              children: [
                _cell(arts[2], cell),
                const SizedBox(width: gap),
                _cell(arts[3], cell),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell((String, String?) art, double size) => SizedBox(
        width: size,
        height: size,
        child: AfterglowArtworkBox(
          imageUrl: art.$1,
          fallbackUrl: art.$2,
          width: size,
          height: size,
          radius: 0,
          borderColor: Colors.transparent,
        ),
      );
}

/// Full-width Afterglow liquid-glass hero card for `My Mix` on Listen Now.
///
/// Reserves the single card-level [LiquidSurface] shader slot on the Home tab;
/// repeating grids and shelves below use lightweight [AppTheme.panel] fills.
class MyMixHero extends StatefulWidget {
  static const double minHeight = 148;

  final PersonalMixResult mix;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final VoidCallback onOpen;

  const MyMixHero({
    super.key,
    required this.mix,
    required this.onPlay,
    required this.onShuffle,
    required this.onOpen,
  });

  @override
  State<MyMixHero> createState() => _MyMixHeroState();
}

class _MyMixHeroState extends State<MyMixHero> {
  AmbientPalette _palette = AmbientPalette.eclipse;
  String _lastArtKey = '';
  VoidCallback? _cancelPalette;

  @override
  void initState() {
    super.initState();
    _syncPalette();
  }

  @override
  void didUpdateWidget(covariant MyMixHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPalette();
  }

  @override
  void dispose() {
    _cancelPalette?.call();
    super.dispose();
  }

  void _syncPalette() {
    final lead = widget.mix.tracks.isNotEmpty ? widget.mix.tracks.first : null;
    final url = lead?.thumbnail.url ?? '';
    final fallback = lead?.thumbnail.urlLow;
    final key = url.isNotEmpty ? url : (fallback ?? '');
    if (key == _lastArtKey) return;
    _lastArtKey = key;

    _cancelPalette?.call();
    _cancelPalette = null;

    if (key.isEmpty) {
      _palette = AmbientPalette.eclipse;
      return;
    }

    final cached = AmbientPaletteCache.get(key);
    if (cached != null) {
      _palette = cached;
      return;
    }

    AmbientPaletteCache.resolve(
      url,
      fallbackUrl: fallback,
      onCancelReady: (cancel) => _cancelPalette = cancel,
    ).then((resolved) {
      if (!mounted || _lastArtKey != key) return;
      setState(() => _palette = resolved);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mix = widget.mix;
    final count = mix.tracks.length;
    final radius = BorderRadius.circular(24);
    final tint = _palette.resolvedProgressTint;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LiquidSurface(
        borderRadius: radius,
        lensRim: true,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: RadialGradient(
                      center: const Alignment(-0.72, -0.55),
                      radius: 1.35,
                      colors: [
                        _palette.glow.withValues(alpha: 0.48),
                        _palette.spill.withValues(alpha: 0.24),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),
            ),
            AfterglowPressSurface(
              borderRadius: radius,
              pressScale: 0.988,
              onTap: widget.onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: MyMixHero.minHeight),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      MyMixArtworkCollage(
                        tracks: mix.tracks,
                        size: 108,
                        radius: 14,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              mix.dayPart.label.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Unageo',
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.5,
                                color: tint,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                const Flexible(
                                  child: Text(
                                    'My Mix',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'Unageo',
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.6,
                                      color: AppTheme.primaryColor1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '$count',
                                  style: TextStyle(
                                    fontFamily: 'Gilroy',
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.56),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              mix.contextLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Gilroy',
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.74),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _HeroActionPill(
                                  key: const ValueKey('my_mix_play_button'),
                                  label: 'Play',
                                  icon: Icons.play_arrow_rounded,
                                  primary: true,
                                  onTap: widget.onPlay,
                                ),
                                _HeroActionPill(
                                  key: const ValueKey('my_mix_shuffle_button'),
                                  label: 'Shuffle',
                                  icon: Icons.shuffle_rounded,
                                  primary: false,
                                  onTap: widget.onShuffle,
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
          ],
        ),
      ),
    );
  }
}

class _HeroActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback onTap;

  const _HeroActionPill({
    super.key,
    required this.label,
    required this.icon,
    required this.primary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = primary
        ? AppTheme.primaryColor1
        : Colors.white.withValues(alpha: 0.12);
    final fg = primary ? const Color(0xFF140E1A) : Colors.white;
    final border = primary
        ? null
        : Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.8);

    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(999),
      pressScale: 0.94,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: border,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
