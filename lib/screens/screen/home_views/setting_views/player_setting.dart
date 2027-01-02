import 'dart:io' show Platform;
import 'package:Bloomee/services/player/android_spatial.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/l10n/equalizer_labels.dart';
// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/player_views/equalizer_view.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:icons_plus/icons_plus.dart';

class PlayerSettings extends StatelessWidget {
  const PlayerSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: Default_Theme.themeColor,
      appBar: AppBar(
        backgroundColor: Default_Theme.themeColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12.0),
          child: Center(
            child: IconButton(
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: Default_Theme.primaryColor1,
                size: 24,
              ),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ),
        title: Text(
          l10n.playerSettingTitle,
          style: const TextStyle(
            color: Default_Theme.primaryColor1,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ).merge(Default_Theme.secondoryTextStyleMedium),
        ),
      ),
      body: BlocBuilder<SettingsCubit, SettingsState>(
        buildWhen: (prev, curr) =>
            prev.strmQuality != curr.strmQuality ||
            prev.strmQualityWifi != curr.strmQualityWifi ||
            prev.strmQualityMobile != curr.strmQualityMobile ||
            prev.preferHighestBitrateWifi != curr.preferHighestBitrateWifi ||
            prev.replayGainMode != curr.replayGainMode ||
            prev.replayGainFallback != curr.replayGainFallback ||
            prev.androidAudioOutput != curr.androidAudioOutput ||
            prev.usbBitPerfect != curr.usbBitPerfect ||
            prev.resamplerQuality != curr.resamplerQuality ||
            prev.desktopAudioExclusive != curr.desktopAudioExclusive ||
            prev.autoPlay != curr.autoPlay ||
            prev.autoResolveUnavailableTracks !=
                curr.autoResolveUnavailableTracks ||
            prev.crossfadeDuration != curr.crossfadeDuration ||
            prev.autoGapless != curr.autoGapless ||
            prev.eqSource != curr.eqSource ||
            prev.eqEnabled != curr.eqEnabled ||
            prev.eqPreset != curr.eqPreset,
        builder: (context, state) {
          final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
          final qualities = {
            AudioStreamQualityPreference.low.label:
                l10n.playerSettingQualityLow,
            AudioStreamQualityPreference.medium.label:
                l10n.playerSettingQualityMedium,
            AudioStreamQualityPreference.high.label:
                l10n.playerSettingQualityHigh,
            AudioStreamQualityPreference.lossless.label: 'Lossless',
            AudioStreamQualityPreference.hiRes.label: 'Hi-Res',
          };
          return ListView(
            physics: const BouncingScrollPhysics(),
            padding: settingsPagePadding(context),
            children: [
              // ─── Streaming Quality ─────────────────────────────────────
              SettingSectionHeader(label: l10n.playerSettingStreamingHeader),
              SettingCard(
                children: [
                  SettingQualityChipRow(
                    icon: Icons.wifi_rounded,
                    title: 'Wi-Fi streaming quality',
                    subtitle: 'Applied on the next track over Wi-Fi or Ethernet. '
                        'High picks lossy High (Opus/AAC) before Lossless. '
                        'Hi-Res requires >=24-bit and >48 kHz lossless sources.',
                    options: qualities.values.toList(),
                    selected: qualities[state.strmQualityWifi] ??
                        l10n.playerSettingQualityHigh,
                    onSelected: (v) async {
                      final key = qualities.entries
                          .firstWhere((entry) => entry.value == v)
                          .key;
                      await context.read<SettingsCubit>().setStrmQualityWifi(key);
                      await player.refreshAudioSource();
                    },
                  ),
                  const SettingDivider(),
                  SettingToggleTile(
                    icon: Icons.high_quality_rounded,
                    title: 'Prefer highest-bitrate plugin on Wi-Fi',
                    subtitle:
                        'Queries up to 2 installed plugins at playback time on Wi-Fi only for a higher-bitrate match within your Wi-Fi ceiling. Does not modify your queue or playlists.',
                    value: state.preferHighestBitrateWifi,
                    onChanged: (v) async {
                      final cubit = context.read<SettingsCubit>();
                      await cubit.setPreferHighestBitrateWifi(v);
                      await player.configurePreferHighestBitrateWifi(
                        cubit.state.preferHighestBitrateWifi,
                      );
                    },
                  ),
                  const SettingDivider(),
                  SettingQualityChipRow(
                    icon: MingCute.cellphone_vibration_line,
                    title: 'Mobile data quality',
                    subtitle:
                        'Separate ceiling for 4G/5G playback to save data while keeping Opus 48 kHz preferred within each tier.',
                    options: qualities.values.toList(),
                    selected: qualities[state.strmQualityMobile] ??
                        l10n.playerSettingQualityHigh,
                    onSelected: (v) async {
                      final key = qualities.entries
                          .firstWhere((entry) => entry.value == v)
                          .key;
                      await context
                          .read<SettingsCubit>()
                          .setStrmQualityMobile(key);
                      await player.refreshAudioSource();
                    },
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.graphic_eq),
                    label: const Text('Check player output'),
                    onPressed: () async {
                      final source = await player.engine.refreshSourceInfo();
                      final output = await player.engine.outputInfo();
                      if (!context.mounted) return;
                      final sourceText = source?.compactBadge ?? 'Unavailable';
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Source: $sourceText · Output: $output',
                          ),
                        ),
                      );
                    },
                  ),
                  const SettingDivider(),
                  SettingQualityChipRow(
                    icon: Icons.volume_down_rounded,
                    title: 'ReplayGain normalization',
                    subtitle:
                        'Evens out volume jumps using ReplayGain tags with clipping protection.',
                    options: ReplayGainMode.values.map((m) => m.label).toList(),
                    selected: ReplayGainMode.fromStored(state.replayGainMode)
                        .label,
                    onSelected: (label) async {
                      final mode = ReplayGainMode.values
                          .firstWhere((m) => m.label == label);
                      await context
                          .read<SettingsCubit>()
                          .setReplayGainMode(mode.key);
                      await player.configureReplayGain(mode);
                    },
                  ),
                  if (ReplayGainMode.fromStored(state.replayGainMode) !=
                      ReplayGainMode.off) ...[
                    const SettingDivider(),
                    SettingQualityChipRow(
                      icon: Icons.tune_rounded,
                      title: 'Untagged track fallback',
                      subtitle:
                          'Applies conservative attenuation to streams missing ReplayGain tags so loud pop tracks match normalized songs.',
                      options: ReplayGainFallbackLevel.values
                          .map((l) => l.label)
                          .toList(),
                      selected: ReplayGainFallbackLevel.fromStored(
                        state.replayGainFallback,
                      ).label,
                      onSelected: (label) async {
                        final level = ReplayGainFallbackLevel.values
                            .firstWhere((l) => l.label == label);
                        final cubit = context.read<SettingsCubit>();
                        await cubit.setReplayGainFallback(level.key);
                        final current = ReplayGainFallbackLevel.fromStored(
                          cubit.state.replayGainFallback,
                        );
                        await player.configureReplayGainFallback(
                          current,
                          persist: false,
                        );
                      },
                    ),
                  ],
                  const SettingDivider(),
                  Builder(
                    builder: (context) {
                      final isDesktop = Platform.isWindows || Platform.isLinux;
                      final resamplerOptions = [
                        ResamplerQuality.standard,
                        ResamplerQuality.high,
                        if (isDesktop) ResamplerQuality.soxr,
                      ];
                      final selectedQuality = ResamplerQuality.fromStored(
                        state.resamplerQuality,
                      ).effectiveFor(isDesktopPlatform: isDesktop);
                      return SettingQualityChipRow(
                        icon: Icons.multitrack_audio_rounded,
                        title: 'Resampling quality',
                        subtitle: isDesktop
                            ? 'Tunes native libswresample filtering or optional libsoxr on desktop (falls back to High if unavailable).'
                            : 'Android uses native libswresample tuning. Desktop supports optional libsoxr fallback.',
                        options: resamplerOptions.map((q) => q.label).toList(),
                        selected: selectedQuality.label,
                        onSelected: (label) async {
                          final picked = resamplerOptions
                              .firstWhere((q) => q.label == label);
                          final cubit = context.read<SettingsCubit>();
                          await cubit.setResamplerQuality(picked.key);
                          final current = ResamplerQuality.fromStored(
                            cubit.state.resamplerQuality,
                          );
                          await player.configureResamplerQuality(current);
                        },
                      );
                    },
                  ),
                  if (Platform.isAndroid) ...[
                    const SettingDivider(),
                    SettingQualityChipRow(
                      icon: Icons.speaker_group_rounded,
                      title: 'Android audio backend',
                      subtitle:
                          'AudioTrack is recommended for lower jitter on modern Android (falls back to OpenSL ES if needed). Applies on the next track.',
                      options: AndroidAudioOutput.values
                          .map((b) => b.label)
                          .toList(),
                      selected: AndroidAudioOutput.fromStored(
                        state.androidAudioOutput,
                      ).label,
                      onSelected: (label) async {
                        final backend = AndroidAudioOutput.values
                            .firstWhere((b) => b.label == label);
                        await context
                            .read<SettingsCubit>()
                            .setAndroidAudioOutput(backend.key);
                        await player.configureAndroidAudioOutput(backend);
                      },
                    ),
                    const SettingDivider(),
                    UsbBitPerfectControls(
                      enabled: state.usbBitPerfect,
                      statusStream: player.usbBitPerfectStatus.stream,
                      initialStatus: player.usbBitPerfectStatus.value,
                      onToggle: (v) async {
                        final cubit = context.read<SettingsCubit>();
                        await cubit.setUsbBitPerfect(v);
                        await player.configureUsbBitPerfect(
                          cubit.state.usbBitPerfect,
                        );
                      },
                      onRefresh: () => player.refreshUsbBitPerfect(
                        reengageIfEnabled: true,
                      ),
                    ),
                  ],
                  if (Platform.isWindows || Platform.isLinux) ...[
                    const SettingDivider(),
                    DesktopExclusiveControls(
                      enabled: state.desktopAudioExclusive,
                      statusStream: player.engine.desktopExclusiveStatusStream,
                      initialStatus: player.engine.desktopExclusiveStatus,
                      onToggle: (v) async {
                        final cubit = context.read<SettingsCubit>();
                        await cubit.setDesktopAudioExclusive(v);
                        await player.configureDesktopAudioExclusive(
                          cubit.state.desktopAudioExclusive,
                        );
                      },
                    ),
                  ],
                  if (Platform.isAndroid ||
                      Platform.isWindows ||
                      Platform.isLinux) ...[
                    const SettingDivider(),
                    const _SpatialControls(),
                  ],
                ],
              ),

              const SizedBox(height: 28),

              // ─── Playback ──────────────────────────────────────────────
              SettingSectionHeader(label: l10n.playerSettingPlaybackHeader),
              SettingCard(
                children: [
                  SettingToggleTile(
                    icon: MingCute.music_2_line,
                    title: l10n.playerSettingAutoPlay,
                    subtitle: l10n.playerSettingAutoPlaySubtitle,
                    value: state.autoPlay,
                    onChanged: (v) =>
                        context.read<SettingsCubit>().setAutoPlay(v),
                  ),
                  const SettingDivider(),
                  SettingToggleTile(
                    icon: MingCute.search_2_line,
                    title: l10n.playerSettingAutoFallback,
                    subtitle: l10n.playerSettingAutoFallbackSubtitle,
                    value: state.autoResolveUnavailableTracks,
                    onChanged: (v) => context
                        .read<SettingsCubit>()
                        .setAutoResolveUnavailableTracks(v),
                  ),
                  const SettingDivider(),
                  _CrossfadeSlider(
                    value: state.crossfadeDuration,
                    onChanged: (v) {
                      context.read<SettingsCubit>().setCrossfadeDuration(v);
                      context
                          .read<BloomeePlayerCubit>()
                          .bloomeePlayer
                          .setCrossfadeDuration(Duration(seconds: v));
                    },
                  ),
                  const SettingDivider(),
                  SettingToggleTile(
                    icon: Icons.album_rounded,
                    title: 'Auto-gapless for albums',
                    subtitle:
                        'Skips crossfade overlap between consecutive tracks from the same album when shuffle is off.',
                    value: state.autoGapless,
                    onChanged: (v) async {
                      final cubit = context.read<SettingsCubit>();
                      await cubit.setAutoGapless(v);
                      await player.configureAutoGapless(
                        cubit.state.autoGapless,
                      );
                    },
                  ),
                  const SettingDivider(),
                  SettingNavTile(
                    icon: Icons.equalizer_rounded,
                    title: l10n.playerSettingEqualizer,
                    subtitle: state.eqEnabled
                        ? l10n.playerSettingEqualizerActivePreset(
                            equalizerPresetLabel(l10n, state.eqPreset))
                        : l10n.playerSettingEqualizerSubtitle,
                    badge: state.eqEnabled
                        ? l10n.playerSettingEqualizerActive
                        : null,
                    roundBottom: true,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const EqualizerView()),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 40),
            ],
          );
        },
      ),
    );
  }
}

