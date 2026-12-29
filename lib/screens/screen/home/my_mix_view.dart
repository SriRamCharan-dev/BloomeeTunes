import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home/my_mix_hero.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

/// Dedicated full-screen view for `My Mix`: shows the collage header,
/// DayPart badge, context summary, Play/Shuffle/Refresh/Save actions, and
/// complete tracklist over an artwork-tinted [AmbientField].
class MyMixView extends StatefulWidget {
  final PersonalMixResult initialMix;
  final Future<PersonalMixResult> Function()? onRefreshMix;

  const MyMixView({
    super.key,
    required this.initialMix,
    this.onRefreshMix,
  });

  @override
  State<MyMixView> createState() => _MyMixViewState();
}

class _MyMixViewState extends State<MyMixView> {
  late PersonalMixResult _mix = widget.initialMix;
  bool _refreshing = false;
  bool _saving = false;

  Future<void> _refresh() async {
    final fetcher = widget.onRefreshMix;
    if (fetcher == null || _refreshing) return;
    setState(() => _refreshing = true);
    try {
      final updated = await fetcher();
      if (!mounted) return;
      setState(() => _mix = updated);
    } catch (_) {
      if (mounted) {
        SnackbarService.showMessage('Could not refresh My Mix right now');
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _saveAsPlaylist() async {
    if (_saving || _mix.tracks.isEmpty) return;
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final dateStamp =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final name = '${_mix.title} · $dateStamp';
      final trackDao = TrackDAO(DBProvider.db);
      final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
      final id = await playlistDao.createPlaylist(
        name,
        subtitle: _mix.contextLine,
      );
      if (id == null) {
        SnackbarService.showMessage('Could not create playlist');
        return;
      }
      await playlistDao.addTracksToPlaylist(id, _mix.tracks);
      SnackbarService.showMessage('Saved "$name" to Library');
    } catch (_) {
      SnackbarService.showMessage('Failed to save playlist');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _play({int index = 0, bool shuffle = false}) {
    if (_mix.tracks.isEmpty) return;
    context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
          Playlist(tracks: _mix.tracks, title: _mix.title),
          idx: shuffle ? 0 : index,
          doPlay: true,
          shuffling: shuffle,
        );
  }

  String _metaLine(List<Track> tracks) {
    final totalMs = tracks.fold<int>(
      0,
      (sum, t) => sum + (t.durationMs?.toInt() ?? 0),
    );
    final countText = '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}';
    if (totalMs <= 0) return countText;
    final mins = (totalMs / 60000).round();
    if (mins < 60) return '$countText · ${mins}m';
    final hrs = mins ~/ 60;
    final rem = mins % 60;
    return '$countText · ${hrs}h ${rem}m';
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _mix.tracks;
    final lead = tracks.isNotEmpty ? tracks.first : null;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 32;
    final badge = _mix.badgeLabel ?? _mix.dayPart.label.toUpperCase();

    return Stack(
      fit: StackFit.expand,
      children: [
        AmbientField(
          imageUrl: lead?.thumbnail.url,
          fallbackUrl: lead?.thumbnail.urlLow,
          intensity: 0.92,
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        AfterglowIconButton(
                          icon: Icons.arrow_back_ios_new_rounded,
                          tooltip: 'Back',
                          glassPill: true,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: AppTheme.glassPill(radius: 999),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                              color: AppTheme.accentColor1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                    child: Column(
                      children: [
                        MyMixArtworkCollage(
                          tracks: tracks,
                          size: 196,
                          radius: 22,
                        ),
                        const SizedBox(height: 18),
                        Text(
                          _mix.title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Unageo',
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.75,
                            color: AppTheme.primaryColor1,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _mix.contextLine,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Gilroy',
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                        if (tracks.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            _metaLine(tracks),
                            style: TextStyle(
                              fontFamily: 'Gilroy',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.56),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            _MixActionButton(
                              label: 'Play',
                              icon: Icons.play_arrow_rounded,
                              primary: true,
                              onTap: tracks.isEmpty ? null : () => _play(),
                            ),
                            _MixActionButton(
                              label: 'Shuffle',
                              icon: Icons.shuffle_rounded,
                              onTap: tracks.isEmpty
                                  ? null
                                  : () => _play(shuffle: true),
                            ),
                            if (widget.onRefreshMix != null)
                              AfterglowIconButton(
                                icon: Icons.refresh_rounded,
                                tooltip: 'Reshuffle mix',
                                glassPill: true,
                                onPressed: _refreshing ? null : _refresh,
                              ),
                            AfterglowIconButton(
                              icon: _saving
                                  ? Icons.hourglass_top_rounded
                                  : Icons.playlist_add_rounded,
                              tooltip: 'Save as playlist',
                              glassPill: true,
                              onPressed: (_saving || tracks.isEmpty)
                                  ? null
                                  : _saveAsPlaylist,
                            ),
                          ],
                        ),
                        if (_refreshing)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(
                              minHeight: 2,
                              color: AppTheme.accentColor1,
                              backgroundColor: Color(0x22FFFFFF),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (tracks.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 48, horizontal: 24),
                      child: SignBoardWidget(
                        message:
                            'No tracks available for ${_mix.title} right now. Try refreshing or check your plugins.',
                        icon: MingCute.music_2_line,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, bottomPad),
                    sliver: SliverToBoxAdapter(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 6),
                        decoration: AppTheme.panel(20),
                        child: StreamBuilder<audio.MediaItem?>(
                          stream: player.mediaItem,
                          initialData: player.mediaItem.valueOrNull,
                          builder: (context, snapshot) {
                            final playingId = snapshot.data?.id;
                            return Column(
                              children: [
                                for (var i = 0; i < tracks.length; i++) ...[
                                  if (i > 0)
                                    Divider(
                                      height: 1,
                                      thickness: 0.7,
                                      indent: 14,
                                      endIndent: 14,
                                      color:
                                          Colors.white.withValues(alpha: 0.08),
                                    ),
                                  SongCardWidget(
                                    key: ValueKey('mix:${tracks[i].id}#$i'),
                                    song: tracks[i],
                                    isCurrentTrack: tracks[i].id == playingId,
                                    onTap: () => _play(index: i),
                                    onOptionsTap: () => showMoreBottomSheet(
                                      context,
                                      tracks[i],
                                      showSinglePlay: true,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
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

class _MixActionButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback? onTap;

  const _MixActionButton({
    required this.label,
    required this.icon,
    this.primary = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = primary
        ? AppTheme.primaryColor1.withValues(alpha: enabled ? 1.0 : 0.45)
        : Colors.white.withValues(alpha: enabled ? 0.12 : 0.06);
    final fg = primary
        ? const Color(0xFF140E1A)
        : Colors.white.withValues(alpha: enabled ? 1.0 : 0.45);
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(999),
      enabled: enabled,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: primary
              ? null
              : Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 0.8,
                ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: 13.5,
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
