import 'dart:io';
import 'dart:ui' as ui;

import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Captures [boundaryKey] into a crisp PNG and opens the platform share sheet.
Future<void> shareWrappedPoster({
  required GlobalKey boundaryKey,
  required ListeningDna dna,
}) async {
  try {
    final boundary = boundaryKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      SnackbarService.showMessage('Wrapped card is not ready yet');
      return;
    }
    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) {
      SnackbarService.showMessage('Could not render Wrapped PNG');
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/bloomee_wrapped_${dna.range.name}_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(byteData.buffer.asUint8List());
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        subject: 'My Bloomee Listening DNA (${dna.range.fullLabel})',
      ),
    );
  } catch (_) {
    SnackbarService.showMessage('Could not share Wrapped card');
  }
}

/// 9:16 shareable poster rendered offscreen for high-DPI PNG export.
class WrappedSharePoster extends StatelessWidget {
  final ListeningDna dna;
  final WrappedPalette palette;

  const WrappedSharePoster({
    super.key,
    required this.dna,
    required this.palette,
  });

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _fmtDate(DateTime d) => '${_months[d.month - 1]} ${d.day}';

  @override
  Widget build(BuildContext context) {
    final topTrack = dna.topTracks.isNotEmpty ? dna.topTracks.first : null;
    final bigDay = dna.biggestDay;

    return Container(
      width: 360,
      height: 640,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF0B090E),
        gradient: RadialGradient(
          center: const Alignment(-0.7, -0.75),
          radius: 1.4,
          colors: [
            palette.glow.withValues(alpha: 0.65),
            palette.spill.withValues(alpha: 0.34),
            const Color(0xFF0B090E),
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          color: const Color(0xAA120E19),
          border: Border.all(
            color: palette.rimSecondary.withValues(alpha: 0.38),
            width: 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'bloomee.',
                  style: TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: palette.accent,
                  ),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.09),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    dna.isDemo ? 'DEMO' : dna.range.pillLabel.toUpperCase(),
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Text(
              'LISTENING DNA',
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                color: palette.rimSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              dna.personaTitle.isNotEmpty ? dna.personaTitle : dna.moodHeadline,
              maxLines: 2,
              style: const TextStyle(
                fontFamily: 'Unageo',
                fontSize: 30,
                height: 1.06,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.8,
                color: AppTheme.primaryColor1,
              ),
            ),
            const SizedBox(height: 22),
            if (dna.topArtists.isNotEmpty) ...[
              Text(
                dna.topArtistSharePercent > 0
                    ? 'TOP ARTISTS · ${dna.topArtistSharePercent}% LOYALTY TO #1'
                    : 'TOP ARTISTS',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < dna.topArtists.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontFamily: 'Unageo',
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: i == 0 ? palette.accent : Colors.white54,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          dna.topArtists[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Unageo',
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor1,
                          ),
                        ),
                      ),
                      Text(
                        '${dna.topArtists[i].plays}',
                        style: const TextStyle(
                          fontFamily: 'Gilroy',
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
            if (topTrack != null) ...[
              const SizedBox(height: 14),
              Text(
                'TOP TRACK',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                topTrack.track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryColor1,
                ),
              ),
              Text(
                '${topTrack.track.artists.isNotEmpty ? topTrack.track.artists.first.name : ''} · ${topTrack.plays} plays',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 12.5,
                  color: Colors.white70,
                ),
              ),
            ],
            const Spacer(),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _PosterStat(
                  label: 'PLAYS',
                  value: '${dna.totalPlays}',
                ),
                if (dna.trackedMinutes > 0)
                  _PosterStat(
                    label: 'MINUTES',
                    value: '${dna.trackedMinutes}',
                  ),
                _PosterStat(
                  label: 'STREAK',
                  value: '${dna.streakDays}d',
                ),
                _PosterStat(
                  label: 'DISCOVERY',
                  value: '${dna.discoveryPercent}%',
                ),
                if (dna.stickRatePercent != null)
                  _PosterStat(
                    label: 'STICK RATE',
                    value: '${dna.stickRatePercent}%',
                  ),
                if (bigDay != null)
                  _PosterStat(
                    label: 'BIGGEST DAY',
                    value: _fmtDate(bigDay.date),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              dna.isDemo
                  ? 'Sample preview · Play music locally to replace'
                  : '100% local on-device listening history',
              style: TextStyle(
                fontFamily: 'Gilroy',
                fontSize: 10.5,
                color: Colors.white.withValues(alpha: 0.54),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterStat extends StatelessWidget {
  final String label;
  final String value;
  const _PosterStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 124,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: 0.07),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color: Colors.white.withValues(alpha: 0.58),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              fontFamily: 'Unageo',
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryColor1,
            ),
          ),
        ],
      ),
    );
  }
}
