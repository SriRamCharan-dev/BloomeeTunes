import 'dart:math' as math;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/screen/dna/artist_deep_dive_sheet.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

const _monthNames = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _shortDate(DateTime d) => '${_monthNames[d.month - 1]} ${d.day}';

String _hourLabel(int hour) {
  final h = hour % 24;
  if (h == 0) return '12 AM';
  if (h < 12) return '$h AM';
  if (h == 12) return '12 PM';
  return '${h - 12} PM';
}

/// Shared glass shell: uses the real [LiquidSurface] shader **only** on the
/// single settled active card to preserve 60/120fps Android pacing.
class WrappedGlassCardShell extends StatelessWidget {
  final bool useLiveShader;
  final WrappedPalette palette;
  final Widget child;

  const WrappedGlassCardShell({
    super.key,
    required this.useLiveShader,
    required this.palette,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(28);
    final inner = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.glow.withValues(alpha: 0.24),
            const Color(0x88100C16),
            palette.spill.withValues(alpha: 0.20),
          ],
          stops: const [0.0, 0.5, 1.0],
        ),
        border: Border.all(
          color: palette.rimSecondary.withValues(alpha: 0.30),
          width: 1.0,
        ),
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
        child: child,
      ),
    );

    if (!useLiveShader) {
      return inner;
    }

    return LiquidSurface(
      borderRadius: radius,
      lensRim: true,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
        child: child,
      ),
    );
  }
}

class _CardEyebrow extends StatelessWidget {
  final String text;
  final String trailing;
  final WrappedPalette palette;

  const _CardEyebrow({
    required this.text,
    this.trailing = '',
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
              color: palette.rimSecondary,
            ),
          ),
        ),
        if (trailing.isNotEmpty)
          Text(
            trailing,
            style: TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.58),
            ),
          ),
      ],
    );
  }
}

