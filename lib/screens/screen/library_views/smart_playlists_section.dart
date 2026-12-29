import 'dart:async';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home/my_mix_view.dart';
import 'package:Bloomee/screens/screen/library_views/smart_playlist_rule_sheet.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:Bloomee/services/recommendations/smart_playlists.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Live-updating Smart Playlists tab body shown inside `LibraryScreen` when the
/// `Smart` pill is selected. Subscribes to `HistoryDAO.watchHistory()`,
/// `playlistEntryDBs.watchLazy()`, `downloadDBs.watchLazy()`, and
/// `SmartPlaylistsStore.revision` with `180ms` debouncing.
class SmartPlaylistsSection extends StatefulWidget {
  final Future<SmartPlaylistsSnapshot> Function()? loader;
  final bool watchDatabase;
  final Future<void> Function(SmartPlaylistRule rule)? onSaveRule;
  final Future<void> Function(String ruleId)? onDeleteRule;

  const SmartPlaylistsSection({
    super.key,
    this.loader,
    this.watchDatabase = true,
    this.onSaveRule,
    this.onDeleteRule,
  });

  @override
  State<SmartPlaylistsSection> createState() => _SmartPlaylistsSectionState();
}

class _SmartPlaylistsSectionState extends State<SmartPlaylistsSection> {
  final List<StreamSubscription<void>> _subs = [];
  Timer? _debounce;

  SmartPlaylistsSnapshot? _snapshot;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    SmartPlaylistsStore.revision.addListener(_scheduleReload);
    ListeningDna.revision.addListener(_scheduleReload);
    _reload();
    if (widget.watchDatabase) {
      _attachWatchers();
    }
  }

  Future<void> _attachWatchers() async {
    try {
      final db = DBProvider.db;
      final isar = await db;
      final historyStream = await HistoryDAO(db, TrackDAO(db)).watchHistory();
      if (!mounted) return;
      _subs.add(historyStream.listen((_) => _scheduleReload()));
      _subs.add(
        isar.playlistEntryDBs
            .watchLazy(fireImmediately: false)
            .listen((_) => _scheduleReload()),
      );
      _subs.add(
        isar.downloadDBs
            .watchLazy(fireImmediately: false)
            .listen((_) => _scheduleReload()),
      );
    } catch (_) {
      // Safe fallback in environments without initialized Isar.
    }
  }

  void _scheduleReload() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _reload);
  }

  Future<void> _reload() async {
    try {
      final snap = await (widget.loader?.call() ?? loadLiveSmartPlaylists());
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _error = null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load smart playlists right now.';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    SmartPlaylistsStore.revision.removeListener(_scheduleReload);
    ListeningDna.revision.removeListener(_scheduleReload);
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }

  void _openPlaylist(SmartPlaylist playlist) {
    if (playlist.tracks.isEmpty) {
      SnackbarService.showMessage('No tracks match "${playlist.title}" yet');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MyMixView(
          initialMix: playlist.toMixResult(),
          onRefreshMix: () async {
            final snap =
                await (widget.loader?.call() ?? loadLiveSmartPlaylists());
            return (snap.findById(playlist.id) ?? playlist).toMixResult();
          },
        ),
      ),
    );
  }

  void _playPlaylist(SmartPlaylist playlist) {
    if (playlist.tracks.isEmpty) {
      SnackbarService.showMessage('No tracks match "${playlist.title}" yet');
      return;
    }
    try {
      context.read<BloomeePlayerCubit>().bloomeePlayer.loadPlaylist(
            Playlist(tracks: playlist.tracks, title: playlist.title),
            doPlay: true,
          );
    } catch (_) {
      SnackbarService.showMessage('Player is not ready yet');
    }
  }

  Future<void> _openRuleEditor({SmartPlaylistRule? rule}) async {
    final snap = _snapshot;
    final changed = await SmartPlaylistRuleSheet.open(
      context,
      initialRule: rule,
      availableGenres: snap?.availableGenres ?? const [],
      availableLanguages: snap?.availableLanguages ?? const [],
      onSave: widget.onSaveRule,
      onDelete: widget.onDeleteRule,
    );
    if (changed && mounted) {
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _snapshot == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 64),
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: AppTheme.accentColor1,
          ),
        ),
      );
    }

    if (_error != null && _snapshot == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Gilroy',
                fontSize: 13.5,
                color: AppTheme.primaryColor1,
              ),
            ),
            const SizedBox(height: 12),
            TextButton(onPressed: _reload, child: const Text('Retry')),
          ],
        ),
      );
    }

    final snap = _snapshot ?? const SmartPlaylistsSnapshot();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'LIVE COLLECTIONS',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                        color: AppTheme.accentColor1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${snap.totalCount} auto-updating playlists',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Gilroy',
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AfterglowPressSurface(
                key: const ValueKey('smart_new_rule_button'),
                borderRadius: BorderRadius.circular(999),
                pressScale: 0.96,
                onTap: () => _openRuleEditor(),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                  decoration: AppTheme.glassPill(radius: 999, active: true),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.add_rounded,
                        size: 16,
                        color: AppTheme.primaryColor1,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'New Rule',
                        style: TextStyle(
                          fontFamily: 'Unageo',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryColor1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const _SectionHeading('BUILT-IN'),
          const SizedBox(height: 8),
          for (var i = 0; i < snap.builtIn.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _SmartPlaylistCard(
              playlist: snap.builtIn[i],
              onTap: () => _openPlaylist(snap.builtIn[i]),
              onPlay: () => _playPlaylist(snap.builtIn[i]),
            ),
          ],
          const SizedBox(height: 20),
          const _SectionHeading('YOUR RULES'),
          const SizedBox(height: 8),
          if (snap.custom.isEmpty)
            AfterglowPressSurface(
              borderRadius: BorderRadius.circular(18),
              pressScale: 0.985,
              onTap: () => _openRuleEditor(),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: Colors.white.withValues(alpha: 0.04),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.11),
                    width: 0.85,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        color: AppTheme.accentColor1.withValues(alpha: 0.14),
                      ),
                      child: const Icon(
                        Icons.auto_awesome_rounded,
                        size: 20,
                        color: AppTheme.accentColor1,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Create a custom rule',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryColor1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Filter by time window, plays, genre, liked, or offline.',
                            style: TextStyle(
                              fontFamily: 'Gilroy',
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            for (var i = 0; i < snap.custom.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _SmartPlaylistCard(
                playlist: snap.custom[i],
                onTap: () => _openPlaylist(snap.custom[i]),
                onPlay: () => _playPlaylist(snap.custom[i]),
                onEdit: snap.custom[i].rule == null
                    ? null
                    : () => _openRuleEditor(rule: snap.custom[i].rule),
              ),
            ],
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String text;
  const _SectionHeading(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontFamily: 'Unageo',
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.35,
        color: AppTheme.mutedColor,
      ),
    );
  }
}

