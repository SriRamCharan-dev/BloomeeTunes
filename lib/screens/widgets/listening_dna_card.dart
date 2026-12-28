import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/material.dart';

/// Liquid-glass **Listening DNA** card computed 100% locally on device.
/// Displays top time-of-day mood, 4-part mood distribution bar, listening
/// streak, plays/favorites/discovery KPIs, and top 3 artists.
class ListeningDnaCard extends StatelessWidget {
  final Future<ListeningDna>? future;
  const ListeningDnaCard({super.key, this.future});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ListeningDna>(
      future: future ?? loadListeningDna(),
      builder: (context, snapshot) {
        final dna = snapshot.data;
        return LiquidSurface(
          borderRadius: BorderRadius.circular(25),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: dna == null
                ? const SizedBox(
                    height: 92,
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppTheme.accentColor1,
                      ),
                    ),
                  )
                : dna.isEmpty
                    ? _emptyState()
                    : _content(dna),
          ),
        );
      },
    );
  }

  Widget _emptyState() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'LISTENING DNA',
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            color: AppTheme.accentColor1,
          ),
        ),
        SizedBox(height: 6),
        Text(
          'Play a few tracks to unlock your taste profile',
          style: TextStyle(
            fontFamily: 'Unageo',
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: AppTheme.primaryColor1,
          ),
        ),
        SizedBox(height: 4),
        Text(
          'Your top mood, streaks, favorite artists, and discovery ratio stay 100% local on this device.',
          style: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 13,
            height: 1.35,
            color: AppTheme.mutedColor,
          ),
        ),
      ],
    );
  }

  Widget _content(ListeningDna dna) {
    const moodColors = <Color>[
      Color(0xFFFFD8A8), // Morning amber
      Color(0xFFFFB2BE), // Afternoon rose
      Color(0xFFC084FC), // Evening violet
      Color(0xFF6366F1), // Night indigo
    ];
    const moodLabels = <String>['AM', 'PM', 'Eve', 'Night'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'LISTENING DNA',
                    style: TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                      color: AppTheme.accentColor1,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    dna.moodHeadline,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: AppTheme.glassPill(radius: 999, active: dna.streakDays > 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.local_fire_department_rounded,
                    size: 14,
                    color: AppTheme.accentColor1,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${dna.streakDays}d streak',
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // 4-part mood distribution bar
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 7,
            child: Row(
              children: [
                for (var i = 0; i < 4; i++)
                  if (dna.dayPartShares[i] > 0.01)
                    Expanded(
                      flex: (dna.dayPartShares[i] * 1000).round().clamp(1, 1000),
                      child: ColoredBox(color: moodColors[i]),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 0; i < 4; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: moodColors[i],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${moodLabels[i]} ${(dna.dayPartShares[i] * 100).round()}%',
                    style: const TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 11,
                      fontFeatures: [FontFeature.tabularFigures()],
                      color: AppTheme.mutedColor,
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 14),
        // 3 compact KPI pills
        Row(
          children: [
            Expanded(child: _kpi('Plays', '${dna.totalPlays}')),
            const SizedBox(width: 8),
            Expanded(child: _kpi('Favorites', '${dna.favoriteCount}')),
            const SizedBox(width: 8),
            Expanded(child: _kpi('Discovery', '${dna.discoveryPercent}%')),
          ],
        ),
        if (dna.topArtists.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            'Top Artists',
            style: TextStyle(
              fontFamily: 'Unageo',
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryColor2,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < dna.topArtists.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.06),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '#${i + 1}',
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.accentColor1,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        dna.topArtists[i].$1,
                        style: const TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _kpi(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontFamily: 'Unageo',
              fontSize: 17,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
              color: AppTheme.primaryColor1,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 11.5,
              color: AppTheme.mutedColor,
            ),
          ),
        ],
      ),
    );
  }
}
