import 'package:Bloomee/blocs/history/cubit/history_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/media_playlist_model.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/ambient_field.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home/home_layout.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/storage_setting.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:Bloomee/screens/widgets/sign_board_widget.dart';
import 'package:Bloomee/screens/widgets/song_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

/// Full playback history screen rendered over the Afterglow [AmbientField]
/// backdrop with lazy scrolling, glass row skeletons, empty state, and error
/// state.
class HistoryView extends StatelessWidget {
  const HistoryView({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Stack(
      fit: StackFit.expand,
      children: [
        const AmbientField(followPlayer: true),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            centerTitle: true,
            leading: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Center(
                child: AfterglowIconButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: 'Back',
                  glassPill: true,
                  size: 40,
                  iconSize: 18,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Center(
                  child: AfterglowIconButton(
                    icon: MingCute.save_2_line,
                    tooltip: 'Backup & storage',
                    glassPill: true,
                    size: 40,
                    iconSize: 19,
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const BackupSettings(),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
            title: Text(
              l10n.recentsTitle,
              style: const TextStyle(
                fontFamily: 'Unageo',
                color: AppTheme.primaryColor1,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: BlocBuilder<HistoryCubit, HistoryState>(
                  builder: (context, state) {
                    if (state is HistoryInitial) {
                      return const _HistorySkeletonList();
                    }
                    if (state is HistoryError ||
                        (state.error != null && state.tracks.isEmpty)) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: SignBoardWidget(
                            message: state.error ??
                                'Could not load listening history.',
                            icon: MingCute.warning_line,
                          ),
                        ),
                      );
                    }
                    if (state.tracks.isEmpty) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 24),
                          child: SignBoardWidget(
                            message:
                                'No listening history yet. Play a track and it will show up here.',
                            icon: MingCute.history_line,
                          ),
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: DecoratedBox(
                        decoration: AppTheme.panel(20),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: ListView.separated(
                            padding: EdgeInsets.only(
                              top: 6,
                              bottom: MediaQuery.paddingOf(context).bottom + 24,
                            ),
                            itemCount: state.tracks.length,
                            physics: const BouncingScrollPhysics(),
                            separatorBuilder: (_, __) => Divider(
                              height: 1,
                              thickness: 0.7,
                              indent: 14,
                              endIndent: 14,
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                            itemBuilder: (context, index) {
                              final track = state.tracks[index];
                              return SongCardWidget(
                                song: track,
                                onTap: () {
                                  context
                                      .read<BloomeePlayerCubit>()
                                      .bloomeePlayer
                                      .loadPlaylist(
                                        Playlist(
                                          tracks: state.tracks,
                                          title: 'History',
                                        ),
                                        idx: index,
                                        doPlay: true,
                                      );
                                },
                                onOptionsTap: () =>
                                    showMoreBottomSheet(context, track),
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HistorySkeletonList extends StatelessWidget {
  const _HistorySkeletonList();

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 8,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, __) => const Row(
        children: [
          HomeSkeleton(width: 52, height: 52, radius: 10),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HomeSkeleton(width: 180, height: 14, radius: 6),
                SizedBox(height: 8),
                HomeSkeleton(width: 112, height: 12, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
