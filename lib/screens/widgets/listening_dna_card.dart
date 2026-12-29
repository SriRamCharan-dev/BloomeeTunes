import 'dart:math' as math;

import 'package:Bloomee/blocs/dna/listening_dna_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/screen/dna/artist_deep_dive_sheet.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';

/// Dark liquid-glass **Listening DNA** summary card shown at the top of
/// Settings. Reacts live to the currently playing recording palette, animates
/// changes without flashing a spinner, and launches the full-screen
/// **Wrapped Story Deck** via [onOpenWrapped].
class ListeningDnaCard extends StatelessWidget {
  final Future<ListeningDna>? future;
  final ListeningDnaState? state;
  final VoidCallback? onOpenWrapped;
  final VoidCallback? onRetry;

  const ListeningDnaCard({
    super.key,
    this.future,
    this.state,
    this.onOpenWrapped,
    this.onRetry,
  });

  static const _lavender = Color(0xFFC4B5FD);
  static const _pink = AppTheme.accentColor1; // #FFB2BE

  @override
  Widget build(BuildContext context) {
    return RecordingReactiveScope(
      child: Builder(
        builder: (context) {
          final reactive = RecordingReactiveScope.of(context);
          final palette = reactive.palette;

          if (state != null) {
            return _buildCard(
              context: context,
              dna: state!.dna,
              isRefreshing: state!.isRefreshing,
              error: state!.error,
              palette: palette,
              isPlaying: reactive.isPlaying,
            );
          }

          return FutureBuilder<ListeningDna>(
            future: future ?? loadListeningDna(),
            builder: (context, snapshot) => _buildCard(
              context: context,
              dna: snapshot.data,
              isRefreshing: false,
              error: snapshot.hasError
                  ? 'Could not load listening history.'
                  : null,
              palette: palette,
              isPlaying: reactive.isPlaying,
            ),
          );
        },
      ),
    );
  }

  Widget _buildCard({
    required BuildContext context,
    required ListeningDna? dna,
    required bool isRefreshing,
    required String? error,
    required WrappedPalette palette,
    required bool isPlaying,
  }) {
    final radius = BorderRadius.circular(26);
    final contrast = MediaQuery.highContrastOf(context);
    Widget card = ValueListenableBuilder<bool>(
      valueListenable: LiquidSurface.reduceTransparency,
      builder: (_, opaque, child) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 520),
        curve: Curves.easeInOutCubic,
        decoration: BoxDecoration(
          borderRadius: radius,
          color: contrast
              ? Colors.black
              : opaque
                  ? const Color(0xFF17131E)
                  : const Color(0xD9120E18),
          border: Border.all(
            color: contrast
                ? Colors.white.withValues(alpha: 0.45)
                : palette.rimSecondary.withValues(alpha: 0.22),
            width: 0.9,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x3D000000),
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: child,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: dna == null
            ? (error != null
                ? _ErrorView(message: error, onRetry: onRetry)
                : const SizedBox(
                    height: 180,
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: _pink,
                      ),
                    ),
                  ))
            : _ReportBody(
                dna: dna,
                palette: palette,
                isRefreshing: isRefreshing,
                isPlaying: isPlaying,
                onOpenWrapped: onOpenWrapped,
              ),
      ),
    );

    if (onOpenWrapped != null && dna != null) {
      card = AfterglowPressSurface(
        key: const ValueKey('listening_dna_open_wrapped'),
        borderRadius: radius,
        pressScale: 0.988,
        onTap: onOpenWrapped,
        child: card,
      );
    }
    return card;
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const _ErrorView({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 140,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Gilroy',
                fontSize: 13.5,
                color: AppTheme.primaryColor1,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 10),
              TextButton(
                onPressed: onRetry,
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReportBody extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;
  final bool isRefreshing;
  final bool isPlaying;
  final VoidCallback? onOpenWrapped;

  const _ReportBody({
    required this.dna,
    required this.palette,
    required this.isRefreshing,
    required this.isPlaying,
    this.onOpenWrapped,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isDesktop = w >= 680;
        final sideBySideBottom = w >= 360;

        final moodPanel = _MoodPanel(dna: dna, palette: palette);
        final artistsPanel = _ArtistsPanel(dna: dna);
        final streakPanel = _StreakPanel(dna: dna);
        final discoveryPanel = _DiscoveryPanel(dna: dna);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _Header(
              isDemo: dna.isDemo,
              isRefreshing: isRefreshing,
              isPlaying: isPlaying,
              accent: palette.accent,
            ),
            if (isRefreshing)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: palette.accent,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (isDesktop) ...[
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 11, child: moodPanel),
                    const SizedBox(width: 12),
                    Expanded(flex: 9, child: artistsPanel),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 11, child: streakPanel),
                    const SizedBox(width: 12),
                    Expanded(flex: 9, child: discoveryPanel),
                  ],
                ),
              ),
            ] else ...[
              moodPanel,
              const SizedBox(height: 10),
              artistsPanel,
              const SizedBox(height: 10),
              if (sideBySideBottom)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: streakPanel),
                      const SizedBox(width: 10),
                      Expanded(child: discoveryPanel),
                    ],
                  ),
                )
              else ...[
                streakPanel,
                const SizedBox(height: 10),
                discoveryPanel,
              ],
            ],
            const SizedBox(height: 12),
            _Footer(
              dna: dna,
              accent: palette.accent,
              onOpenWrapped: onOpenWrapped,
            ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  final bool isDemo;
  final bool isRefreshing;
  final bool isPlaying;
  final Color accent;

  const _Header({
    required this.isDemo,
    required this.isRefreshing,
    required this.isPlaying,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final badgeText = isDemo ? 'Demo insights' : 'Local history';
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              const Flexible(
                child: Text(
                  'LISTENING DNA',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    color: ListeningDnaCard._pink,
                  ),
                ),
              ),
              if (!isDemo && isPlaying) ...[
                const SizedBox(width: 7),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.7),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: isDemo
                ? const Color(0x28C4B5FD)
                : Colors.white.withValues(alpha: 0.08),
            border: Border.all(
              color: isDemo
                  ? const Color(0x66C4B5FD)
                  : (isRefreshing
                      ? accent.withValues(alpha: 0.65)
                      : Colors.white.withValues(alpha: 0.16)),
              width: 0.85,
            ),
          ),
          child: Text(
            badgeText,
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: isDemo ? const Color(0xFFE7E0FF) : AppTheme.primaryColor2,
            ),
          ),
        ),
      ],
    );
  }
}