IconData _iconFor(SmartPlaylistKind kind) => switch (kind) {
      SmartPlaylistKind.mostPlayedMonth => Icons.local_fire_department_rounded,
      SmartPlaylistKind.recentlyLiked => Icons.favorite_rounded,
      SmartPlaylistKind.offlineReady => Icons.download_done_rounded,
      SmartPlaylistKind.topGenre => Icons.graphic_eq_rounded,
      SmartPlaylistKind.topLanguage => Icons.language_rounded,
      SmartPlaylistKind.custom => Icons.auto_awesome_rounded,
    };

class _SmartPlaylistCard extends StatelessWidget {
  final SmartPlaylist playlist;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback? onEdit;

  const _SmartPlaylistCard({
    required this.playlist,
    required this.onTap,
    required this.onPlay,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final covers = <String>[
      for (final t in playlist.tracks)
        if (t.thumbnail.url.isNotEmpty) t.thumbnail.url,
    ].take(4).toList();
    final isEmpty = playlist.tracks.isEmpty;

    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(18),
      pressScale: 0.985,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: Colors.white.withValues(alpha: 0.05),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.11),
            width: 0.85,
          ),
        ),
        child: Row(
          children: [
            _CollageThumb(
              urls: covers,
              fallbackIcon: _iconFor(playlist.kind),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: AppTheme.accentColor1.withValues(alpha: 0.14),
                    ),
                    child: Text(
                      playlist.badgeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Unageo',
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: AppTheme.accentColor1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    playlist.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    playlist.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              ),
            ),
            if (onEdit != null)
              IconButton(
                tooltip: 'Edit rule',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.64),
                ),
                onPressed: onEdit,
              ),
            if (!isEmpty)
              AfterglowIconButton(
                icon: Icons.play_arrow_rounded,
                tooltip: 'Play ${playlist.title}',
                size: 36,
                iconSize: 20,
                glassPill: true,
                onPressed: onPlay,
              ),
          ],
        ),
      ),
    );
  }
}

class _CollageThumb extends StatelessWidget {
  final List<String> urls;
  final IconData fallbackIcon;
  const _CollageThumb({required this.urls, required this.fallbackIcon});

  @override
  Widget build(BuildContext context) {
    if (urls.isEmpty) {
      return Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x4488344F), Color(0x44462F78)],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 0.8,
          ),
        ),
        child: Icon(
          fallbackIcon,
          size: 22,
          color: AppTheme.accentColor1,
        ),
      );
    }

    if (urls.length < 4) {
      return AfterglowArtworkBox(
        imageUrl: urls.first,
        width: 56,
        height: 56,
        radius: 13,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: SizedBox(
        width: 56,
        height: 56,
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: AfterglowArtworkBox(
                      imageUrl: urls[0],
                      width: 28,
                      height: 28,
                      radius: 0,
                    ),
                  ),
                  Expanded(
                    child: AfterglowArtworkBox(
                      imageUrl: urls[1],
                      width: 28,
                      height: 28,
                      radius: 0,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: AfterglowArtworkBox(
                      imageUrl: urls[2],
                      width: 28,
                      height: 28,
                      radius: 0,
                    ),
                  ),
                  Expanded(
                    child: AfterglowArtworkBox(
                      imageUrl: urls[3],
                      width: 28,
                      height: 28,
                      radius: 0,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