class _InnerTile extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const _InnerTile({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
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

/// Card 1 — Cover / Archetype Hero
class WrappedHeroCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;
  final String rangeLabel;

  const WrappedHeroCard({
    super.key,
    required this.dna,
    required this.palette,
    required this.rangeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final spanText = (dna.firstPlayDate != null && dna.lastPlayDate != null)
        ? '${_shortDate(dna.firstPlayDate!)} – ${_shortDate(dna.lastPlayDate!)}'
        : rangeLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'YOUR LISTENING DNA',
          trailing: '01 / 07',
          palette: palette,
        ),
        const SizedBox(height: 22),
        Center(
          child: SizedBox(
            width: 152,
            height: 152,
            child: CustomPaint(
              painter: _WrappedOrbPainter(palette: palette),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FluidCounter(
                      value: dna.totalPlays,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                        height: 1.0,
                        letterSpacing: -1.2,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      dna.totalPlays == 1 ? 'PLAY' : 'PLAYS',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                        color: palette.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          dna.personaTitle.isNotEmpty ? dna.personaTitle : dna.moodHeadline,
          style: const TextStyle(
            fontFamily: 'Unageo',
            fontSize: 32,
            height: 1.06,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.9,
            color: AppTheme.primaryColor1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          dna.personaSubtitle,
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 14.5,
            height: 1.38,
            color: Colors.white.withValues(alpha: 0.78),
          ),
        ),
        const SizedBox(height: 18),
        _InnerTile(
          child: ValueListenableBuilder<ActiveSessionProgress>(
            valueListenable: ListenStatsStore.activeSession,
            builder: (_, session, __) {
              final secs = (session.elapsedMs / 1000).floor();
              final mins = secs ~/ 60;
              final rem = secs % 60;
              final sessionText = session.playing && session.trackId.isNotEmpty
                  ? 'Live session · ${mins}m ${rem.toString().padLeft(2, '0')}s'
                  : '$rangeLabel · $spanText';
              return Row(
                children: [
                  Icon(
                    session.playing
                        ? Icons.graphic_eq_rounded
                        : Icons.calendar_today_rounded,
                    size: 16,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      sessionText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Tap edges or swipe to glide through your live cards.',
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 12,
            color: Colors.white.withValues(alpha: 0.52),
          ),
        ),
      ],
    );
  }
}

class _WrappedOrbPainter extends CustomPainter {
  final WrappedPalette palette;
  const _WrappedOrbPainter({required this.palette});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(
      c,
      size.shortestSide * 0.48,
      Paint()
        ..shader = RadialGradient(
          colors: [
            palette.glow.withValues(alpha: 0.55),
            palette.spill.withValues(alpha: 0.25),
            Colors.transparent,
          ],
          stops: const [0.0, 0.58, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: size.shortestSide * 0.5)),
    );

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = palette.rimSecondary.withValues(alpha: 0.34);
    for (final (rx, ry, rot) in const [
      (56.0, 34.0, -0.42),
      (68.0, 42.0, 0.26),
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
    canvas.drawCircle(
      c + const Offset(48, -28),
      4.5,
      Paint()..color = palette.accent,
    );
  }

  @override
  bool shouldRepaint(covariant _WrappedOrbPainter old) =>
      old.palette != palette;
}

/// Card 2 — Time, Biggest Day & Rhythm
class WrappedTimeCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedTimeCard({
    super.key,
    required this.dna,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final hasTracked = dna.trackedMs > 0;
    final weekendPct = (dna.weekendShare * 100).round().clamp(0, 100);
    final weekdayPct = 100 - weekendPct;
    final big = dna.biggestDay;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'TIME & RHYTHM',
          trailing: '02 / 07',
          palette: palette,
        ),
        const SizedBox(height: 18),
        FluidCounter(
          value: hasTracked ? dna.trackedMinutes : dna.totalPlays,
          style: const TextStyle(
            fontFamily: 'Unageo',
            fontSize: 48,
            height: 1.0,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.4,
            color: AppTheme.primaryColor1,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          hasTracked
              ? 'tracked minutes listened'
              : 'recorded plays in this window',
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: palette.accent,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hasTracked && dna.trackedSince != null
              ? 'Live time tracked accurately since ${_shortDate(dna.trackedSince!)}.'
              : 'Exact minutes start accumulating as you play songs.',
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 12.5,
            color: Colors.white.withValues(alpha: 0.62),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: _InnerTile(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TRACKS',
                      style: _miniLabelStyle,
                    ),
                    const SizedBox(height: 4),
                    FluidCounter(
                      value: dna.distinctTrackCount,
                      style: _tileNumStyle,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _InnerTile(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'COMPLETED',
                      style: _miniLabelStyle,
                    ),
                    const SizedBox(height: 4),
                    FluidCounter(
                      value: dna.completedPlays,
                      style: _tileNumStyle,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (big != null) ...[
          const SizedBox(height: 12),
          _InnerTile(
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 22, color: palette.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('BIGGEST LISTENING DAY', style: _miniLabelStyle),
                      const SizedBox(height: 2),
                      Text(
                        '${_shortDate(big.date)} · ${big.plays} ${big.plays == 1 ? 'play' : 'plays'}'
                        '${big.trackedMinutes > 0 ? ' · ${big.trackedMinutes}m' : ''}',
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        const Text('WEEKDAY VS WEEKEND', style: _miniLabelStyle),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 10,
            child: Row(
              children: [
                Expanded(
                  flex: math.max(1, weekdayPct),
                  child: ColoredBox(color: palette.rimSecondary),
                ),
                const SizedBox(width: 2),
                Expanded(
                  flex: math.max(1, weekendPct),
                  child: ColoredBox(color: palette.accent),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Weekdays $weekdayPct%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _legendStyle,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Weekends $weekendPct%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _legendStyle,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Card 3 — Peak Mood & 24-Hour Clock
class WrappedMoodCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedMoodCard({
    super.key,
    required this.dna,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final maxWin = dna.windowCounts.fold<int>(0, math.max);
    final hourly =
        dna.hourlyCounts.length == 24 ? dna.hourlyCounts : List.filled(24, 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'PEAK MOOD & CLOCK',
          trailing: '03 / 07',
          palette: palette,
        ),
        const SizedBox(height: 16),
        Text(
          dna.moodHeadline,
          style: const TextStyle(
            fontFamily: 'Unageo',
            fontSize: 28,
            height: 1.08,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: AppTheme.primaryColor1,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Peak hour around ${_hourLabel(dna.peakHour)} · Most active ${dna.topMood.rangeLabel}',
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 13,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 20),
        _InnerTile(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
          child: SizedBox(
            height: 112,
            width: double.infinity,
            child: CustomPaint(
              painter: _HourlyCurvePainter(
                counts: hourly,
                peakHour: dna.peakHour,
                palette: palette,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('12a', style: _legendStyle),
            Text('6a', style: _legendStyle),
            Text('12p', style: _legendStyle),
            Text('6p', style: _legendStyle),
            Text('11p', style: _legendStyle),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 54,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            end: maxWin > 0 ? dna.windowCounts[i] / maxWin : 0,
                          ),
                          duration: const Duration(milliseconds: 520),
                          curve: Curves.easeOutCubic,
                          builder: (_, ratio, __) => Container(
                            height: 8 + (ratio.clamp(0.0, 1.0) * 44),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: i == dna.topMood.index && maxWin > 0
                                  ? palette.accent
                                  : Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      DnaMoodWindow.values[i].compactRange,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                    Text(
                      DnaMoodWindow.values[i].shortLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _legendStyle,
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

class _HourlyCurvePainter extends CustomPainter {
  final List<int> counts;
  final int peakHour;
  final WrappedPalette palette;
  const _HourlyCurvePainter({
    required this.counts,
    required this.peakHour,
    required this.palette,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final maxVal = counts.fold<int>(0, math.max);
    if (maxVal == 0) {
      canvas.drawLine(
        Offset(0, size.height - 6),
        Offset(size.width, size.height - 6),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.2)
          ..strokeWidth = 1.5,
      );
      return;
    }

    final pts = <Offset>[
      for (var h = 0; h < 24; h++)
        Offset(
          size.width * (h / 23),
          size.height - 10 - (counts[h] / maxVal) * (size.height - 22),
        ),
    ];

    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final mid = Offset(
        (pts[i - 1].dx + pts[i].dx) / 2,
        (pts[i - 1].dy + pts[i].dy) / 2,
      );
      line.quadraticBezierTo(pts[i - 1].dx, pts[i - 1].dy, mid.dx, mid.dy);
    }
    line.lineTo(pts.last.dx, pts.last.dy);

    final fill = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            palette.accent.withValues(alpha: 0.36),
            Colors.transparent,
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = palette.accent,
    );

    final peak = pts[peakHour.clamp(0, 23)];
    canvas.drawCircle(
      peak,
      8,
      Paint()..color = palette.accent.withValues(alpha: 0.28),
    );
    canvas.drawCircle(peak, 4, Paint()..color = AppTheme.primaryColor1);
  }

  @override
  bool shouldRepaint(covariant _HourlyCurvePainter old) =>
      old.peakHour != peakHour || old.palette != palette || old.counts != counts;
}

/// Card 4 — Top Artists & #1 Loyalty Share
class WrappedArtistsCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedArtistsCard({
    super.key,
    required this.dna,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final artists =
        dna.topArtistsRanked.isNotEmpty ? dna.topArtistsRanked : dna.topArtists;
    final maxPlays = artists.isEmpty ? 1 : artists.first.plays;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'TOP ARTISTS & LOYALTY',
          trailing: '04 / 07',
          palette: palette,
        ),
        const SizedBox(height: 16),
        if (artists.isNotEmpty) ...[
          Text(
            artists.first.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Unageo',
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.7,
              color: AppTheme.primaryColor1,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${dna.topArtistSharePercent}% of your listening went to your #1 artist',
            style: TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: palette.accent,
            ),
          ),
        ] else
          const Text(
            'No artists ranked yet',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryColor1,
            ),
          ),
        const SizedBox(height: 18),
        for (var i = 0; i < artists.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _WrappedArtistRow(
            rank: i + 1,
            artist: artists[i],
            share: artists[i].plays / math.max(1, maxPlays),
            palette: palette,
            onTap: () => ArtistDeepDiveSheet.open(
              context,
              artist: artists[i],
              isDemo: dna.isDemo,
            ),
          ),
        ],
      ],
    );
  }
}

class _WrappedArtistRow extends StatelessWidget {
  final int rank;
  final ListeningDnaArtist artist;
  final double share;
  final WrappedPalette palette;
  final VoidCallback onTap;

  const _WrappedArtistRow({
    required this.rank,
    required this.artist,
    required this.share,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final minLabel =
        artist.trackedMinutes > 0 ? ' · ${artist.trackedMinutes}m' : '';
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(14),
      pressScale: 0.975,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: Text(
                '$rank',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: rank == 1 ? palette.accent : Colors.white54,
                ),
              ),
            ),
            AfterglowArtworkBox(
              imageUrl: artist.artworkUrl,
              fallbackUrl: artist.fallbackArtworkUrl,
              width: 44,
              height: 44,
              radius: 12,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Unageo',
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor1,
                          ),
                        ),
                      ),
                      Text(
                        '${artist.plays}$minLabel',
                        style: _legendStyle,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 5,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                              color: Colors.white.withValues(alpha: 0.10)),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: share.clamp(0.08, 1.0)),
                            duration: const Duration(milliseconds: 520),
                            curve: Curves.easeOutCubic,
                            builder: (_, w, __) => FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: w,
                              child: ColoredBox(
                                color: rank == 1
                                    ? palette.accent
                                    : palette.rimSecondary
                                        .withValues(alpha: 0.72),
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
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: Colors.white.withValues(alpha: 0.36),
            ),
          ],
        ),
      ),
    );
  }
}

/// Card 5 — Top Tracks, Obsession & Top Albums
class WrappedTracksCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedTracksCard({
    super.key,
    required this.dna,
    required this.palette,
  });

  void _playTrack(BuildContext context, List<Track> tracks, int index) {
    try {
      context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracks, title: 'Wrapped Top Tracks'),
            idx: index,
            doPlay: true,
          );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final tracks = dna.topTracks;
    final obsession = dna.obsessionTrack;
    final trackObjs = [for (final t in tracks) t.track];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'TOP TRACKS & OBSESSION',
          trailing: '05 / 07',
          palette: palette,
        ),
        const SizedBox(height: 16),
        if (obsession != null)
          _InnerTile(
            child: Row(
              children: [
                AfterglowArtworkBox(
                  imageUrl: obsession.track.thumbnail.url,
                  fallbackUrl: obsession.track.thumbnail.urlLow,
                  width: 56,
                  height: 56,
                  radius: 13,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SINGLE-TRACK OBSESSION',
                        style: _miniLabelStyle.copyWith(color: palette.accent),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        obsession.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                      Text(
                        'Played ${obsession.plays}× · ${obsession.peakDayPlays}× on ${_shortDate(obsession.peakDay)}',
                        style: _legendStyle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          const Text(
            'Top Tracks',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryColor1,
            ),
          ),
        const SizedBox(height: 14),
        for (var i = 0; i < tracks.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          AfterglowPressSurface(
            borderRadius: BorderRadius.circular(14),
            pressScale: 0.97,
            onTap: dna.isDemo ? null : () => _playTrack(context, trackObjs, i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: i == 0 ? palette.accent : Colors.white54,
                      ),
                    ),
                  ),
                  AfterglowArtworkBox(
                    imageUrl: tracks[i].track.thumbnail.url,
                    fallbackUrl: tracks[i].track.thumbnail.urlLow,
                    width: 40,
                    height: 40,
                    radius: 9,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tracks[i].track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Unageo',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor1,
                          ),
                        ),
                        Text(
                          tracks[i].track.artists.isNotEmpty
                              ? tracks[i].track.artists.first.name
                              : 'Unknown artist',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _legendStyle,
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${tracks[i].plays}×',
                    style: TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: palette.rimSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (dna.topAlbums.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('TOP ALBUM', style: _miniLabelStyle),
          const SizedBox(height: 6),
          Text(
            '${dna.topAlbums.first.title} · ${dna.topAlbums.first.plays} plays',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Unageo',
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryColor1,
            ),
          ),
        ],
      ],
    );
  }
}

/// Card 6 — Sound Palette (Genres & Languages, graceful fallback when sparse)
class WrappedPaletteCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedPaletteCard({
    super.key,
    required this.dna,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final hasTags = dna.topGenres.isNotEmpty || dna.topLanguages.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'SOUND PALETTE',
          trailing: '06 / 07',
          palette: palette,
        ),
        const SizedBox(height: 16),
        Text(
          hasTags ? 'Your Sonic Signature' : 'Variety & Exploration',
          style: const TextStyle(
            fontFamily: 'Unageo',
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: AppTheme.primaryColor1,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hasTags
              ? 'Built purely from normalized local genre & language metadata.'
              : 'Genre tags are sparse right now — here is how diverse your rotation is.',
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 13.5,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 20),
        if (dna.topGenres.isNotEmpty) ...[
          const Text('GENRES', style: _miniLabelStyle),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in dna.topGenres)
                _TagBubble(tag: tag, color: palette.accent),
            ],
          ),
          const SizedBox(height: 18),
        ],
        if (dna.topLanguages.isNotEmpty) ...[
          const Text('LANGUAGES', style: _miniLabelStyle),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in dna.topLanguages)
                _TagBubble(tag: tag, color: palette.rimSecondary),
            ],
          ),
        ],
        if (!hasTags)
          Row(
            children: [
              Expanded(
                child: _InnerTile(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ARTISTS', style: _miniLabelStyle),
                      const SizedBox(height: 4),
                      FluidCounter(
                        value: dna.distinctArtistCount,
                        style: _tileNumStyle,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _InnerTile(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('UNIQUE TRACKS', style: _miniLabelStyle),
                      const SizedBox(height: 4),
                      FluidCounter(
                        value: dna.distinctTrackCount,
                        style: _tileNumStyle,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _TagBubble extends StatelessWidget {
  final ListeningDnaTag tag;
  final Color color;
  const _TagBubble({required this.tag, required this.color});

  @override
  Widget build(BuildContext context) {
    final pct = (tag.share * 100).round();
    final scale = (13.0 + tag.share * 8.0).clamp(13.0, 20.0);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 14 + (tag.share * 8),
        vertical: 9 + (tag.share * 4),
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.16),
        border: Border.all(
          color: color.withValues(alpha: 0.45),
          width: 0.9,
        ),
      ),
      child: Text(
        '${tag.label} · ${pct > 0 ? '$pct%' : '${tag.count}'}',
        style: TextStyle(
          fontFamily: 'Unageo',
          fontSize: scale,
          fontWeight: FontWeight.w700,
          color: AppTheme.primaryColor1,
        ),
      ),
    );
  }
}

/// Card 7 — Streaks, Discovery, Stick vs. Skip Rate & Share
class WrappedStreaksShareCard extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;
  final VoidCallback onShare;
  final bool sharing;

  const WrappedStreaksShareCard({
    super.key,
    required this.dna,
    required this.palette,
    required this.onShare,
    this.sharing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CardEyebrow(
          text: 'STREAKS & DISCOVERY',
          trailing: '07 / 07',
          palette: palette,
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _InnerTile(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('CURRENT STREAK', style: _miniLabelStyle),
                    const SizedBox(height: 4),
                    FluidCounter(
                      value: dna.streakDays,
                      suffix: dna.streakDays == 1 ? ' day' : ' days',
                      style: _tileNumStyle,
                    ),
                    Text('Best: ${dna.bestStreakDays}d', style: _legendStyle),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _InnerTile(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('DISCOVERY', style: _miniLabelStyle),
                    const SizedBox(height: 4),
                    FluidCounter(
                      value: dna.discoveryPercent,
                      suffix: '%',
                      style: _tileNumStyle.copyWith(color: palette.rimSecondary),
                    ),
                    Text('${dna.firstPlays} new artists', style: _legendStyle),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (var i = 0; i < dna.lastSevenDays.length; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: dna.lastSevenDays[i].listened
                        ? palette.accent.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.04),
                    border: Border.all(
                      color: dna.lastSevenDays[i].isToday
                          ? palette.accent
                          : Colors.white.withValues(alpha: 0.10),
                      width: dna.lastSevenDays[i].isToday ? 1.2 : 0.8,
                    ),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dna.lastSevenDays[i].listened
                              ? palette.accent
                              : Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        dna.lastSevenDays[i].label,
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        _InnerTile(
          child: Row(
            children: [
              Icon(Icons.verified_outlined, size: 20, color: palette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('STICK VS. SKIP RATE', style: _miniLabelStyle),
                    const SizedBox(height: 2),
                    Text(
                      dna.stickRatePercent != null
                          ? '${dna.stickRatePercent}% stick rate · ${dna.fastSkipCount} fast skips (<12s)'
                          : 'No fast skips logged yet',
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryColor1,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AfterglowPressSurface(
          key: const ValueKey('wrapped_share_button'),
          borderRadius: BorderRadius.circular(999),
          pressScale: 0.96,
          onTap: sharing ? null : onShare,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: LinearGradient(
                colors: [palette.accent, palette.rimSecondary],
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  sharing ? Icons.hourglass_top_rounded : Icons.ios_share_rounded,
                  size: 18,
                  color: const Color(0xFF130E18),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    sharing ? 'Preparing card…' : 'Share Wrapped Card',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF130E18),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

const _miniLabelStyle = TextStyle(
  fontFamily: 'Unageo',
  fontSize: 9.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.2,
  color: AppTheme.mutedColor,
);

const _tileNumStyle = TextStyle(
  fontFamily: 'Unageo',
  fontSize: 24,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.6,
  color: AppTheme.primaryColor1,
);

const _legendStyle = TextStyle(
  fontFamily: 'Gilroy',
  fontSize: 11.5,
  fontWeight: FontWeight.w500,
  color: Color(0xFFB5AECC),
);