// ─── Crossfade Slider ────────────────────────────────────────────────────────

class _CrossfadeSlider extends StatefulWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const _CrossfadeSlider({required this.value, required this.onChanged});

  @override
  State<_CrossfadeSlider> createState() => _CrossfadeSliderState();
}

class _CrossfadeSliderState extends State<_CrossfadeSlider> {
  late double _localValue;

  @override
  void initState() {
    super.initState();
    _localValue = widget.value.toDouble();
  }

  @override
  void didUpdateWidget(_CrossfadeSlider old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _localValue = widget.value.toDouble();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final description = _localValue == 0
        ? l10n.playerSettingCrossfadeInstant
        : l10n.playerSettingCrossfadeBlend(_localValue.toInt());
    final offLabel = l10n.playerSettingCrossfadeOff;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SettingIconBox(icon: Icons.graphic_eq_rounded),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.playerSettingCrossfade,
                      style: const TextStyle(
                        color: Default_Theme.primaryColor2,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ).merge(Default_Theme.secondoryTextStyleMedium),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: TextStyle(
                        color:
                            Default_Theme.primaryColor2.withValues(alpha: 0.5),
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ).merge(Default_Theme.secondoryTextStyle),
                    ),
                  ],
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                transitionBuilder: (child, anim) =>
                    FadeTransition(opacity: anim, child: child),
                child: _localValue == 0
                    ? Text(
                        offLabel,
                        key: const ValueKey('off'),
                        style: TextStyle(
                          color: Default_Theme.primaryColor2
                              .withValues(alpha: 0.4),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ).merge(Default_Theme.secondoryTextStyleMedium),
                      )
                    : Text(
                        '${_localValue.toInt()}s',
                        key: ValueKey(_localValue.toInt()),
                        style: const TextStyle(
                          color: Default_Theme.accentColor2,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ).merge(Default_Theme.secondoryTextStyleMedium),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              activeTrackColor: Default_Theme.accentColor2,
              inactiveTrackColor:
                  Default_Theme.primaryColor2.withValues(alpha: 0.1),
              thumbColor: Default_Theme.accentColor2,
              overlayColor: Default_Theme.accentColor2.withValues(alpha: 0.15),
              tickMarkShape:
                  const RoundSliderTickMarkShape(tickMarkRadius: 2.5),
              activeTickMarkColor:
                  Default_Theme.themeColor.withValues(alpha: 0.5),
              inactiveTickMarkColor:
                  Default_Theme.primaryColor2.withValues(alpha: 0.2),
            ),
            child: Slider(
              min: 0,
              max: 12,
              divisions: 6,
              value: _localValue,
              onChanged: (v) => setState(() => _localValue = v),
              onChangeEnd: (v) => widget.onChanged(v.toInt()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [0, 2, 4, 6, 8, 10, 12].map((v) {
                final active = _localValue.toInt() == v;
                return Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      v == 0 ? offLabel : '${v}s',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: active
                            ? Default_Theme.accentColor2
                            : Default_Theme.primaryColor2
                                .withValues(alpha: 0.3),
                        fontSize: 11,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      ).merge(Default_Theme.secondoryTextStyle),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpatialControls extends StatefulWidget {
  const _SpatialControls();

  @override
  State<_SpatialControls> createState() => _SpatialControlsState();
}

class _SpatialControlsState extends State<_SpatialControls> {
  late final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
  double? dragging;
  bool busy = false;
  late var status = AndroidSpatial.status();

  Future<void> select(SpatialMode mode, int radius) async {
    if (busy) return;
    if (mode == SpatialMode.hdmi) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Use HDMI passthrough?'),
          content: const Text(
              'Lower the receiver volume first. A compatible HDMI receiver controls volume during passthrough. App volume and EQ may have no effect. Crossfade and preloading will be disabled. Only use with a receiver that supports Dolby Atmos.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Enable for this session')),
          ],
        ),
      );
      if (!mounted || ok != true) return;
    }
    setState(() => busy = true);
    try {
      await player.configureSpatial(mode, radius);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          dragging = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = player.engine;
    final mode = engine.spatialMode;
    final options = [
      SpatialMode.off,
      if (Platform.isAndroid) SpatialMode.android,
      if (Platform.isLinux || Platform.isWindows) ...[
        SpatialMode.surround,
        SpatialMode.headphones,
        SpatialMode.hdmi,
      ],
    ];
    final radius = dragging ?? engine.headRadius.toDouble();
    final description = switch (mode) {
      SpatialMode.off => 'No additional spatial processing.',
      SpatialMode.surround =>
        'Headphone room simulation with early reflections at the track\'s native sample rate.',
      SpatialMode.headphones =>
        'Adjust the head model for two virtual speakers at the track\'s native sample rate.',
      SpatialMode.android =>
        'Prefers 5.1 on compatible routes. Enable spatial audio and head tracking in Android device settings.',
      SpatialMode.hdmi =>
        'Prefers provider-tagged Atmos streams. Check the receiver display for the actual format.',
    };
    return IgnorePointer(
      ignoring: busy,
      child: Column(children: [
        SettingQualityChipRow(
          icon: Icons.headphones_rounded,
          title: 'Spatial audio',
          subtitle:
              '$description Source and routing changes apply on the next track.',
          options: options.map((m) => m.label).toList(),
          selected: mode.label,
          onSelected: (v) => select(
              options.firstWhere((m) => m.label == v), engine.headRadius),
        ),
        if (mode == SpatialMode.headphones) ...[
          Text('Head radius: $radius mm',
              style: const TextStyle(color: Default_Theme.primaryColor2)),
          Slider(
            min: 70,
            max: 110,
            divisions: 40,
            value: radius,
            onChanged: (value) => setState(() => dragging = value),
            onChangeEnd: (value) => select(mode, value.round()),
          ),
        ],
        if (Platform.isAndroid)
          FutureBuilder(
            future: status,
            builder: (context, snapshot) => TextButton.icon(
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() => status = AndroidSpatial.status()),
              label: Text(snapshot.data == null
                  ? 'Checking output…'
                  : snapshot.data!.ready
                      ? (snapshot.data!.tracker
                          ? '5.1 capable · Head tracker available'
                          : '5.1 capable · No head tracker detected')
                      : 'Spatial audio unavailable or off · Refresh'),
            ),
          ),
      ]),
    );
  }
}

