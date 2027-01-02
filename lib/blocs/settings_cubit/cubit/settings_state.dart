// ignore_for_file: public_member_api_docs, sort_constructors_first
part of 'settings_cubit.dart';

class SettingsState extends Equatable {
  final bool settingsReady; // true only after all settings loaded from DB
  final bool autoUpdateNotify;
  final bool autoSlideCharts;
  final String downPath;
  final String downQuality;
  final String strmQuality;
  final String strmQualityWifi;
  final String strmQualityMobile;
  final bool preferHighestBitrateWifi;
  final String replayGainMode;
  final String replayGainFallback;
  final String androidAudioOutput;
  final bool usbBitPerfect;
  final String resamplerQuality;
  final bool desktopAudioExclusive;
  final bool autoDownloadLiked;
  final bool autoDownloadWifiOnly;
  final bool autoBackup;
  final String historyClearTime;
  final bool autoGetCountry;
  final bool lFMPicks;
  final bool lastFMScrobble;
  final bool autoSaveLyrics;
  final bool autoPlay;
  final bool autoResolveUnavailableTracks;
  final String languageCode;
  final String countryCode;
  final Map chartMap;
  final int crossfadeDuration; // seconds, 0 = disabled
  final bool autoGapless;
  final bool eqEnabled;
  final List<double> eqBandGains; // 10 gains, -15..+15 dB
  final String eqPreset;

  /// EQ routing source: 'builtin' or 'device'.
  /// See [EqSourceValues] for valid values.
  final String eqSource;

  final String homePluginId; // content resolver plugin for home sections
  final String searchPluginId; // persisted search plugin selection
  final List<String> resolverPriority; // content resolver priority order
  final List<String> lyricsPriority; // lyrics provider plugin priority order
  final String suggestionPluginId; // search suggestion provider plugin

  const SettingsState({
    required this.settingsReady,
    required this.autoUpdateNotify,
    required this.autoSlideCharts,
    required this.downPath,
    required this.downQuality,
    required this.strmQuality,
    required this.strmQualityWifi,
    required this.strmQualityMobile,
    required this.preferHighestBitrateWifi,
    required this.replayGainMode,
    required this.replayGainFallback,
    required this.androidAudioOutput,
    required this.usbBitPerfect,
    required this.resamplerQuality,
    required this.desktopAudioExclusive,
    required this.autoDownloadLiked,
    required this.autoDownloadWifiOnly,
    required this.autoBackup,
    required this.historyClearTime,
    required this.autoGetCountry,
    required this.languageCode,
    required this.countryCode,
    required this.autoSaveLyrics,
    required this.lFMPicks,
    required this.lastFMScrobble,
    required this.chartMap,
    required this.autoPlay,
    required this.autoResolveUnavailableTracks,
    required this.crossfadeDuration,
    required this.autoGapless,
    required this.eqEnabled,
    required this.eqBandGains,
    required this.eqPreset,
    required this.eqSource,
    required this.homePluginId,
    required this.searchPluginId,
    required this.resolverPriority,
    required this.lyricsPriority,
    required this.suggestionPluginId,
  });

