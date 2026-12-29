import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/plugins/blocs/plugin/plugin_bloc.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_liquid_theme.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/recommendations/artist_deep_dive.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatDate(DateTime date) =>
    '${_months[date.month - 1]} ${date.day}, ${date.year}';

IconData _milestoneIcon(ArtistMilestoneKind kind) => switch (kind) {
      ArtistMilestoneKind.plays10 => Icons.trending_up_rounded,
      ArtistMilestoneKind.plays25 => Icons.favorite_rounded,
      ArtistMilestoneKind.plays50 => Icons.local_fire_department_rounded,
      ArtistMilestoneKind.plays100 => Icons.workspace_premium_rounded,
      ArtistMilestoneKind.tracked1Hour => Icons.schedule_rounded,
      ArtistMilestoneKind.streak7Days => Icons.bolt_rounded,
      ArtistMilestoneKind.loyaltyTop1 => Icons.emoji_events_rounded,
    };

/// All-Time local stats and milestones modal sheet for a single artist, opened
/// from Wrapped Card 4 or Settings' compact `ListeningDnaCard`.
class ArtistDeepDiveSheet extends StatefulWidget {
  final ListeningDnaArtist artist;
  final bool isDemo;
  final Future<ArtistDeepDiveStats>? statsFuture;
  final WrappedPalette? initialPalette;

  const ArtistDeepDiveSheet({
    super.key,
    required this.artist,
    this.isDemo = false,
    this.statsFuture,
    this.initialPalette,
  });

  static Future<void> open(
    BuildContext context, {
    required ListeningDnaArtist artist,
    bool isDemo = false,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xF2100C16),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => ArtistDeepDiveSheet(
        artist: artist,
        isDemo: isDemo,
      ),
    );
  }

  @override
  State<ArtistDeepDiveSheet> createState() => _ArtistDeepDiveSheetState();
}

class _ArtistDeepDiveSheetState extends State<ArtistDeepDiveSheet> {
  late Future<ArtistDeepDiveStats> _future;
  late WrappedPalette _palette =
      widget.initialPalette ?? WrappedPalette.eclipse;
  VoidCallback? _cancelPalette;
  String _resolvedArtKey = '';
  bool _startingRadio = false;

  @override
  void initState() {
    super.initState();
    _future = widget.statsFuture ??
        loadArtistDeepDive(
          artist: widget.artist,
          isDemo: widget.isDemo,
        );
    _resolvePalette(widget.artist.artworkUrl, widget.artist.fallbackArtworkUrl);
  }

  void _resolvePalette(String url, String fallbackUrl) {
    if (widget.initialPalette != null) return;
    final key = url.isNotEmpty ? url : fallbackUrl;
    if (key.isEmpty || key == _resolvedArtKey) return;
    _resolvedArtKey = key;
    _cancelPalette?.call();
    _cancelPalette = null;

    final cached = AmbientPaletteCache.get(key);
    if (cached != null) {
      _palette = WrappedPalette.fromAmbient(cached);
      return;
    }

    AmbientPaletteCache.resolve(
      url,
      fallbackUrl: fallbackUrl.isNotEmpty ? fallbackUrl : null,
      onCancelReady: (cancel) => _cancelPalette = cancel,
    ).then((resolved) {
      if (!mounted || _resolvedArtKey != key) return;
      setState(() => _palette = WrappedPalette.fromAmbient(resolved));
    });
  }

  @override
  void dispose() {
    _cancelPalette?.call();
    super.dispose();
  }

