import 'dart:convert';
import 'dart:developer';
import 'dart:io' show Platform;

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/player/buds_pro_3.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/player/spatial_audio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Profile selection persisted for OnePlus Buds Pro 3 auto-switching.
/// `'device'` disables the built-in 10-band EQ so earbuds/phone spatial audio
/// runs cleanly without double processing.
enum BudsAutoProfile {
  balanced('balanced', 'Balanced', BudsPro3.balanced),
  cinema('cinema', 'Cinema', BudsPro3.cinema),
  vocals('vocals', 'Vocals', BudsPro3.vocals),
  bass('bass', 'Deep bass', BudsPro3.bass),
  device('device', 'Device', null);

  const BudsAutoProfile(this.id, this.label, this.eqProfile);
  final String id;
  final String label;
  final BudsPro3? eqProfile;

  static BudsAutoProfile fromId(String? raw) {
    for (final p in values) {
      if (p.id == raw) return p;
    }
    return BudsAutoProfile.balanced;
  }
}

class _EqSnapshot {
  final bool enabled;
  final String source;
  final String preset;
  final List<double> gains;

  const _EqSnapshot({
    required this.enabled,
    required this.source,
    required this.preset,
    required this.gains,
  });

  String toJson() => jsonEncode({
        'enabled': enabled,
        'source': source,
        'preset': preset,
        'gains': gains,
      });

  static _EqSnapshot? fromJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final gains = (m['gains'] as List?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          List<double>.filled(10, 0.0);
      if (gains.length != 10) return null;
      return _EqSnapshot(
        enabled: m['enabled'] == true,
        source: (m['source'] as String?) ?? EqSourceValues.builtin,
        preset: (m['preset'] as String?) ?? 'Flat',
        gains: gains,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Watches Android audio output devices via `AudioManager` + `AudioDeviceCallback`
/// (zero runtime Bluetooth permission required) and automatically applies the
/// user's chosen OnePlus Buds Pro 3 preset on connect, restoring the previous EQ
/// state on disconnect.
class BudsAutoSwitchService {
  BudsAutoSwitchService._();
  static final BudsAutoSwitchService instance = BudsAutoSwitchService._();

  static const _channel = MethodChannel('ls.bloomee/buds');
  static const _enabledKey = 'buds.autoSwitch.enabled';
  static const _profileKey = 'buds.autoSwitch.profile';
  static const _snapshotKey = 'buds.autoSwitch.prevEq';

  final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  final ValueNotifier<BudsAutoProfile> profile =
      ValueNotifier<BudsAutoProfile>(BudsAutoProfile.balanced);
  final ValueNotifier<bool> connected = ValueNotifier<bool>(false);
  final ValueNotifier<String?> deviceName = ValueNotifier<String?>(null);

  bool _attached = false;
  bool _hasEvaluatedInitial = false;
  PlayerEngine? _engine;

  Future<void> attach(PlayerEngine engine) async {
    _engine = engine;
    if (_attached) return;
    _attached = true;

    try {
      final dao = SettingsDAO(DBProvider.db);
      enabled.value = await dao.getSettingBool(_enabledKey) ?? false;
      profile.value = BudsAutoProfile.fromId(
        await dao.getSettingStr(_profileKey),
      );
    } catch (_) {}

    if (kIsWeb || !Platform.isAndroid) return;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') {
        final map = (call.arguments as Map?)?.cast<String, Object?>();
        await _handleStatus(
          isConnected: map?['connected'] == true,
          name: map?['name'] as String?,
        );
      }
    });

    await refresh();
  }