  SettingsState copyWith({
    bool? settingsReady,
    bool? autoUpdateNotify,
    bool? autoSlideCharts,
    String? downPath,
    String? downQuality,
    String? strmQuality,
    String? strmQualityWifi,
    String? strmQualityMobile,
    bool? preferHighestBitrateWifi,
    String? replayGainMode,
    String? replayGainFallback,
    String? androidAudioOutput,
    bool? usbBitPerfect,
    String? resamplerQuality,
    bool? desktopAudioExclusive,
    bool? autoDownloadLiked,
    bool? autoDownloadWifiOnly,
    bool? autoBackup,
    String? historyClearTime,
    bool? autoGetCountry,
    String? languageCode,
    String? countryCode,
    bool? lFMPicks,
    bool? lastFMScrobble,
    Map? chartMap,
    bool? autoSaveLyrics,
    bool? autoPlay,
    bool? autoResolveUnavailableTracks,
    int? crossfadeDuration,
    bool? autoGapless,
    bool? eqEnabled,
    List<double>? eqBandGains,
    String? eqPreset,
    String? eqSource,
    String? homePluginId,
    String? searchPluginId,
    List<String>? resolverPriority,
    List<String>? lyricsPriority,
    String? suggestionPluginId,
  }) {
    return SettingsState(
      settingsReady: settingsReady ?? this.settingsReady,
      autoUpdateNotify: autoUpdateNotify ?? this.autoUpdateNotify,
      autoSlideCharts: autoSlideCharts ?? this.autoSlideCharts,
      downPath: downPath ?? this.downPath,
      downQuality: downQuality ?? this.downQuality,
      strmQuality: strmQuality ?? this.strmQuality,
      strmQualityWifi: strmQualityWifi ?? this.strmQualityWifi,
      strmQualityMobile: strmQualityMobile ?? this.strmQualityMobile,
      preferHighestBitrateWifi:
          preferHighestBitrateWifi ?? this.preferHighestBitrateWifi,
      replayGainMode: replayGainMode ?? this.replayGainMode,
      replayGainFallback: replayGainFallback ?? this.replayGainFallback,
      androidAudioOutput: androidAudioOutput ?? this.androidAudioOutput,
      usbBitPerfect: usbBitPerfect ?? this.usbBitPerfect,
      resamplerQuality: resamplerQuality ?? this.resamplerQuality,
      desktopAudioExclusive:
          desktopAudioExclusive ?? this.desktopAudioExclusive,
      autoDownloadLiked: autoDownloadLiked ?? this.autoDownloadLiked,
      autoDownloadWifiOnly: autoDownloadWifiOnly ?? this.autoDownloadWifiOnly,
      autoBackup: autoBackup ?? this.autoBackup,
      historyClearTime: historyClearTime ?? this.historyClearTime,
      autoGetCountry: autoGetCountry ?? this.autoGetCountry,
      languageCode: languageCode ?? this.languageCode,
      countryCode: countryCode ?? this.countryCode,
      lFMPicks: lFMPicks ?? this.lFMPicks,
      lastFMScrobble: lastFMScrobble ?? this.lastFMScrobble,
      chartMap: Map.from(chartMap ?? this.chartMap),
      autoSaveLyrics: autoSaveLyrics ?? this.autoSaveLyrics,
      autoPlay: autoPlay ?? this.autoPlay,
      autoResolveUnavailableTracks:
          autoResolveUnavailableTracks ?? this.autoResolveUnavailableTracks,
      crossfadeDuration: crossfadeDuration ?? this.crossfadeDuration,
      autoGapless: autoGapless ?? this.autoGapless,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqBandGains: eqBandGains != null
          ? List<double>.from(eqBandGains)
          : List<double>.from(this.eqBandGains),
      eqPreset: eqPreset ?? this.eqPreset,
      eqSource: eqSource ?? this.eqSource,
      homePluginId: homePluginId ?? this.homePluginId,
      searchPluginId: searchPluginId ?? this.searchPluginId,
      resolverPriority: resolverPriority != null
          ? List<String>.from(resolverPriority)
          : List<String>.from(this.resolverPriority),
      lyricsPriority: lyricsPriority != null
          ? List<String>.from(lyricsPriority)
          : List<String>.from(this.lyricsPriority),
      suggestionPluginId: suggestionPluginId ?? this.suggestionPluginId,
    );
  }

  @override
  List<Object?> get props => [
        settingsReady,
        autoUpdateNotify,
        autoSlideCharts,
        downPath,
        downQuality,
        strmQuality,
        strmQualityWifi,
        strmQualityMobile,
        preferHighestBitrateWifi,
        replayGainMode,
        replayGainFallback,
        androidAudioOutput,
        usbBitPerfect,
        resamplerQuality,
        desktopAudioExclusive,
        autoDownloadLiked,
        autoDownloadWifiOnly,
        autoBackup,
        historyClearTime,
        autoGetCountry,
        languageCode,
        countryCode,
        chartMap,
        lFMPicks,
        lastFMScrobble,
        autoSaveLyrics,
        autoPlay,
        autoResolveUnavailableTracks,
        crossfadeDuration,
        autoGapless,
        eqEnabled,
        eqBandGains,
        eqPreset,
        eqSource,
        homePluginId,
        searchPluginId,
        resolverPriority,
        lyricsPriority,
        suggestionPluginId,
      ];
}

class SettingsInitial extends SettingsState {
  SettingsInitial()
      : super(
          settingsReady: false,
          autoUpdateNotify: true,
          autoSlideCharts: true,
          downPath: "",
          downQuality: "Medium",
          strmQuality: "High",
          strmQualityWifi: "High",
          strmQualityMobile: "High",
          preferHighestBitrateWifi: false,
          replayGainMode: ReplayGainValues.off,
          replayGainFallback: ReplayGainFallbackValues.off,
          androidAudioOutput: AndroidAudioOutputValues.audioTrack,
          usbBitPerfect: false,
          resamplerQuality: ResamplerQualityValues.standard,
          desktopAudioExclusive: false,
          autoDownloadLiked: false,
          autoDownloadWifiOnly: true,
          autoBackup: true,
          historyClearTime: "30",
          autoGetCountry: true,
          languageCode: '',
          countryCode: "US",
          chartMap: {},
          lFMPicks: false,
          lastFMScrobble: true,
          autoSaveLyrics: false,
          autoPlay: true,
          autoResolveUnavailableTracks: true,
          crossfadeDuration: 2,
          autoGapless: false,
          eqEnabled: false,
          eqBandGains: List<double>.filled(10, 0.0),
          eqPreset: 'Flat',
          eqSource: EqSourceValues.builtin,
          homePluginId: '',
          searchPluginId: '',
          resolverPriority: const [],
          lyricsPriority: const [],
          suggestionPluginId: '',
        );
}
