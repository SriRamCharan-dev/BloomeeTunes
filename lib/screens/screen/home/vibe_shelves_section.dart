import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/screens/screen/home/my_mix_hero.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:flutter/material.dart';

/// Horizontal shelf of compact 2×2 artwork vibe-cluster cards (`On Repeat`,
/// `Rediscover`, `DayPart`, `Weekday/Weekend`, `genre` / `language` mixes).
/// Uses lightweight [AppTheme.panel] surfaces (no `LiquidSurface` shader).
class VibeShelvesSection extends StatelessWidget {
  final List<LocalVibeShelf> shelves;
  final ValueChanged<LocalVibeShelf> onOpen;
  final ValueChanged<LocalVibeShelf> onQuickPlay;

  const VibeShelvesSection({
    super.key,
    required this.shelves,
    required this.onOpen,
    required this.onQuickPlay,
  });

  static const double cardWidth = 156;
  static const double rowHeight = 224;

  @override
  Widget build(BuildContext context) {
    if (shelves.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 16, 10),
          child: Text(
            'Your Vibes',
            style: HomeSectionTitle.style,
          ),
        ),
        SizedBox(
          height: rowHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: shelves.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final shelf = shelves[index];
              return VibeClusterCard(
                shelf: shelf,
                onTap: () => onOpen(shelf),
                onQuickPlay: () => onQuickPlay(shelf),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Single local vibe-cluster card with 2×2 artwork collage and independent
/// quick-play glass pill button.
class VibeClusterCard extends StatelessWidget {
  final LocalVibeShelf shelf;
  final VoidCallback onTap;
  final VoidCallback onQuickPlay;

  const VibeClusterCard({
    super.key,
    required this.shelf,
    required this.onTap,
    required this.onQuickPlay,
  });

  @override
  Widget build(BuildContext context) {
    final count = shelf.tracks.length;
    return SizedBox(
      width: VibeShelvesSection.cardWidth,
      child: AfterglowPressSurface(
        borderRadius: BorderRadius.circular(18),
        pressScale: 0.97,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: AppTheme.panel(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                height: 134,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: MyMixArtworkCollage(
                        tracks: shelf.tracks,
                        size: 134,
                        radius: 13,
                      ),
                    ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: AfterglowPressSurface(
                        key: ValueKey('vibe_play_${shelf.id}'),
                        borderRadius: BorderRadius.circular(999),
                        pressScale: 0.88,
                        onTap: onQuickPlay,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: AppTheme.glassPill(radius: 999),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),
              Text(
                shelf.eyebrow,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: AppTheme.accentColor1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                shelf.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                  color: AppTheme.primaryColor1,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                '$count ${count == 1 ? 'track' : 'tracks'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withValues(alpha: 0.58),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton row matching [VibeShelvesSection] height while local vibe shelves load.
class VibeShelvesSkeleton extends StatelessWidget {
  const VibeShelvesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 16, 10),
          child: HomeSkeleton(width: 112, height: 22, radius: 6),
        ),
        SizedBox(
          height: VibeShelvesSection.rowHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: 3,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, __) => const HomeSkeleton(
              width: VibeShelvesSection.cardWidth,
              height: VibeShelvesSection.rowHeight,
              radius: 18,
            ),
          ),
        ),
      ],
    );
  }
}