class _MoodPanel extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;
  const _MoodPanel({required this.dna, required this.palette});

  @override
  Widget build(BuildContext context) {
    final maxCount = dna.windowCounts.fold<int>(0, math.max);
    final winnerIdx = dna.topMood.index;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 620),
      curve: Curves.easeInOutCubic,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: palette.rimSecondary.withValues(alpha: 0.34),
          width: 0.9,
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(const Color(0xFF281B44), palette.glow, 0.42)!,
            Color.lerp(const Color(0xFF1A132C), palette.spill, 0.32)!,
            const Color(0xFF141021),
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: Stack(
        children: [
          const Positioned(
            top: -18,
            right: -18,
            width: 146,
            height: 146,
            child: IgnorePointer(
              child: CustomPaint(painter: _OrbitalPainter()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TOP TIME-OF-DAY MOOD',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: ListeningDnaCard._lavender,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      dna.moodHeadline,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 26,
                        height: 1.08,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.9,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Most played ${dna.topMood.rangeLabel} · Time pattern',
                      style: const TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 12.5,
                        color: Color(0xFFD8CFF0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < 4; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: _MoodBar(
                          window: DnaMoodWindow.values[i],
                          count: dna.windowCounts[i],
                          ratio: maxCount > 0
                              ? (dna.windowCounts[i] / maxCount)
                              : 0.0,
                          isWinner: i == winnerIdx && maxCount > 0,
                        ),
                      ),
                    ],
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

class _MoodBar extends StatelessWidget {
  final DnaMoodWindow window;
  final int count;
  final double ratio;
  final bool isWinner;

  const _MoodBar({
    required this.window,
    required this.count,
    required this.ratio,
    required this.isWinner,
  });

  @override
  Widget build(BuildContext context) {
    final targetHeight = 8.0 + (ratio.clamp(0.0, 1.0) * 32.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 44,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: targetHeight),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 480),
              curve: Curves.easeOutCubic,
              builder: (_, barHeight, __) => Container(
                height: barHeight,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: isWinner
                      ? ListeningDnaCard._pink
                      : Colors.white.withValues(alpha: 0.14),
                  boxShadow: isWinner
                      ? [
                          BoxShadow(
                            color: ListeningDnaCard._pink.withValues(alpha: 0.38),
                            blurRadius: 12,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          window.compactRange,
          maxLines: 1,
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 10.5,
            fontWeight: isWinner ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: isWinner
                ? AppTheme.primaryColor1
                : const Color(0xFFAFA6C9),
          ),
        ),
        Text(
          window.shortLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 10,
            color: isWinner
                ? ListeningDnaCard._pink
                : const Color(0xFF9389AF),
          ),
        ),
      ],
    );
  }
}

class _OrbitalPainter extends CustomPainter {
  const _OrbitalPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.56, size.height * 0.44);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = const Color(0x33C4B5FD);

    // Subtle soft glow behind orbital core.
    canvas.drawCircle(
      c,
      36,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0x45C4B5FD),
            Color(0x18FFB2BE),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: c, radius: 36)),
    );

    for (final (rx, ry, rot) in const [
      (28.0, 14.0, -0.45),
      (46.0, 22.0, -0.22),
      (64.0, 32.0, 0.18),
    ]) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(rot);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
        ringPaint,
      );
      canvas.restore();
    }

    // Core + subtle pink orbital dot.
    canvas.drawCircle(c, 5.5, Paint()..color = const Color(0x66C4B5FD));
    canvas.drawCircle(
      c + const Offset(-20, 15),
      3.5,
      Paint()..color = const Color(0xCCFFB2BE),
    );
    canvas.drawCircle(
      c + const Offset(28, -22),
      2.2,
      Paint()..color = const Color(0xB3EAE2FF),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _ArtistsPanel extends StatelessWidget {
  final ListeningDna dna;
  const _ArtistsPanel({required this.dna});

  @override
  Widget build(BuildContext context) {
    final maxPlays = dna.topArtists.isEmpty ? 1 : dna.topArtists.first.plays;

    return _SubPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'FAVORITE ARTISTS',
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: AppTheme.mutedColor,
                  ),
                ),
              ),
              Text(
                'By plays',
                style: TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 11,
                  color: Color(0xFFAAA2BF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (dna.topArtists.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Play tracks to rank your top three artists.',
                style: TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 12.5,
                  color: AppTheme.mutedColor,
                ),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < dna.topArtists.length; i++) ...[
                  if (i > 0) const SizedBox(height: 7),
                  _ArtistRow(
                    rank: i + 1,
                    artist: dna.topArtists[i],
                    share: dna.topArtists[i].plays / math.max(1, maxPlays),
                    isDemo: dna.isDemo,
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _ArtistRow extends StatelessWidget {
  final int rank;
  final ListeningDnaArtist artist;
  final double share;
  final bool isDemo;

  const _ArtistRow({
    required this.rank,
    required this.artist,
    required this.share,
    required this.isDemo,
  });

  @override
  Widget build(BuildContext context) {
    final playLabel = artist.plays == 1 ? '1 play' : '${artist.plays} plays';
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(12),
      pressScale: 0.97,
      onTap: () => ArtistDeepDiveSheet.open(
        context,
        artist: artist,
        isDemo: isDemo,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              child: Text(
                '$rank',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color:
                      rank == 1 ? ListeningDnaCard._pink : AppTheme.mutedColor,
                ),
              ),
            ),
            const SizedBox(width: 6),
            AfterglowArtworkBox(
              imageUrl: artist.artworkUrl,
              fallbackUrl: artist.fallbackArtworkUrl,
              width: 36,
              height: 36,
              radius: 9,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    artist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 3,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                              color: Colors.white.withValues(alpha: 0.10)),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: share.clamp(0.12, 1.0),
                            child: ColoredBox(
                              color: rank == 1
                                  ? ListeningDnaCard._pink
                                  : ListeningDnaCard._lavender.withValues(
                                      alpha: 0.72,
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              playLabel,
              style: const TextStyle(
                fontFamily: 'Gilroy',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
                color: AppTheme.primaryColor2,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: Colors.white.withValues(alpha: 0.34),
            ),
          ],
        ),
      ),
    );
  }
}

