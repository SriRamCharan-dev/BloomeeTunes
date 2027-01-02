import 'package:Bloomee/repository/backup/backup_repository.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/constants/cache_keys.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/services/player/stream_quality_selector.dart';
import 'package:Bloomee/utils/country_info.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path_provider/path_provider.dart';
part 'settings_state.dart';

class SettingsCubit extends Cubit<SettingsState> {
  final SettingsRepository _settingsRepo;
  final BackupRepository _backupRepository;
  int _replayGainFallbackSeq = 0;
  Future<void> _replayGainFallbackWrite = Future<void>.value();
  int _usbBitPerfectSeq = 0;
  Future<void> _usbBitPerfectWrite = Future<void>.value();
  int _autoGaplessSeq = 0;
  Future<void> _autoGaplessWrite = Future<void>.value();
  int _resamplerQualitySeq = 0;
  Future<void> _resamplerQualityWrite = Future<void>.value();
  int _desktopAudioExclusiveSeq = 0;
  Future<void> _desktopAudioExclusiveWrite = Future<void>.value();
  int _preferHighestBitrateWifiSeq = 0;
  Future<void> _preferHighestBitrateWifiWrite = Future<void>.value();

  SettingsCubit(this._settingsRepo,
      {required BackupRepository backupRepository})
      : _backupRepository = backupRepository,
        super(SettingsInitial()) {
    _initSettings();
    _autoBackupWithGate();
  }

  Future<void> reload() => _initSettings();