  void _playTracks(
    BuildContext context,
    List<Track> tracks, {
    required String title,
    int index = 0,
    bool isDemo = false,
  }) {
    if (isDemo) {
      SnackbarService.showMessage(
        'Demo preview — playback uses your local history',
      );
      return;
    }
    if (tracks.isEmpty) return;
    try {
      context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: tracks, title: title),
            idx: index,
            doPlay: true,
          );
    } catch (_) {
      SnackbarService.showMessage('Player is not ready yet');
    }
  }

  Future<void> _startRadio(BuildContext context, ArtistDeepDiveStats stats) async {
    if (_startingRadio) return;
    if (stats.isDemo) {
      SnackbarService.showMessage(
        'Demo preview — live radio uses your local history',
      );
      return;
    }
    if (stats.topTracks.isEmpty) {
      SnackbarService.showMessage('No local tracks found for ${stats.artistName}');
      return;
    }

    setState(() => _startingRadio = true);
    try {
      final topTrack = stats.topTracks.first.track;
      final pluginId = pluginIdOf(topTrack.id);
      final localId = localIdOf(topTrack.id);

      Set<String> loadedIds = const {};
      try {
        loadedIds = context.read<PluginBloc>().state.loadedPluginIds;
      } catch (_) {}

      List<Track> radioTracks = const [];
      if (pluginId != null &&
          pluginId.isNotEmpty &&
          pluginId != kLocalPluginId &&
          localId != null &&
          localId.isNotEmpty &&
          loadedIds.contains(pluginId)) {
        try {
          final response = await ServiceLocator.pluginService
              .execute(
                pluginId: pluginId,
                request: PluginRequest.contentResolver(
                  ContentResolverCommand.getRadioTracks(id: localId),
                ),
              )
              .timeout(const Duration(seconds: 6));
          if (response is PluginResponse_MoreTracks) {
            radioTracks = response.field0.items;
          }
        } catch (_) {
          // Fall through cleanly to local top tracks below.
        }
      }

      if (!context.mounted) return;
      if (radioTracks.isNotEmpty) {
        _playTracks(
          context,
          radioTracks,
          title: '${stats.artistName} Radio',
        );
      } else {
        final fallback = [for (final t in stats.topTracks) t.track];
        _playTracks(
          context,
          fallback,
          title: '${stats.artistName} Top Tracks',
        );
        SnackbarService.showMessage(
          'Radio unavailable — playing your top ${stats.artistName} tracks',
        );
      }
    } finally {
      if (mounted) setState(() => _startingRadio = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 18;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 220,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(28)),
                  gradient: RadialGradient(
                    center: const Alignment(0, -1.05),
                    radius: 1.15,
                    colors: [
                      _palette.glow.withValues(alpha: 0.44),
                      _palette.spill.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.52, 1.0],
                  ),
                ),
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Colors.white.withValues(alpha: 0.24),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 14, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              'ALL-TIME ARTIST',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Unageo',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                                color: _palette.rimSecondary,
                              ),
                            ),
                          ),
                          if (widget.isDemo) ...[
                            const SizedBox(width: 8),
                            const _PillTag(
                              label: 'Demo preview',
                              tint: Color(0xFFC4B5FD),
                            ),
                          ],
                        ],
                      ),
                    ),
                    AfterglowIconButton(
                      icon: Icons.close_rounded,
                      size: 34,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: FutureBuilder<ArtistDeepDiveStats>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppTheme.accentColor1,
                          ),
                        ),
                      );
                    }
                    if (snapshot.hasError) {
                      return Padding(
                        padding: EdgeInsets.fromLTRB(20, 28, 20, bottomPad),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Could not load artist stats right now.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Gilroy',
                                fontSize: 13.5,
                                color: AppTheme.primaryColor1,
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: () => setState(() {
                                _future = loadArtistDeepDive(
                                  artist: widget.artist,
                                  isDemo: widget.isDemo,
                                );
                              }),
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      );
                    }

                    final stats = snapshot.data!;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      _resolvePalette(
                        stats.artworkUrl,
                        stats.fallbackArtworkUrl,
                      );
                    });

                    return SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(18, 6, 18, bottomPad),
                      child: _DeepDiveBody(
                        stats: stats,
                        palette: _palette,
                        startingRadio: _startingRadio,
                        onStartRadio: () => _startRadio(context, stats),
                        onPlayTopTracks: () => _playTracks(
                          context,
                          [for (final t in stats.topTracks) t.track],
                          title: '${stats.artistName} Top Tracks',
                          isDemo: stats.isDemo,
                        ),
                        onTapTrack: (index) => _playTracks(
                          context,
                          [for (final t in stats.topTracks) t.track],
                          title: '${stats.artistName} Top Tracks',
                          index: index,
                          isDemo: stats.isDemo,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeepDiveBody extends StatelessWidget {
  final ArtistDeepDiveStats stats;
  final WrappedPalette palette;
  final bool startingRadio;
  final VoidCallback onStartRadio;
  final VoidCallback onPlayTopTracks;
  final ValueChanged<int> onTapTrack;

  const _DeepDiveBody({
    required this.stats,
    required this.palette,
    required this.startingRadio,
    required this.onStartRadio,
    required this.onPlayTopTracks,
    required this.onTapTrack,
  });

  @override
  Widget build(BuildContext context) {
    final trackedValue = stats.trackedMinutes > 0
        ? '${stats.trackedMinutes}m'
        : (stats.trackedMs > 0 ? '<1m' : '—');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AfterglowArtworkBox(
              imageUrl: stats.artworkUrl,
              fallbackUrl: stats.fallbackArtworkUrl,
              width: 68,
              height: 68,
              radius: 16,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stats.artistName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 22,
                      height: 1.12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (stats.rank > 0)
                        _PillTag(
                          label: '#${stats.rank} all time',
                          tint: palette.accent,
                        ),
                      if (stats.firstHeardAt != null)
                        Text(
                          'First heard ${_formatDate(stats.firstHeardAt!)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Gilroy',
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.68),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _StatTile(
                label: 'PLAYS',
                child: FluidCounter(
                  value: stats.totalPlays,
                  style: _statNumStyle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatTile(
                label: 'TRACKED',
                child: Text(trackedValue, style: _statNumStyle),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _StatTile(
                label: 'LOYALTY',
                child: Text(
                  '${stats.loyaltySharePercent}%',
                  style: _statNumStyle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatTile(
                label: 'BEST STREAK',
                child: Text(
                  '${stats.longestStreakDays}d',
                  style: _statNumStyle,
                ),
              ),
            ),
          ],
        ),
        if (stats.trackedMs == 0 && !stats.isDemo) ...[
          const SizedBox(height: 6),
          Text(
            'Exact minutes begin tracking on new plays.',
            style: TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.52),
            ),
          ),
        ] else if (stats.totalPlays > 0) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 13.5,
                color: palette.rimSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Most active ${stats.topMood.rangeLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Gilroy',
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.68),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (stats.topTracks.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: AfterglowPressSurface(
                  borderRadius: BorderRadius.circular(999),
                  pressScale: 0.97,
                  onTap: startingRadio ? null : onStartRadio,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        colors: [palette.accent, palette.rimSecondary],
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (startingRadio)
                          const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF130E18),
                            ),
                          )
                        else
                          const Icon(
                            Icons.radio_rounded,
                            size: 17,
                            color: Color(0xFF130E18),
                          ),
                        const SizedBox(width: 7),
                        const Flexible(
                          child: Text(
                            'Start Radio',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF130E18),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AfterglowPressSurface(
                  borderRadius: BorderRadius.circular(999),
                  pressScale: 0.97,
                  onTap: onPlayTopTracks,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: Colors.white.withValues(alpha: 0.08),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                        width: 0.9,
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.play_arrow_rounded,
                          size: 18,
                          color: AppTheme.primaryColor1,
                        ),
                        SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Play Top',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryColor1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        const Text('MILESTONES', style: _sectionLabelStyle),
        const SizedBox(height: 8),
        if (stats.milestones.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in stats.milestones)
                _MilestoneBadge(milestone: m, accent: palette.accent),
            ],
          ),
        if (stats.playsToNextMilestone != null &&
            stats.nextMilestoneLabel != null) ...[
          if (stats.milestones.isNotEmpty) const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: Colors.white.withValues(alpha: 0.045),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
                width: 0.85,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.flag_outlined,
                  size: 15,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${stats.playsToNextMilestone} more '
                    '${stats.playsToNextMilestone == 1 ? 'play' : 'plays'} '
                    'to unlock ${stats.nextMilestoneLabel}',
                    style: TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else if (stats.milestones.isEmpty)
          Text(
            'Keep listening to unlock artist milestones.',
            style: TextStyle(
              fontFamily: 'Gilroy',
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
        const SizedBox(height: 18),
        const Text('YOUR TOP TRACKS', style: _sectionLabelStyle),
        const SizedBox(height: 8),
        if (stats.topTracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No plays recorded for this artist yet.',
              style: TextStyle(
                fontFamily: 'Gilroy',
                fontSize: 12.5,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          )
        else
          for (var i = 0; i < stats.topTracks.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _DeepDiveTrackRow(
              rank: i + 1,
              entry: stats.topTracks[i],
              accent: palette.accent,
              onTap: () => onTapTrack(i),
            ),
          ],
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final Widget child;
  const _StatTile({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.10),
          width: 0.85,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _sectionLabelStyle),
          const SizedBox(height: 3),
          child,
        ],
      ),
    );
  }
}

class _PillTag extends StatelessWidget {
  final String label;
  final Color tint;
  const _PillTag({required this.label, required this.tint});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: tint.withValues(alpha: 0.16),
        border: Border.all(color: tint.withValues(alpha: 0.45), width: 0.85),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'Unageo',
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: tint,
        ),
      ),
    );
  }
}