/// Opt-in Android 14+ USB DAC bit-perfect toggle with live hardware status.
/// Public so widget tests can verify narrow phone layouts across platforms.
class UsbBitPerfectControls extends StatelessWidget {
  final bool enabled;
  final Stream<UsbBitPerfectStatus> statusStream;
  final UsbBitPerfectStatus initialStatus;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRefresh;

  const UsbBitPerfectControls({
    super.key,
    required this.enabled,
    required this.statusStream,
    required this.initialStatus,
    required this.onToggle,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<UsbBitPerfectStatus>(
      stream: statusStream,
      initialData: initialStatus,
      builder: (context, snapshot) {
        final status = snapshot.data ?? initialStatus;
        final isEngaged = status.isEngaged;
        final isNativeRate = status.isNativeRateActive;
        final isCarBlocked =
            status.isCarMode || status.reason == 'car_mode_blocked';
        final isEngagedPermissionError =
            isEngaged && status.reason == 'permission_denied';
        final isCaution = isCarBlocked || isEngagedPermissionError;
        final statusColor = isCaution
            ? Colors.amber.shade300
            : isEngaged
                ? Default_Theme.accentColor2
                : Default_Theme.primaryColor2.withValues(alpha: 0.65);
        final statusIcon = isCaution
            ? Icons.warning_amber_rounded
            : isEngaged
                ? Icons.check_circle_outline_rounded
                : isNativeRate
                    ? Icons.tune_rounded
                    : Icons.info_outline_rounded;
        final mediaTekNote = status.mediaTekCautionLabel;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingToggleTile(
              icon: Icons.usb_rounded,
              title: 'Bit-perfect USB DAC (Android 14+)',
              subtitle:
                  'Requests MIXER_BEHAVIOR_BIT_PERFECT on compatible USB DACs '
                  '(falls back to native sample-rate mixing without bypassing DSP '
                  'when unsupported). In bit-perfect mode, Android bypasses app '
                  'EQ/volume and hands volume control to the USB DAC.',
              value: enabled,
              onChanged: onToggle,
            ),
            if (enabled || isEngaged)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.amber.shade300.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.volume_up_rounded,
                        size: 16,
                        color: Colors.amber.shade300,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'In bit-perfect mode, Android bypasses app EQ/volume '
                          'and hands volume control to the USB DAC. Lower the '
                          'DAC/headphone volume first — DACs without hardware '
                          'volume control may play at full volume.',
                          softWrap: true,
                          style: Default_Theme.secondoryTextStyle.copyWith(
                            color: Colors.amber.shade200,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                12,
                mediaTekNote != null ? 4 : 12,
              ),
              child: Row(
                children: [
                  Icon(
                    statusIcon,
                    size: 16,
                    color: statusColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status.statusLabel,
                      softWrap: true,
                      style: Default_Theme.secondoryTextStyle.copyWith(
                        color: statusColor,
                        fontSize: 12.5,
                        fontWeight: (isEngaged || isCaution)
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    color: Default_Theme.primaryColor2.withValues(alpha: 0.7),
                    tooltip: 'Refresh USB DAC status',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: onRefresh,
                  ),
                ],
              ),
            ),
            if (mediaTekNote != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 15,
                      color: Colors.amber.shade300,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        mediaTekNote,
                        softWrap: true,
                        style: Default_Theme.secondoryTextStyle.copyWith(
                          color: Colors.amber.shade200,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Opt-in Windows/Linux `audio-exclusive=yes` toggle with honest backend status.
/// Public so widget tests can verify narrow phone layouts across platforms.
class DesktopExclusiveControls extends StatelessWidget {
  final bool enabled;
  final Stream<DesktopExclusiveStatus> statusStream;
  final DesktopExclusiveStatus initialStatus;
  final ValueChanged<bool> onToggle;

  const DesktopExclusiveControls({
    super.key,
    required this.enabled,
    required this.statusStream,
    required this.initialStatus,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DesktopExclusiveStatus>(
      stream: statusStream,
      initialData: initialStatus,
      builder: (context, snapshot) {
        final status = snapshot.data ?? initialStatus;
        final isEngaged = status.engaged;
        final hasError = !isEngaged &&
            status.requested &&
            (status.errorMessage?.isNotEmpty ?? false);
        final statusColor = isEngaged
            ? Default_Theme.accentColor2
            : hasError
                ? Colors.amber.shade300
                : Default_Theme.primaryColor2.withValues(alpha: 0.65);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              toggled: enabled,
              button: true,
              label: 'Exclusive audio output (Desktop)',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onToggle(!enabled),
                  borderRadius: BorderRadius.circular(20),
                  highlightColor:
                      Default_Theme.primaryColor2.withValues(alpha: 0.05),
                  splashColor:
                      Default_Theme.primaryColor2.withValues(alpha: 0.05),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    child: Row(
                      children: [
                        const SettingIconBox(icon: Icons.speaker_rounded),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Exclusive audio output (Desktop)',
                                style: Default_Theme.secondoryTextStyleMedium
                                    .copyWith(
                                  color: Default_Theme.primaryColor2,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Mutes other apps while active and may bypass the OS volume mixer. '
                                'EQ and ReplayGain remain active unless turned off. '
                                'Disables crossfade and preloading to avoid exclusive lock contention.',
                                style: Default_Theme.secondoryTextStyle.copyWith(
                                  color: Default_Theme.primaryColor2
                                      .withValues(alpha: 0.5),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          child: Center(
                            child: IgnorePointer(
                              child: BloomeeSwitch(
                                value: enabled,
                                onChanged: () {},
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      isEngaged
                          ? Icons.check_circle_outline_rounded
                          : hasError
                              ? Icons.warning_amber_rounded
                              : Icons.info_outline_rounded,
                      size: 16,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status.statusLabel,
                      softWrap: true,
                      style: Default_Theme.secondoryTextStyle.copyWith(
                        color: statusColor,
                        fontSize: 12.5,
                        fontWeight: isEngaged || hasError
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
