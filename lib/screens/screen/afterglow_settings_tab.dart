import 'dart:async';

import 'package:Bloomee/blocs/dna/listening_dna_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/notification/notification_cubit.dart';
import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'package:Bloomee/screens/screen/dna/wrapped_story_screen.dart';
import 'package:Bloomee/screens/widgets/listening_dna_card.dart';
import 'package:Bloomee/services/player/buds_auto_switch.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/notification_view.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/about.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/appui_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/country_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/discord_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/download_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/lastfm_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/local_music_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/player_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/plugin_defaults_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/storage_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/updates_setting.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/window_setting.dart';
import 'package:Bloomee/screens/screen/home_views/timer_view.dart';
import 'package:Bloomee/screens/screen/local_music_screen.dart';
import 'package:Bloomee/screens/screen/offline_screen.dart';
import 'package:Bloomee/screens/screen/player_views/equalizer_view.dart';
import 'package:Bloomee/screens/screen/plugin_manager_screen.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/discord_service.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:icons_plus/icons_plus.dart';

/// Exact Afterglow **Settings** tab matching `SettingsPanel` from `code (1).zip`,
/// while cleanly housing EVERY existing Bloomee setting, Local Music, Downloads,
/// Notifications, Sleep Timer, Equalizer/Buds Pro 3, Plugins, Updates, and About
/// so the rest of the app stays minimal and spotless.
class AfterglowSettingsTab extends StatefulWidget {
  const AfterglowSettingsTab({super.key});

  @override
  State<AfterglowSettingsTab> createState() => _AfterglowSettingsTabState();
}

class _AfterglowSettingsTabState extends State<AfterglowSettingsTab> {
  double _volume = 0.64;
  bool _muted = false;
  double _lastNonZeroVol = 0.64;
  StreamSubscription<double>? _volSub;
  late final ListeningDnaCubit _dnaCubit;