class _MilestoneBadge extends StatelessWidget {
  final ArtistMilestone milestone;
  final Color accent;
  const _MilestoneBadge({required this.milestone, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: accent.withValues(alpha: 0.14),
        border: Border.all(color: accent.withValues(alpha: 0.42), width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_milestoneIcon(milestone.kind), size: 15, color: accent),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  milestone.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Unageo',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryColor1,
                  ),
                ),
                Text(
                  milestone.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Gilroy',
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.66),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeepDiveTrackRow extends StatelessWidget {
  final int rank;
  final ListeningDnaTrack entry;
  final Color accent;
  final VoidCallback onTap;

  const _DeepDiveTrackRow({
    required this.rank,
    required this.entry,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final playLabel = entry.plays == 1 ? '1 play' : '${entry.plays} plays';
    final minLabel =
        entry.trackedMinutes > 0 ? ' · ${entry.trackedMinutes}m' : '';
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(14),
      pressScale: 0.98,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: Colors.white.withValues(alpha: 0.045),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              child: Text(
                '$rank',
                style: TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: rank == 1 ? accent : Colors.white54,
                ),
              ),
            ),
            const SizedBox(width: 4),
            AfterglowArtworkBox(
              imageUrl: entry.track.thumbnail.url,
              fallbackUrl: entry.track.thumbnail.urlLow,
              width: 42,
              height: 42,
              radius: 10,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$playLabel$minLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 11.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.play_arrow_rounded,
              size: 20,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ],
        ),
      ),
    );
  }
}

const _sectionLabelStyle = TextStyle(
  fontFamily: 'Unageo',
  fontSize: 9.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.2,
  color: AppTheme.mutedColor,
);

const _statNumStyle = TextStyle(
  fontFamily: 'Unageo',
  fontSize: 22,
  height: 1.1,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.4,
  fontFeatures: [FontFeature.tabularFigures()],
  color: AppTheme.primaryColor1,
);