class _StreakPanel extends StatelessWidget {
  final ListeningDna dna;
  const _StreakPanel({required this.dna});

  @override
  Widget build(BuildContext context) {
    final currentUnit = dna.streakDays == 1 ? 'day' : 'days';
    final bestUnit = dna.bestStreakDays == 1 ? 'day' : 'days';

    return _SubPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'LISTENING STREAKS',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: AppTheme.mutedColor,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${dna.streakDays}',
                style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 28,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                  color: AppTheme.primaryColor1,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                currentUnit,
                style: const TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 13,
                  color: AppTheme.primaryColor2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            'Best: ${dna.bestStreakDays} $bestUnit',
            style: const TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 11.5,
              fontFeatures: [FontFeature.tabularFigures()],
              color: Color(0xFFAAA2BF),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < dna.lastSevenDays.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(child: _DayTile(day: dna.lastSevenDays[i])),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _DayTile extends StatelessWidget {
  final ListeningDnaDay day;
  const _DayTile({required this.day});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: day.listened
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.025),
        border: Border.all(
          color: day.isToday
              ? ListeningDnaCard._pink.withValues(alpha: 0.85)
              : Colors.white.withValues(alpha: 0.09),
          width: day.isToday ? 1.2 : 0.75,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: day.listened
                  ? ListeningDnaCard._pink
                  : Colors.white.withValues(alpha: 0.14),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            day.label,
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 9.5,
              fontWeight: day.isToday ? FontWeight.w800 : FontWeight.w600,
              color: day.isToday ? AppTheme.primaryColor1 : AppTheme.mutedColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscoveryPanel extends StatelessWidget {
  final ListeningDna dna;
  const _DiscoveryPanel({required this.dna});

  @override
  Widget build(BuildContext context) {
    final firstLabel =
        dna.firstPlays == 1 ? '1 first play' : '${dna.firstPlays} first plays';
    final returningLabel = '${dna.returningPlays} returning';

    return _SubPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'DISCOVERY RATIO',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: AppTheme.mutedColor,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 68,
                height: 68,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: dna.discoveryPercent / 100.0),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 520),
                  curve: Curves.easeOutCubic,
                  builder: (_, ratio, child) => CustomPaint(
                    key: const ValueKey('dna_discovery_ring'),
                    painter: _DiscoveryRingPainter(ratio: ratio),
                    child: child,
                  ),
                  child: Center(
                    child: Text(
                      '${dna.discoveryPercent}%',
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _LegendLine(
                      dotColor: ListeningDnaCard._lavender,
                      text: firstLabel,
                    ),
                    const SizedBox(height: 5),
                    _LegendLine(
                      dotColor: Colors.white.withValues(alpha: 0.28),
                      text: returningLabel,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${dna.totalPlays} plays · ${dna.distinctArtistCount} artists',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 10.5,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: Color(0xFF9E96B4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendLine extends StatelessWidget {
  final Color dotColor;
  final String text;
  const _LegendLine({required this.dotColor, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppTheme.primaryColor1,
            ),
          ),
        ),
      ],
    );
  }
}

class _DiscoveryRingPainter extends CustomPainter {
  final double ratio;
  const _DiscoveryRingPainter({required this.ratio});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 6.5;
    final rect = (Offset.zero & size).deflate(stroke / 2);

    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = Colors.white.withValues(alpha: 0.14),
    );

