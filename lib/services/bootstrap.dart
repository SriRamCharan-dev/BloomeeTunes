import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/liquid_surface.dart';
import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/plugin_bootstrap_service.dart';
import 'package:Bloomee/services/onboarding_service.dart';
import 'package:Bloomee/src/rust/frb_generated.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:path_provider/path_provider.dart';

/// Application bootstrap — run once before [runApp].
///
/// Responsibilities:
/// - Initialize platform path constants.
/// - Open the Isar database via [DBProvider].
/// - Schedule periodic DB maintenance tasks.
/// - Wire the [ServiceLocator] and initialize the plugin system.
Future<void> bootstrapApp({void Function(String)? onStage}) async {
  onStage?.call("Loading native libraries");
  // Initialize flutter_rust_bridge before any Rust API call.
  await RustLib.init();

  final String appDocPath = (await getApplicationDocumentsDirectory()).path;
  final String appSuppPath = (await getApplicationSupportDirectory()).path;

  // Open DB and schedule maintenance.
  onStage?.call("Opening database");
  await DBProvider.init(
      appSupportPath: appSuppPath, appDocumentsPath: appDocPath);

  // DI wiring (registers singletons).
  onStage?.call("Preparing music library");
  await ServiceLocator.setup();
  await DBProvider.scheduleMaintenance(
      runMaintenance: ServiceLocator.backupRepository.runMaintenance);
  try {
    await ServiceLocator.backupRepository.cleanInterruptedWork();
  } catch (error) {
    log('Backup staging cleanup skipped', error: error, name: 'Bootstrap');
  }

  // Ensure hosted repositories are persisted in settings (idempotent).
  // Missing URLs are added, existing ones are left untouched.
  try {
    await PluginBootstrapService.ensureHostedRepositoriesPresent(
      repositoryService: ServiceLocator.pluginRepositoryService,
    );
  } catch (e) {
    log('Hosted repository reconciliation skipped',
        error: e, name: 'Bootstrap');
  }

  // Initialize plugin system:
  //   Creates Rust PluginManager → connects event bus →
  //   preloads storage from Isar → starts storage event handler.
  try {
    onStage?.call("Starting music providers");
    await ServiceLocator.initializePluginSystem();
    log('Plugin system initialized successfully', name: 'Bootstrap');
  } catch (e, stack) {
    // Plugin system failure is non-fatal — the app can still run
    // with degraded functionality (no plugin content).
    log('Plugin system initialization failed (non-fatal)',
        error: e, stackTrace: stack, name: 'Bootstrap');
  }

  onStage?.call("Loading preferences");
  // Auto-scan local music folders if enabled (fire-and-forget).
  try {
    final settingsDao = SettingsDAO(DBProvider.db);
    final autoScan =
        await settingsDao.getSettingBool(SettingKeys.localMusicAutoScan) ??
            true;
    if (autoScan) {
      unawaited(LocalMusicService.create().scanAndPersist());
    }
  } catch (e) {
    log('Local music auto-scan skipped', error: e, name: 'Bootstrap');
  }

  // Pre-load the plugin-bootstrap done-flag so that _MyAppState can check
  // it synchronously in initState() without an async call.
  try {
    final settingsDao = SettingsDAO(DBProvider.db);
    LiquidSurface.reduceTransparency.value =
        await settingsDao.getSettingBool(LiquidSurface.preferenceKey) ?? false;
    AfterglowPrefs.liquidQueueAnimations.value =
        await settingsDao.getSettingBool(AfterglowPrefs.liquidQueueKey) ?? true;
    await OnboardingService.checkAndCacheDone(settingsDao);
    await PluginBootstrapService.checkAndCacheDone(settingsDao);
  } catch (e) {
    log('Could not load bootstrap flag (will re-run bootstrap)',
        error: e, name: 'Bootstrap');
  }
}