  // Load settings in parallel, then emit once.
  // Previously 20+ individual emits cascaded widget rebuilds before the app
  // was visible. Now there is one Future.wait and one state transition.
  //
  // Additional fix: wrap every platform-channel-backed call in try-catch so a
  // single read failure (e.g. getDownloadsDirectory() on a device where external
  // storage is unavailable) does not leave settingsReady permanently false.
  //
  // Additional fix: guard the emit with `isClosed` to handle the edge case
  // where the cubit is closed during startup (app killed mid-init).
  Future<void> _initSettings() async {
    final results = await Future.wait([
      // [0] autoUpdateNotify
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoUpdateNotify),
        SettingKeys.autoUpdateNotify,
      ),
      // [1] autoSlideCharts
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoSlideCharts),
        SettingKeys.autoSlideCharts,
      ),
      // [2] downPath - may need async platform call for default
      _resolveDownPath(),
      // [3] downQuality
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.downQuality,
            defaultValue: AudioStreamQualityPreference.medium.label),
        SettingKeys.downQuality,
      ),
      // [4] strmQuality
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.strmQuality),
        SettingKeys.strmQuality,
      ),
      // [5] historyClearTime
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.historyClearTime),
        SettingKeys.historyClearTime,
      ),
      // [6] lastFMScrobble
      _readSetting(
        () => _settingsRepo.getSettingBool(CacheKeys.lFMScrobbleSetting),
        CacheKeys.lFMScrobbleSetting,
      ),
      // [7] autoPlay
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoPlay),
        SettingKeys.autoPlay,
      ),
      // [8] autoResolveUnavailableTracks
      _readSetting(
        () => _settingsRepo
            .getSettingBool(SettingKeys.autoResolveUnavailableTracks),
        SettingKeys.autoResolveUnavailableTracks,
      ),
      // [9] lFMPicks
      _readSetting(
        () => _settingsRepo.getSettingBool(CacheKeys.lFMUIPicks),
        CacheKeys.lFMUIPicks,
      ),
      // [10] autoBackup
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoBackup),
        SettingKeys.autoBackup,
      ),
      // [11] autoGetCountry
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoGetCountry),
        SettingKeys.autoGetCountry,
      ),
      // [12] languageCode
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.languageCode),
        SettingKeys.languageCode,
      ),
      // [13] countryCode
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.countryCode),
        SettingKeys.countryCode,
      ),
      // [14] autoSaveLyrics
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoSaveLyrics),
        SettingKeys.autoSaveLyrics,
      ),
      // [15] chartShowMap
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.chartShowMap),
        SettingKeys.chartShowMap,
      ),
      // [16] crossfadeDuration
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.crossfadeDuration),
        SettingKeys.crossfadeDuration,
      ),
      // [17] eqEnabled
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.eqEnabled),
        SettingKeys.eqEnabled,
      ),
      // [18] eqBandGains
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.eqBandGains),
        SettingKeys.eqBandGains,
      ),
      // [19] eqPreset
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.eqPreset,
            defaultValue: 'Flat'),
        SettingKeys.eqPreset,
      ),
      // [20] eqSource
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.eqSource,
            defaultValue: EqSourceValues.builtin),
        SettingKeys.eqSource,
      ),
      // [21] homePluginId
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.homePluginId,
            defaultValue: ''),
        SettingKeys.homePluginId,
      ),
      // [22] searchPluginId
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.searchPluginId,
            defaultValue: ''),
        SettingKeys.searchPluginId,
      ),
      // [23] resolverPriority
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.resolverPriority,
            defaultValue: '[]'),
        SettingKeys.resolverPriority,
      ),
      // [24] lyricsPriority
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.lyricsPriority,
            defaultValue: '[]'),
        SettingKeys.lyricsPriority,
      ),
      // [25] suggestionPluginId
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.suggestionPluginId,
            defaultValue: ''),
        SettingKeys.suggestionPluginId,
      ),
      // [26] replayGainMode
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.replayGainMode,
            defaultValue: ReplayGainValues.off),
        SettingKeys.replayGainMode,
      ),
      // [27] androidAudioOutput
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.androidAudioOutput,
            defaultValue: AndroidAudioOutputValues.audioTrack),
        SettingKeys.androidAudioOutput,
      ),
      // [28] autoDownloadLiked
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoDownloadLiked),
        SettingKeys.autoDownloadLiked,
      ),
      // [29] autoDownloadWifiOnly
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoDownloadWifiOnly),
        SettingKeys.autoDownloadWifiOnly,
      ),
      // [30] strmQualityWifi
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.strmQualityWifi),
        SettingKeys.strmQualityWifi,
      ),
      // [31] strmQualityMobile
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.strmQualityMobile),
        SettingKeys.strmQualityMobile,
      ),
      // [32] replayGainFallback
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.replayGainFallback,
            defaultValue: ReplayGainFallbackValues.off),
        SettingKeys.replayGainFallback,
      ),
      // [33] usbBitPerfect
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.usbBitPerfect),
        SettingKeys.usbBitPerfect,
      ),
      // [34] autoGapless
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.autoGapless),
        SettingKeys.autoGapless,
      ),
      // [35] resamplerQuality
      _readSetting(
        () => _settingsRepo.getSettingStr(SettingKeys.resamplerQuality,
            defaultValue: ResamplerQualityValues.standard),
        SettingKeys.resamplerQuality,
      ),
      // [36] desktopAudioExclusive
      _readSetting(
        () => _settingsRepo.getSettingBool(SettingKeys.desktopAudioExclusive),
        SettingKeys.desktopAudioExclusive,
      ),
      // [37] preferHighestBitrateWifi
      _readSetting(
        () =>
            _settingsRepo.getSettingBool(SettingKeys.preferHighestBitrateWifi),
        SettingKeys.preferHighestBitrateWifi,
      ),
    ]);

    // Normalize stream quality labels.
    final rawDownQ = results[3] as String?;
    final normalizedDownQ = normalizeStoredStreamQualityLabel(rawDownQ,
        fallback: AudioStreamQualityPreference.medium.label);
    if (rawDownQ != normalizedDownQ) {
      _settingsRepo.putSettingStr(SettingKeys.downQuality, normalizedDownQ);
    }

    final rawStrmQ = results[4] as String?;
    final normalizedStrmQ = normalizeStoredStreamQualityLabel(rawStrmQ,
        fallback: AudioStreamQualityPreference.high.label);
    if (rawStrmQ != normalizedStrmQ) {
      _settingsRepo.putSettingStr(SettingKeys.strmQuality, normalizedStrmQ);
    }

    final rawWifiQ = results[30] as String?;
    final normalizedWifiQ = normalizeStoredStreamQualityLabel(rawWifiQ,
        fallback: normalizedStrmQ);
    final rawMobileQ = results[31] as String?;
    final normalizedMobileQ = normalizeStoredStreamQualityLabel(rawMobileQ,
        fallback: normalizedStrmQ);

    // Parse chart map.
    Map chartMap = {};
    final chartJson = results[15] as String?;
    if (chartJson != null) {
      try {
        chartMap = jsonDecode(chartJson);
      } catch (_) {}
    }

    // Normalize crossfade duration.
    final cfStr = results[16] as String?;
    final crossfadeSeconds =
        (int.tryParse((cfStr ?? '').trim()) ?? 2).clamp(0, 12);
    if (cfStr != crossfadeSeconds.toString()) {
      _settingsRepo.putSettingStr(
          SettingKeys.crossfadeDuration, crossfadeSeconds.toString());
    }

    // Parse EQ gains.
    List<double> eqGains = List<double>.filled(10, 0.0);
    final gainsJson = results[18] as String?;
    if (gainsJson != null) {
      try {
        final decoded = jsonDecode(gainsJson) as List;
        final parsed = decoded.map((e) => (e as num).toDouble()).toList();
        if (parsed.length == 10) eqGains = parsed;
      } catch (e) {
        log('Failed to decode EQ gains: $e', name: 'SettingsCubit');
      }
    }

    // Parse plugin priority lists.
    List<String> resolverPriority = const [];
    try {
      final rj = results[23] as String?;
      if (rj != null && rj.isNotEmpty) {
        resolverPriority = (jsonDecode(rj) as List).cast<String>();
      }
    } catch (_) {}

    List<String> lyricsPriority = const [];
    try {
      final lj = results[24] as String?;
      if (lj != null && lj.isNotEmpty) {
        lyricsPriority = (jsonDecode(lj) as List).cast<String>();
      }
    } catch (_) {}

    // Normalize country code.
    final rawCountry = results[13] as String?;
    final normalizedCountry =
        CountryInfoService.normalizeCountryCode(rawCountry);
    final resolvedCountry = normalizedCountry.isNotEmpty
        ? normalizedCountry
        : CountryInfoService.defaultCountryCode;

    // Validate EQ source.
    final rawEqSource = results[20] as String?;
    final eqSource = rawEqSource == EqSourceValues.device
        ? EqSourceValues.device
        : EqSourceValues.builtin;

    final rawReplayGain = (results[26] as String?)?.trim().toLowerCase();
    final replayGainMode = const [
      ReplayGainValues.off,
      ReplayGainValues.track,
      ReplayGainValues.album,
    ].contains(rawReplayGain)
        ? rawReplayGain!
        : ReplayGainValues.off;

    final rawReplayGainFallback = (results[32] as String?)?.trim().toLowerCase();
    final replayGainFallback = const [
      ReplayGainFallbackValues.off,
      ReplayGainFallbackValues.balanced,
      ReplayGainFallbackValues.quiet,
    ].contains(rawReplayGainFallback)
        ? rawReplayGainFallback!
        : ReplayGainFallbackValues.off;

    final rawAndroidAo = (results[27] as String?)?.trim().toLowerCase();
    final androidAudioOutput =
        rawAndroidAo == AndroidAudioOutputValues.openSles
            ? AndroidAudioOutputValues.openSles
            : AndroidAudioOutputValues.audioTrack;

    final rawResamplerQuality = (results[35] as String?)?.trim().toLowerCase();
    final resamplerQuality = const [
      ResamplerQualityValues.standard,
      ResamplerQualityValues.high,
      ResamplerQualityValues.soxr,
    ].contains(rawResamplerQuality)
        ? rawResamplerQuality!
        : ResamplerQualityValues.standard;

    // Guard: cubit may be closed if the user killed the app during startup.
    if (isClosed) return;

    // Single emit: one widget tree rebuild instead of 20+.
    emit(SettingsState(
      settingsReady: true,
      autoUpdateNotify: (results[0] as bool?) ?? true,
      autoSlideCharts: (results[1] as bool?) ?? true,
      downPath: results[2] as String,
      downQuality: normalizedDownQ,
      strmQuality: normalizedStrmQ,
      strmQualityWifi: normalizedWifiQ,
      strmQualityMobile: normalizedMobileQ,
      preferHighestBitrateWifi: (results[37] as bool?) ?? false,
      replayGainMode: replayGainMode,
      replayGainFallback: replayGainFallback,
      androidAudioOutput: androidAudioOutput,
      usbBitPerfect: (results[33] as bool?) ?? false,
      resamplerQuality: resamplerQuality,
      desktopAudioExclusive: (results[36] as bool?) ?? false,
      autoDownloadLiked: (results[28] as bool?) ?? false,
      autoDownloadWifiOnly: (results[29] as bool?) ?? true,
      autoBackup: (results[10] as bool?) ?? false,
      historyClearTime: (results[5] as String?) ?? '30',
      autoGetCountry: (results[11] as bool?) ?? true,
      languageCode: (results[12] as String?) ?? '',
      countryCode: resolvedCountry,
      autoSaveLyrics: (results[14] as bool?) ?? false,
      lFMPicks: (results[9] as bool?) ?? false,
      lastFMScrobble: (results[6] as bool?) ?? false,
      chartMap: Map.from(chartMap),
      autoPlay: (results[7] as bool?) ?? true,
      autoResolveUnavailableTracks: (results[8] as bool?) ?? true,
      crossfadeDuration: crossfadeSeconds,
      autoGapless: (results[34] as bool?) ?? false,
      eqEnabled: (results[17] as bool?) ?? false,
      eqBandGains: eqGains,
      eqPreset: (results[19] as String?) ?? 'Flat',
      eqSource: eqSource,
      homePluginId: (results[21] as String?) ?? '',
      searchPluginId: (results[22] as String?) ?? '',
      resolverPriority: resolverPriority,
      lyricsPriority: lyricsPriority,
      suggestionPluginId: (results[25] as String?) ?? '',
    ));
  }

  Future<T?> _readSetting<T>(Future<T?> Function() read, String key) async {
    try {
      return await read();
    } catch (e) {
      log('Failed to read setting $key: $e', name: 'SettingsCubit');
      return null;
    }
  }

  // Each path resolver is wrapped in try-catch so a platform channel failure
  // (e.g. external storage unavailable) returns a recoverable empty string
  // rather than throwing and leaving settingsReady permanently false.
  Future<String> _resolveDownPath() async {
    try {
      final saved =
          await _settingsRepo.getSettingStr(SettingKeys.downPathSetting);
      if (saved != null) return saved;
      final path = ((await getDownloadsDirectory()) ??
              (await getApplicationDocumentsDirectory()))
          .path;
      await _settingsRepo.putSettingStr(SettingKeys.downPathSetting, path);
      return path;
    } catch (e) {
      log('_resolveDownPath failed: $e', name: 'SettingsCubit');
      return '';
    }
  }

  // M-13: Backup only once per 24 hours, not every cold start.
  Future<void> _autoBackupWithGate() async {
    try {
      await _backupRepository.automaticIfDue();
    } catch (error) {
      log('Auto-backup check failed: $error', name: 'SettingsCubit');
    }
  }

  // Setters

  void setChartShow(String title, bool value) {
    final m = Map.from(state.chartMap)..[title] = value;
    _settingsRepo.putSettingStr(SettingKeys.chartShowMap, jsonEncode(m));
    emit(state.copyWith(chartMap: m));
  }

  Future<void> setAutoPlay(bool v) async {
    await _settingsRepo.putSettingBool(SettingKeys.autoPlay, v);
    emit(state.copyWith(autoPlay: v));
  }

  Future<void> setAutoResolveUnavailableTracks(bool v) async {
    await _settingsRepo.putSettingBool(
        SettingKeys.autoResolveUnavailableTracks, v);
    emit(state.copyWith(autoResolveUnavailableTracks: v));
  }

  void setCountryCode(String v) {
    _settingsRepo.putSettingStr(SettingKeys.countryCode, v);
    emit(state.copyWith(countryCode: v));
  }

  void setLanguageCode(String v) {
    _settingsRepo.putSettingStr(SettingKeys.languageCode, v);
    emit(state.copyWith(languageCode: v));
  }

  void setAutoSaveLyrics(bool v) {
    _settingsRepo.putSettingBool(SettingKeys.autoSaveLyrics, v);
    emit(state.copyWith(autoSaveLyrics: v));
  }

  void setLastFMScrobble(bool v) {
    _settingsRepo.putSettingBool(CacheKeys.lFMScrobbleSetting, v);
    emit(state.copyWith(lastFMScrobble: v));
  }

  void setLastFMExpore(bool v) {
    _settingsRepo.putSettingBool(CacheKeys.lFMUIPicks, v);
    emit(state.copyWith(lFMPicks: v));
  }

  void setAutoGetCountry(bool v) {
    _settingsRepo.putSettingBool(SettingKeys.autoGetCountry, v);
    emit(state.copyWith(autoGetCountry: v));
  }

  void setAutoUpdateNotify(bool v) {
    _settingsRepo.putSettingBool(SettingKeys.autoUpdateNotify, v);
    emit(state.copyWith(autoUpdateNotify: v));
  }

  void setAutoSlideCharts(bool v) {
    _settingsRepo.putSettingBool(SettingKeys.autoSlideCharts, v);
    emit(state.copyWith(autoSlideCharts: v));
  }

  Future<void> setDownPath(String v) async {
    await _settingsRepo.putSettingStr(SettingKeys.downPathSetting, v);
    emit(state.copyWith(downPath: v));
  }

  void setDownQuality(String v) {
    final n = normalizeStoredStreamQualityLabel(v,
        fallback: AudioStreamQualityPreference.medium.label);
    _settingsRepo.putSettingStr(SettingKeys.downQuality, n);
    emit(state.copyWith(downQuality: n));
  }

  Future<void> setStrmQuality(String v) async {
    final n = normalizeStoredStreamQualityLabel(v,
        fallback: AudioStreamQualityPreference.high.label);
    await Future.wait([
      _settingsRepo.putSettingStr(SettingKeys.strmQuality, n),
      _settingsRepo.putSettingStr(SettingKeys.strmQualityWifi, n),
    ]);
    emit(state.copyWith(strmQuality: n, strmQualityWifi: n));
  }

  Future<void> setStrmQualityWifi(String v) async {
    final n = normalizeStoredStreamQualityLabel(v,
        fallback: AudioStreamQualityPreference.high.label);
    await Future.wait([
      _settingsRepo.putSettingStr(SettingKeys.strmQualityWifi, n),
      _settingsRepo.putSettingStr(SettingKeys.strmQuality, n),
    ]);
    emit(state.copyWith(strmQuality: n, strmQualityWifi: n));
  }

  Future<void> setStrmQualityMobile(String v) async {
    final n = normalizeStoredStreamQualityLabel(v,
        fallback: AudioStreamQualityPreference.high.label);
    await _settingsRepo.putSettingStr(SettingKeys.strmQualityMobile, n);
    emit(state.copyWith(strmQualityMobile: n));
  }

  Future<void> setReplayGainMode(String v) async {
    final normalized = const [
      ReplayGainValues.off,
      ReplayGainValues.track,
      ReplayGainValues.album,
    ].contains(v.trim().toLowerCase())
        ? v.trim().toLowerCase()
        : ReplayGainValues.off;
    await _settingsRepo.putSettingStr(SettingKeys.replayGainMode, normalized);
    emit(state.copyWith(replayGainMode: normalized));
  }

  Future<void> setReplayGainFallback(String v) {
    final trimmed = v.trim().toLowerCase();
    final normalized = const [
      ReplayGainFallbackValues.off,
      ReplayGainFallbackValues.balanced,
      ReplayGainFallbackValues.quiet,
    ].contains(trimmed)
        ? trimmed
        : ReplayGainFallbackValues.off;
    final seq = ++_replayGainFallbackSeq;
    final prev = _replayGainFallbackWrite;
    final completer = Completer<void>();

    _replayGainFallbackWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _replayGainFallbackSeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingStr(
          SettingKeys.replayGainFallback,
          normalized,
        );
        if (seq == _replayGainFallbackSeq && !isClosed) {
          emit(state.copyWith(replayGainFallback: normalized));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _replayGainFallbackSeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setAndroidAudioOutput(String v) async {
    final normalized =
        v.trim().toLowerCase() == AndroidAudioOutputValues.openSles
            ? AndroidAudioOutputValues.openSles
            : AndroidAudioOutputValues.audioTrack;
    await _settingsRepo.putSettingStr(
      SettingKeys.androidAudioOutput,
      normalized,
    );
    emit(state.copyWith(androidAudioOutput: normalized));
  }

  Future<void> setUsbBitPerfect(bool v) {
    final seq = ++_usbBitPerfectSeq;
    final prev = _usbBitPerfectWrite;
    final completer = Completer<void>();

    _usbBitPerfectWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _usbBitPerfectSeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingBool(SettingKeys.usbBitPerfect, v);
        if (seq == _usbBitPerfectSeq && !isClosed) {
          emit(state.copyWith(usbBitPerfect: v));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _usbBitPerfectSeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setAutoGapless(bool v) {
    final seq = ++_autoGaplessSeq;
    final prev = _autoGaplessWrite;
    final completer = Completer<void>();

    _autoGaplessWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _autoGaplessSeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingBool(SettingKeys.autoGapless, v);
        if (seq == _autoGaplessSeq && !isClosed) {
          emit(state.copyWith(autoGapless: v));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _autoGaplessSeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setResamplerQuality(String v) {
    final trimmed = v.trim().toLowerCase();
    final normalized = const [
      ResamplerQualityValues.standard,
      ResamplerQualityValues.high,
      ResamplerQualityValues.soxr,
    ].contains(trimmed)
        ? trimmed
        : ResamplerQualityValues.standard;
    final seq = ++_resamplerQualitySeq;
    final prev = _resamplerQualityWrite;
    final completer = Completer<void>();

    _resamplerQualityWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _resamplerQualitySeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingStr(
          SettingKeys.resamplerQuality,
          normalized,
        );
        if (seq == _resamplerQualitySeq && !isClosed) {
          emit(state.copyWith(resamplerQuality: normalized));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _resamplerQualitySeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setDesktopAudioExclusive(bool v) {
    final seq = ++_desktopAudioExclusiveSeq;
    final prev = _desktopAudioExclusiveWrite;
    final completer = Completer<void>();

    _desktopAudioExclusiveWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _desktopAudioExclusiveSeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingBool(
          SettingKeys.desktopAudioExclusive,
          v,
        );
        if (seq == _desktopAudioExclusiveSeq && !isClosed) {
          emit(state.copyWith(desktopAudioExclusive: v));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _desktopAudioExclusiveSeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setPreferHighestBitrateWifi(bool v) {
    final seq = ++_preferHighestBitrateWifiSeq;
    final prev = _preferHighestBitrateWifiWrite;
    final completer = Completer<void>();

    _preferHighestBitrateWifiWrite = prev.catchError((_) {}).then((_) async {
      if (seq != _preferHighestBitrateWifiSeq || isClosed) {
        completer.complete();
        return;
      }
      try {
        await _settingsRepo.putSettingBool(
          SettingKeys.preferHighestBitrateWifi,
          v,
        );
        if (seq == _preferHighestBitrateWifiSeq && !isClosed) {
          emit(state.copyWith(preferHighestBitrateWifi: v));
        }
        completer.complete();
      } catch (e, st) {
        if (seq == _preferHighestBitrateWifiSeq && !isClosed) {
          completer.completeError(e, st);
        } else {
          completer.complete();
        }
      }
    });

    return completer.future;
  }

  Future<void> setAutoDownloadLiked(bool v) async {
    await _settingsRepo.putSettingBool(SettingKeys.autoDownloadLiked, v);
    emit(state.copyWith(autoDownloadLiked: v));
  }

  Future<void> setAutoDownloadWifiOnly(bool v) async {
    await _settingsRepo.putSettingBool(SettingKeys.autoDownloadWifiOnly, v);
    emit(state.copyWith(autoDownloadWifiOnly: v));
  }

  Future<void> setAutoBackup(bool v) async {
    await _settingsRepo.putSettingBool(SettingKeys.autoBackup, v);
    emit(state.copyWith(autoBackup: v));
    if (v) await _autoBackupWithGate();
  }

  void setHistoryClearTime(String v) {
    _settingsRepo.putSettingStr(SettingKeys.historyClearTime, v);
    emit(state.copyWith(historyClearTime: v));
  }

  void setCrossfadeDuration(int seconds) {
    _settingsRepo.putSettingStr(
        SettingKeys.crossfadeDuration, seconds.toString());
    emit(state.copyWith(crossfadeDuration: seconds));
  }

  void setEqEnabled(bool v) {
    _settingsRepo.putSettingBool(SettingKeys.eqEnabled, v);
    emit(state.copyWith(eqEnabled: v));
  }

  void setEqBandGains(List<double> gains) {
    _settingsRepo.putSettingStr(SettingKeys.eqBandGains, jsonEncode(gains));
    emit(state.copyWith(eqBandGains: gains));
  }

  void setEqPreset(String preset) {
    _settingsRepo.putSettingStr(SettingKeys.eqPreset, preset);
    emit(state.copyWith(eqPreset: preset));
  }

  void setEqSource(String source) {
    final normalized = source == EqSourceValues.device
        ? EqSourceValues.device
        : EqSourceValues.builtin;
    _settingsRepo.putSettingStr(SettingKeys.eqSource, normalized);
    emit(state.copyWith(eqSource: normalized));
  }

  void setHomePluginId(String id) {
    _settingsRepo.putSettingStr(SettingKeys.homePluginId, id);
    emit(state.copyWith(homePluginId: id));
  }

  void setSearchPluginId(String id) {
    _settingsRepo.putSettingStr(SettingKeys.searchPluginId, id);
    emit(state.copyWith(searchPluginId: id));
  }

  void setResolverPriority(List<String> p) {
    _settingsRepo.putSettingStr(SettingKeys.resolverPriority, jsonEncode(p));
    emit(state.copyWith(resolverPriority: p));
  }

  void setLyricsPriority(List<String> p) {
    _settingsRepo.putSettingStr(SettingKeys.lyricsPriority, jsonEncode(p));
    emit(state.copyWith(lyricsPriority: p));
  }

  void setSuggestionPluginId(String id) {
    _settingsRepo.putSettingStr(SettingKeys.suggestionPluginId, id);
    emit(state.copyWith(suggestionPluginId: id));
  }

  Future<void> resetDownPath() async {
    final path = ((await getDownloadsDirectory()) ??
            (await getApplicationDocumentsDirectory()))
        .path;
    await setDownPath(path);
  }

  Future<void> putSettingStr(String key, String value) async =>
      _settingsRepo.putSettingStr(key, value);
}