    final sweep = math.pi * 2 * ratio.clamp(0.0, 1.0);
    if (sweep > 0.01) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = ListeningDnaCard._lavender,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DiscoveryRingPainter oldDelegate) =>
      oldDelegate.ratio != ratio;
}

class _SubPanel extends StatelessWidget {
  final Widget child;
  const _SubPanel({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.white.withValues(alpha: 0.055),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.11),
          width: 0.85,
        ),
      ),
      child: child,
    );
  }
}

class _Footer extends StatelessWidget {
  final ListeningDna dna;
  final Color accent;
  final VoidCallback? onOpenWrapped;

  const _Footer({
    required this.dna,
    required this.accent,
    this.onOpenWrapped,
  });

  @override
  Widget build(BuildContext context) {
    final text = dna.isDemo
        ? 'Showing sample history (${dna.totalPlays} plays · ${dna.distinctArtistCount} artists). Plays you start replace it locally — no account or backend.'
        : 'Computed locally from ${dna.totalPlays} recorded plays. No account or backend history.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<ActiveSessionProgress>(
          valueListenable: ListenStatsStore.activeSession,
          builder: (_, session, __) {
            if (!session.playing || session.elapsedMs < 1000) {
              return const SizedBox.shrink();
            }
            final secs = (session.elapsedMs / 1000).floor();
            final mins = secs ~/ 60;
            final rem = secs % 60;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, size: 13, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Live session · ${mins}m ${rem.toString().padLeft(2, '0')}s tracked',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        Row(
          children: [
            Icon(
              dna.isDemo
                  ? Icons.auto_awesome_rounded
                  : Icons.lock_outline_rounded,
              size: 13,
              color:
                  dna.isDemo ? ListeningDnaCard._lavender : AppTheme.mutedColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 11.5,
                  height: 1.32,
                  color: Color(0xFFAFA8C4),
                ),
              ),
            ),
            if (onOpenWrapped != null) ...[
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: accent.withValues(alpha: 0.16),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.50),
                    width: 0.85,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Open Wrapped',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 13,
                      color: accent,
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