  Future<void> refresh() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('connected');
      await _handleStatus(
        isConnected: res?['connected'] == true,
        name: res?['name'] as String?,
      );
    } on MissingPluginException {
      // Safe no-op on platforms/tests without native channel.
    } on PlatformException {
      // Ignore transient audio service query errors.
    }
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      await SettingsDAO(DBProvider.db).putSettingBool(_enabledKey, value);
    } catch (_) {}
    if (value && connected.value) {
      await _applyProfile(profile.value, savePrevious: true, notify: true);
    } else if (!value && connected.value) {
      await _restorePrevious(notify: false);
    }
  }

  Future<void> setProfile(BudsAutoProfile value) async {
    profile.value = value;
    try {
      await SettingsDAO(DBProvider.db).putSettingStr(_profileKey, value.id);
    } catch (_) {}
    if (enabled.value && connected.value) {
      await _applyProfile(value, savePrevious: false, notify: true);
    }
  }

  Future<void> _handleStatus({
    required bool isConnected,
    required String? name,
  }) async {
    final prev = connected.value;
    connected.value = isConnected;
    deviceName.value = isConnected ? name : null;

    if (!_hasEvaluatedInitial) {
      _hasEvaluatedInitial = true;
      if (isConnected && enabled.value) {
        await _applyProfile(profile.value, savePrevious: true, notify: false);
      }
      return;
    }

    if (!enabled.value || prev == isConnected) return;

    if (isConnected) {
      await _applyProfile(profile.value, savePrevious: true, notify: true);
    } else {
      await _restorePrevious(notify: true);
    }
  }

  Future<void> _applyProfile(
    BudsAutoProfile selected, {
    required bool savePrevious,
    required bool notify,
  }) async {
    final engine = _engine;
    if (engine == null) return;
    try {
      final dao = SettingsDAO(DBProvider.db);
      if (savePrevious) {
        final existing = await dao.getSettingStr(_snapshotKey);
        if (existing == null || existing.isEmpty) {
          final currentGainsStr = await dao.getSettingStr(SettingKeys.eqBandGains);
          List<double> gains = List<double>.filled(10, 0.0);
          if (currentGainsStr != null) {
            try {
              final decoded = (jsonDecode(currentGainsStr) as List)
                  .map((e) => (e as num).toDouble())
                  .toList();
              if (decoded.length == 10) gains = decoded;
            } catch (_) {}
          }
          final snap = _EqSnapshot(
            enabled: await dao.getSettingBool(SettingKeys.eqEnabled) ??
                engine.equalizerEnabled,
            source: await dao.getSettingStr(SettingKeys.eqSource) ??
                EqSourceValues.builtin,
            preset: await dao.getSettingStr(SettingKeys.eqPreset) ?? 'Flat',
            gains: gains,
          );
          await dao.putSettingStr(_snapshotKey, snap.toJson());
        }
      }

      if (engine.spatialMode != SpatialMode.off) {
        await engine.setSpatialMode(SpatialMode.off, engine.headRadius);
      }

      final eq = selected.eqProfile;
      if (eq == null) {
        await dao.putSettingStr(SettingKeys.eqSource, EqSourceValues.device);
        await dao.putSettingBool(SettingKeys.eqEnabled, false);
        await engine.setEqualizerEnabled(false);
        if (notify) {
          SnackbarService.showMessage(
            'OnePlus Buds Pro 3 connected · Device processing',
          );
        }
      } else {
        await dao.putSettingStr(SettingKeys.eqSource, EqSourceValues.builtin);
        await dao.putSettingStr(SettingKeys.eqPreset, eq.preset);
        await dao.putSettingStr(SettingKeys.eqBandGains, jsonEncode(eq.gains));
        await dao.putSettingBool(SettingKeys.eqEnabled, true);
        await engine.setEqualizerBandGains(eq.gains, immediate: true);
        await engine.setEqualizerEnabled(true);
        if (notify) {
          SnackbarService.showMessage(
            'OnePlus Buds Pro 3 connected · ${eq.label}',
          );
        }
      }
      log('Applied Buds Pro 3 profile: ${selected.label}',
          name: 'BudsAutoSwitch');
    } catch (e) {
      log('Failed to apply Buds Pro 3 profile: $e', name: 'BudsAutoSwitch');
    }
  }

  Future<void> _restorePrevious({required bool notify}) async {
    final engine = _engine;
    if (engine == null) return;
    try {
      final dao = SettingsDAO(DBProvider.db);
      final raw = await dao.getSettingStr(_snapshotKey);
      final snap = _EqSnapshot.fromJson(raw);
      await dao.putSettingStr(_snapshotKey, '');
      if (snap == null) return;

      await dao.putSettingStr(SettingKeys.eqSource, snap.source);
      await dao.putSettingStr(SettingKeys.eqPreset, snap.preset);
      await dao.putSettingStr(SettingKeys.eqBandGains, jsonEncode(snap.gains));
      await dao.putSettingBool(SettingKeys.eqEnabled, snap.enabled);
      await engine.setEqualizerBandGains(snap.gains, immediate: true);
      await engine.setEqualizerEnabled(snap.enabled);
      if (notify) {
        SnackbarService.showMessage('Buds Pro 3 disconnected · EQ restored');
      }
    } catch (e) {
      log('Failed to restore previous EQ: $e', name: 'BudsAutoSwitch');
    }
  }
}