  @override
  void initState() {
    super.initState();
    _dnaCubit = ListeningDnaCubit();
    try {
      final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
      _volume = player.engine.volume.clamp(0.0, 1.0);
      if (_volume > 0) _lastNonZeroVol = _volume;
      _muted = _volume == 0;
      _volSub = player.engine.volumeStream.listen((v) {
        if (mounted) {
          setState(() {
            _volume = v.clamp(0.0, 1.0);
            if (_volume > 0) {
              _lastNonZeroVol = _volume;
              _muted = false;
            }
          });
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _dnaCubit.close();
    _volSub?.cancel();
    super.dispose();
  }

  void _setVolume(double v) {
    final clamped = v.clamp(0.0, 1.0);
    setState(() {
      _volume = clamped;
      if (clamped > 0) _lastNonZeroVol = clamped;
      _muted = clamped == 0;
    });
    context.read<BloomeePlayerCubit>().bloomeePlayer.engine.setVolume(clamped);
  }

  void _toggleMute() {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    if (_muted || _volume == 0) {
      final restore = _lastNonZeroVol > 0 ? _lastNonZeroVol : 0.64;
      setState(() {
        _muted = false;
        _volume = restore;
      });
      player.engine.setVolume(restore);
    } else {
      setState(() => _muted = true);
      player.engine.setVolume(0);
    }
  }

  Future<void> _setLiquidQueue(bool value) async {
    AfterglowPrefs.liquidQueueAnimations.value = value;
    try {
      await SettingsDAO(DBProvider.db)
          .putSettingBool(AfterglowPrefs.liquidQueueKey, value);
    } catch (_) {}
  }

  Future<void> _setReduceTransparency(bool value) async {
    LiquidSurface.reduceTransparency.value = value;
    try {
      await SettingsDAO(DBProvider.db)
          .putSettingBool(LiquidSurface.preferenceKey, value);
    } catch (_) {}
  }

  void _push(Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 185;
    final volPct = ((_muted ? 0 : _volume) * 100).round();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0x700B090E),
              Color(0x9C0B090E),
              Color(0xB80B090E),
            ],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
            children: [
            const AfterglowHeader(
              title: 'Settings',
              padding: EdgeInsets.fromLTRB(0, 14, 0, 6),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 18),
              child: Text(
                'Adjust how Bloomee plays and moves.',
                style: TextStyle(
                  fontFamily: 'Gilroy',
                  fontSize: 14,
                  height: 1.4,
                  color: AppTheme.mutedColor,
                ),
              ),
            ),
            // Live-synchronized Listening DNA liquid-glass card -> Wrapped deck
            BlocBuilder<ListeningDnaCubit, ListeningDnaState>(
              bloc: _dnaCubit,
              builder: (context, dnaState) => ListeningDnaCard(
                state: dnaState,
                onRetry: () => _dnaCubit.refresh(),
                onOpenWrapped: () => WrappedStoryScreen.open(
                  context,
                  cubit: _dnaCubit,
                  origin: const Alignment(0, -0.45),
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Card 1: Playback (Exact Afterglow card)
            _SettingsGlassCard(
              title: 'Playback',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Volume',
                            style: TextStyle(
                              fontFamily: 'Unageo',
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryColor1,
                            ),
                          ),
                          Text(
                            '$volPct%',
                            style: const TextStyle(
                              fontFamily: 'Gilroy',
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: AppTheme.mutedColor,
                            ),
                          ),
                        ],
                      ),
                      AfterglowRange(
                        semanticLabel: 'Playback volume',
                        value: _muted ? 0 : _volume,
                        max: 1.0,
                        onChanged: _setVolume,
                      ),
                    ],
                  ),
                ),
                const _Hairline(),
                AfterglowSettingSwitch(
                  icon: Icons.volume_off_rounded,
                  label: 'Mute audio',
                  description: 'Silence the player without pausing.',
                  checked: _muted || _volume == 0,
                  onToggle: _toggleMute,
                ),
                const _Hairline(),
                StreamBuilder<bool>(
                  stream: player.shuffleMode,
                  initialData: player.shuffleMode.valueOrNull ?? false,
                  builder: (_, snap) {
                    final shuffle = snap.data ?? false;
                    return AfterglowSettingSwitch(
                      icon: Icons.shuffle_rounded,
                      label: 'Shuffle queue',
                      description: 'Mix up the tracks in Up Next.',
                      checked: shuffle,
                      onToggle: () => player.shuffle(!shuffle),
                    );
                  },
                ),
                const _Hairline(),
                StreamBuilder<LoopMode>(
                  stream: player.loopMode,
                  initialData: player.loopMode.valueOrNull ?? LoopMode.off,
                  builder: (_, snap) {
                    final mode = snap.data ?? LoopMode.off;
                    final repeat = mode != LoopMode.off;
                    return AfterglowSettingSwitch(
                      icon: Icons.repeat_rounded,
                      label: 'Repeat track',
                      description: 'Replay the current track when it ends.',
                      checked: repeat,
                      onToggle: () => player.setLoopMode(
                        repeat ? LoopMode.off : LoopMode.one,
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Card 2: Appearance (Exact Afterglow card + Reduce Transparency)
            _SettingsGlassCard(
              title: 'Appearance',
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: AfterglowPrefs.liquidQueueAnimations,
                  builder: (_, enabled, __) => AfterglowSettingSwitch(
                    icon: Icons.waves_rounded,
                    label: 'Liquid queue animations',
                    description: 'Glide and shimmer when you reorder Up Next.',
                    checked: enabled,
                    onToggle: () => _setLiquidQueue(!enabled),
                  ),
                ),
                const _Hairline(),
                ValueListenableBuilder<bool>(
                  valueListenable: LiquidSurface.reduceTransparency,
                  builder: (_, reduced, __) => AfterglowSettingSwitch(
                    icon: Icons.blur_off_rounded,
                    label: 'Reduce transparency',
                    description: 'Use solid obsidian panels instead of live glass.',
                    checked: reduced,
                    onToggle: () => _setReduceTransparency(!reduced),
                  ),
                ),
                const _Hairline(),
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 12, 8, 4),
                  child: Text(
                    'Bloomee respects your device’s reduced-motion preference.',
                    style: TextStyle(
                      fontFamily: 'Gilroy',
                      fontSize: 13,
                      height: 1.4,
                      color: AppTheme.mutedColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Card 3: Audio & Effects (including Auto-Switch OnePlus Buds Pro 3)
            _SettingsGlassCard(
              title: 'Audio & Effects',
              children: [
                const _BudsAutoSwitchSection(),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.airpods_fill,
                  label: l10n.settingsPlayer,
                  description:
                      'Streaming quality, spatial audio, crossfade & output',
                  onTap: () => _push(const PlayerSettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: Icons.graphic_eq_rounded,
                  label: 'Equalizer',
                  description: 'OnePlus Buds Pro 3 presets & 10-band EQ',
                  onTap: () => _push(const EqualizerView()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.alarm_1_line,
                  label: l10n.timerTitle,
                  description: 'Pause playback automatically after a timer',
                  onTap: () => _push(const TimerView()),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Card 4: Library & Sources (Local Music, Offline, Plugins, Backup)
            _SettingsGlassCard(
              title: 'Library & Sources',
              children: [
                AfterglowSettingLink(
                  icon: Icons.phone_android_rounded,
                  label: l10n.navLocal,
                  description: 'Browse music stored on your device',
                  onTap: () => _push(const LocalMusicScreen()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: Icons.download_rounded,
                  label: l10n.navOffline,
                  description: 'Manage downloaded offline tracks',
                  onTap: () => _push(const OfflineScreen()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.plugin_2_fill,
                  label: l10n.settingsPlugins,
                  description: l10n.settingsPluginsSubtitle,
                  onTap: () => _push(const PluginManagerScreen()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.settings_6_fill,
                  label: l10n.settingsPluginDefaults,
                  description: l10n.settingsPluginDefaultsSubtitle,
                  onTap: () => _push(const PluginDefaultsSettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.folder_download_fill,
                  label: l10n.settingsDownloads,
                  description: l10n.settingsDownloadsSubtitle,
                  onTap: () => _push(const DownloadSettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.music_2_fill,
                  label: l10n.settingsLocalTracks,
                  description: l10n.settingsLocalTracksSubtitle,
                  onTap: () => _push(const LocalMusicSettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.coin_2_fill,
                  label: l10n.settingsStorage,
                  description: l10n.settingsStorageSubtitle,
                  onTap: () => _push(const BackupSettings()),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Card 5: App & More (Notifications, UI/Island, Country, Last.fm, Discord, About)
            _SettingsGlassCard(
              title: 'App & More',
              children: [
                BlocSelector<NotificationCubit, NotificationState, int>(
                  selector: (s) => s.unread,
                  builder: (_, unread) => AfterglowSettingLink(
                    icon: MingCute.notification_fill,
                    label: l10n.notificationsTitle,
                    description: 'Inbox, announcements & unread updates',
                    trailing: unread > 0
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.accentColor1,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              unread > 9 ? '9+' : '$unread',
                              style: const TextStyle(
                                color: Color(0xFF321323),
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          )
                        : null,
                    onTap: () => _push(const NotificationView()),
                  ),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.display_fill,
                  label: l10n.settingsUIElements,
                  description: 'Playback island & interface preferences',
                  onTap: () => _push(const AppUISettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.globe_fill,
                  label: l10n.settingsLanguageCountry,
                  description: l10n.settingsLanguageCountrySubtitle,
                  onTap: () => _push(const CountrySettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: FontAwesome.lastfm_brand,
                  label: l10n.settingsLastFM,
                  description: l10n.settingsLastFMSubtitle,
                  onTap: () => _push(const LastDotFM()),
                ),
                if (DesktopWindow.isCustomFrame) ...[
                  const _Hairline(),
                  AfterglowSettingLink(
                    icon: MingCute.computer_fill,
                    label: l10n.settingsWindow,
                    description: l10n.settingsWindowSubtitle,
                    onTap: () => _push(const WindowSettings()),
                  ),
                ],
                if (DiscordService.isSupported) ...[
                  const _Hairline(),
                  AfterglowSettingLink(
                    icon: MingCute.discord_fill,
                    label: l10n.settingsDiscord,
                    description: l10n.settingsDiscordSubtitle,
                    onTap: () => _push(const DiscordSettings()),
                  ),
                ],
                const _Hairline(),
                AfterglowSettingLink(
                  icon: Icons.system_update_rounded,
                  label: l10n.settingsNotifications,
                  description: l10n.settingsNotificationsSubtitle,
                  onTap: () => _push(const UpdatesSettings()),
                ),
                const _Hairline(),
                AfterglowSettingLink(
                  icon: MingCute.flower_4_fill,
                  label: l10n.settingsAbout,
                  description: l10n.settingsAboutSubtitle,
                  onTap: () => _push(const About()),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _SettingsGlassCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SettingsGlassCard({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final contrast = MediaQuery.highContrastOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: LiquidSurface.reduceTransparency,
      builder: (_, opaque, child) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(25),
          color: contrast
              ? Colors.black
              : opaque
                  ? const Color(0xFF17131E)
                  : const Color(0xCC120E18),
          border: Border.all(
            color: contrast
                ? Colors.white.withValues(alpha: 0.45)
                : const Color(0x1CFFFFFF),
            width: 0.9,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: child,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 18, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                title,
                style: const TextStyle(
                  fontFamily: 'Unageo',
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: AppTheme.primaryColor1,
                ),
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) {
    return const Divider(
      height: 1,
      thickness: 0.8,
      indent: 8,
      endIndent: 8,
      color: Color(0x18FFFFFF),
    );
  }
}

class _BudsAutoSwitchSection extends StatelessWidget {
  const _BudsAutoSwitchSection();

  @override
  Widget build(BuildContext context) {
    final service = BudsAutoSwitchService.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: service.enabled,
      builder: (_, isEnabled, __) {
        return ValueListenableBuilder<bool>(
          valueListenable: service.connected,
          builder: (_, isConnected, __) {
            return ValueListenableBuilder<String?>(
              valueListenable: service.deviceName,
              builder: (_, devName, __) {
                final statusDesc = isConnected
                    ? 'Connected: ${devName ?? "OnePlus Buds Pro 3"}'
                    : 'Auto-applies preset when Buds Pro 3 connect';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AfterglowSettingSwitch(
                      icon: Icons.headphones_rounded,
                      label: 'Buds Pro 3 auto-switch',
                      description: statusDesc,
                      checked: isEnabled,
                      onToggle: () => service.setEnabled(!isEnabled),
                    ),
                    AnimatedCrossFade(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 280),
                      sizeCurve: AfterglowMotion.easeGlass,
                      crossFadeState: isEnabled
                          ? CrossFadeState.showFirst
                          : CrossFadeState.showSecond,
                      firstChild: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 2, 0, 12),
                        child: ValueListenableBuilder<BudsAutoProfile>(
                          valueListenable: service.profile,
                          builder: (_, selected, __) {
                            const values = BudsAutoProfile.values;
                            return AfterglowSelectionPillRail(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              labels: values.map((p) => p.label).toList(),
                              selectedIndex: values.indexOf(selected),
                              onSelected: (idx) =>
                                  service.setProfile(values[idx]),
                            );
                          },
                        ),
                      ),
                      secondChild: const SizedBox.shrink(),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}
