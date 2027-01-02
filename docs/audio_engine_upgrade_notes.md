# Audio Engine & Adaptive Streaming Upgrade Notes

Assessment of BloomeeTunes' current Android audio stack and concrete prerequisites for upgrading beyond the bundled `media_kit_libs_android_audio` binary or adding an optional Media3/ExoPlayer backend, plus summary notes through Phase 6. **No prebuilt native binaries were added to `android/app/src/main/jniLibs/` in Phases 3–6.**

## 1. Current Audio Stack Snapshot

- **Pub dependencies (`pubspec.yaml` / `pubspec.lock`):**
  - `audio_service: ^0.18.19` (resolved `0.18.19`)
  - `audio_session: ^0.2.4` (resolved `0.2.4`) — configured with `AndroidAudioUsage.media` and `AndroidAudioContentType.music`
  - `media_kit: ^1.2.6` (resolved `1.2.6`)
  - `media_kit_libs_audio: ^1.0.7` (resolved `1.0.7`)
  - `media_kit_libs_android_audio: 1.3.8` (transitive via `media_kit_libs_audio`)
  - `connectivity_plus: ^7.0.0` (resolved `7.0.0`)
  - No `just_audio` or AndroidX Media3 dependency is currently present.
- **Bundled Android `libmpv` artifact (`media_kit_libs_android_audio 1.3.8`):**
  - `android/build.gradle` targets `compileSdkVersion 36`, `minSdkVersion 16`, AGP classpath `8.13.0`.
  - Downloads `libmpv-android-audio-build` `v1.1.8` jar archives with MD5 verification; package changelog notes `1.3.8` adds AGP 8.13.0 and 16 KB page-size support, and `1.3.0` adds DASH support with statically linked FFmpeg.
  - Note: Existing repo comments (`lib/services/player/player_engine.dart`, `lib/services/player/eq_dynamics.dart`) document the bundled build as `libmpv 0.35.1` without `aaudio` and with `alimiter`, FFmpeg `volume`, and `aresample` stripped (requiring `format=format=floatp` plus `softvol` preamp compensation on Android).
  - **`libsoxr` offline verification caveat:** Zero prebuilt `libmpv.so`, `libmpv-2.dll`, or `default-*.jar` binaries exist on disk in the offline build environment, and outbound DNS to `github.com` is blocked offline. Therefore, `libsoxr` presence in upstream `libmpv-android-audio-build` `v1.1.8` is **unverified locally** (do not treat it as binary-confirmed absent or present). BloomeeTunes never forces `resampler=soxr` on Android.
- **Audio output default:**
  - `media_kit 1.2.6` defaults `'ao'` to `'opensles'` when `AndroidHelper.isPhysicalDevice || AndroidHelper.APILevel > 25`.
  - BloomeeTunes overrides `'ao'` to `'audiotrack,opensles'` by default (`PlayerEngine` / `AndroidAudioOutput.audioTrack`), falling back to OpenSL ES when needed.
- **Android app packaging (`android/app/build.gradle.kts`):**
  - `compileSdk = flutter.compileSdkVersion` (`36`), `targetSdk = flutter.targetSdkVersion` (`36`), `minSdk = flutter.minSdkVersion` (`24`), `ndkVersion = flutter.ndkVersion` (`28.2.13676358`).
  - ABI split restricted to `arm64-v8a` (`isUniversalApk = false`), `packagingOptions.jniLibs.useLegacyPackaging = true`.
  - `android/app/src/main/jniLibs/` does not exist in this repository.

## 2. Android 14+ Bit-Perfect USB Mixer & Phase 6 Safety

Phase 3 (`c56dd5f`) introduced an opt-in Android 14+ (API 34) USB DAC request using `AudioManager.getSupportedMixerAttributes` / `setPreferredMixerAttributes` / `clearPreferredMixerAttributes` with `AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT` on `TYPE_USB_DEVICE` and `TYPE_USB_HEADSET` sinks. Phase 6 hardens that path:

- **Permission:** Requires the install-time `normal` permission `android.permission.MODIFY_AUDIO_SETTINGS`, added to `android/app/src/main/AndroidManifest.xml` in Phase 3.
- **HAL support is optional:** Devices require an AIDL Audio HAL exposing `AUDIO_OUTPUT_FLAG_BIT_PERFECT` on dynamic USB mix ports. OEM HALs that omit it return an empty list or fail gracefully (`supported: false`, `reason: "hal_unsupported"`).
- **Native sample-rate fallback (`MIXER_BEHAVIOR_DEFAULT`):** When zero `MIXER_BEHAVIOR_BIT_PERFECT` candidates exist and `MIXER_BEHAVIOR_DEFAULT` candidates match the requested native rate (e.g., 44.1 kHz to avoid 44.1 -> 48 kHz resampling), `UsbBitPerfectApi34` selects the best `MIXER_BEHAVIOR_DEFAULT` candidate and exposes `mixerMode: "native_rate"`, `nativeRateSupported: true`, and `sampleRate`. **Safety invariant:** `active` and `supported` stay `false` (and Dart `isEngaged` stays `false`) on `MIXER_BEHAVIOR_DEFAULT`, so EQ, ReplayGain, crossfade, and preloading are **never** bypassed.
- **Full-volume safety warning:** `UsbBitPerfectControls` warns in both its subtitle and a visible banner when `enabled || isEngaged` that bit-perfect mode hands volume control to the USB DAC — DACs without hardware volume control may play at full volume.
- **Android Auto / Car Mode guard:** `UiModeManager.currentModeType == Configuration.UI_MODE_TYPE_CAR` blocks and clears preferred mixer attributes (`isCarMode: true`, `reason: "car_mode_blocked"`, `active: false`, `mixerMode: "none"` unless an OS `SecurityException` prevented clearing).
- **MediaTek (`google/oboe#2198`) mitigation:** Inspects `Build.HARDWARE`, `Build.MANUFACTURER`, and API-31-guarded `Build.SOC_MODEL` against `mediatek|mtk|\bmt\d{4}` (case-insensitive) to surface `mediaTekCaution`. Debounces rapid `setPreferredMixerAttributes` requests (`>= 600 ms` via `SystemClock.elapsedRealtime()`) without swallowing urgent disconnect/disable/car-mode clears, and coalesces `onAudioDevicesAdded`/`Removed` `usbBitPerfectChanged` notifications (`300 ms`), canceling pending callbacks in `cleanupAudioCallbacks()`.
- **Multi-DAC & Phase 3 follow-ups:** Clears tracked device IDs in `setUsbBitPerfect(false)` only when `clearPreferred` succeeds or the device is gone; clears any previously tracked *different* USB DAC when switching devices; removes redundant `changedAttrs == null` check (`@NonNull` in `android-34/android.jar`); surfaces both active rate and permission failure when `isEngaged && reason == 'permission_denied'`; and strips unterminated OSC escape sequences in `AudioRouteInfo` sanitization.
- **Strict format matching & current `libmpv` limitation:** AudioFlinger routes playback through the bit-perfect mix port **only** when the app's `AudioTrack` encoding, channel mask, and sample rate match `AudioMixerAttributes.format`. Because `libmpv`'s `ao_audiotrack` backend does not expose its internal `AudioTrack` creation format to Dart or Kotlin, BloomeeTunes frames the toggle honestly as a *request* and bypasses DSP **only** when Android reports `MIXER_BEHAVIOR_BIT_PERFECT` active.

## 3. Phases 4–5 Audio Upgrades Summary

- **Phase 4 (`5ee79f3`) — DSP Continuity & Output Precision:**
  - **Auto-Gapless (`SettingKeys.autoGapless`, default `false`):** Suppresses crossfade overlap between consecutive same-album tracks when shuffle is off (guarding both `canStartCrossfade` and `_doPlay`) and sets `gapless-audio='yes'` safely inside `try/catch` (dual-deck `_playerA`/`_playerB` transitions still rely on `activatePreloaded` rather than a single-deck seamless decode pipeline).
  - **Resampling quality (`SettingKeys.resamplerQuality`, default `'standard'`):** `high` tunes native `libswresample` (`audio-resample-filter-size=32`, `audio-resample-cutoff=0.95`); `soxr` is Windows/Linux opt-in only (`audio-swresample-o=resampler=soxr,precision=20`, with fallback to `high` if unavailable) and is never emitted on Android.
  - **Desktop exclusive mode (`SettingKeys.desktopAudioExclusive`, default `false`):** Windows/Linux opt-in `audio-exclusive=yes` on the active deck (standby forced `'no'`, preloading/crossfade suppressed while active, error fallback to `'no'`, HDMI `reset()` restore fix).
- **Phase 5 (`fe3d282`) — Cellular Efficiency & Cross-Plugin Wi-Fi Routing:**
  - **Cellular preload deferral (`CellularPreloadPolicy`):** Defers standby-player `_preResolveNextTrack()` on metered cellular data until remaining `<= max(crossfadeDuration + 25s, 25s)` (or `>= 50%` on short tracks), while keeping Wi-Fi/ethernet and local/offline next tracks eager.
  - **Adaptive mobile quality step-down (`AdaptiveMobileQualityController`) & HTTP `401` fix:** Ephemeral in-memory ladder (never persisted to `SettingsDAO`) stepping down after `2` consecutive online cellular recoveries and up after `3` healthy plays, resetting on Wi-Fi or manual refresh; `player_error_handler.dart` now classifies `'401'` / `'unauthorized'` as `PlayerErrorType.sourceExpired`.
  - **Opt-in Wi-Fi cross-plugin bitrate routing (`SettingKeys.preferHighestBitrateWifi`, default `false`):** Playback-time only across already-installed content-resolver plugins (never mutates queue/playlists/lyrics) using the existing Rust matcher (`scoreTracks` + `isStrongMatch`, `confidence >= 0.90`, `|durationDiff| <= 3000 ms`, capped at 2 alternate plugins with bounded timeouts and a 64-entry / 30 min LRU cache).
  - **Non-blocking Phase 5 follow-up (`M1`):** Reviewer `teamwork_preview_reviewer_p5_3` noted that offline/local tracks (`isOffline.value == true`) can currently credit healthy mobile playback toward adaptive step-up in `BloomeeMusicPlayer` (tracked for a future small polish patch alongside low-priority `L1–L4` notes).

## 4. Bluetooth A2DP API 34–36 Honesty

`javap` inspection of `android.bluetooth.BluetoothA2dp` in `android-{34,35,36}/android.jar` confirms:

- **API 34** exposes only `getConnectedDevices()`, `getDevicesMatchingConnectionStates(int[])`, `getConnectionState(BluetoothDevice)`, and `isA2dpPlaying(BluetoothDevice)`.
- **API 35 and 36** add only `getSupportedCodecTypes()` (supported types, not the actively negotiated codec or per-device HD Audio toggle state).
- Neither `getCodecStatus()` nor `isOptionalCodecsEnabled()` is available in the public SDK stubs on API 34–36 (they are hidden/`@SystemApi`).

Accordingly, BloomeeTunes never fabricates negotiated Bluetooth codec names or HD Audio toggle states; it reports only the honest route (`bluetooth` + sanitized product name), displays a generic lossy re-encode note, and provides the `openBluetooth` shortcut to Android Bluetooth settings.

## 5. Non-Runtime `assets/` Bloat Audit (Report Only — Zero Deletions)

Total `assets/` size: **30,775,806 B (29.35 MiB)** across **2,101 git-tracked files**. `pubspec.yaml` enumerates only 4 icon PNGs, `assets/tray/`, and 21 font assets, so none of the unbundled non-runtime files below are packaged into the APK.

| Path | Bytes | MiB | Bundled in `pubspec.yaml`? | Referenced in Code / Docs? | Verdict |
| --- | ---: | ---: | --- | --- | --- |
| `assets/fonts/fontawesome-free-6.4.0-desktop/metadata/` (8 files) | 10,479,536 | 9.99 | No | No | Repo-only cleanup candidate |
| `assets/fonts/fontawesome-free-6.4.0-desktop/svgs/` (2,020 files) | 1,900,216 | 1.81 | No | No | Repo-only cleanup candidate (keep `otfs/` + `LICENSE.txt`) |
| *Subtotal: FA `metadata/` + `svgs/`* | *12,379,752* | *11.81* | *No* | *No* | *Safe repo-size candidate (zero deletions made)* |
| `assets/docs/` (10 files) | 9,626,069 | 9.18 | No | **Yes** — all 10 embedded in `README.md` | Keep unless re-hosted and `README.md` updated |
| `assets/fonts/SegoeFluentIcons/Segoe Fluent Icons.ttf` | 408,752 | 0.39 | No | No | Report only (repo-only; `EULA.txt` 612 B excluded) |
| Extra unbundled font weights (25 files excl. `OFL.txt`) | 1,937,876 | 1.85 | No | No | Report only (repo-only; keep `OFL.txt` licenses) |
| 4 unused `assets/icons/*.png` legacy logo variants | 288,913 | 0.28 | No | No | Report only (repo-only) |
| *Subtotal: `SegoeFluentIcons` + extra fonts (excl. licenses) + 4 PNGs* | *2,635,541* | *2.51* | *No* | *No* | *Report only (zero deletions made)* |
| `assets/fonts/Fjalla/FjallaOne-Regular.ttf` | 34,744 | 0.03 | **Yes** (`pubspec.yaml:179-181`) | No (0 hits in `lib/`) | Tiny bundled font; defer (`pubspec.yaml` edit required) |

*Note:* Earlier audit text cited `19.17 MiB` = FA `metadata/` (`10,479,536 B`) + `assets/docs/` (`9,626,069 B`) = `20,105,605 B`, overlooking that all 10 `assets/docs/` files are embedded in `README.md` and omitting FA `svgs/` (`1.81 MiB`). No `assets/` files were deleted in Phases 1–6.

## 6. Explicitly Out of Scope

The following items are intentionally **not** implemented in BloomeeTunes:

- YouTube **SABR** protocol bypass
- **PO Token** forging
- Silent or user **cookie storage**
- Proprietary **DES-ECB** URL decryption / key extraction
- Any **DRM** bypass

## 7. Upgrade Path A — Newer `libmpv` Build (`ao/aaudio`, HTTP/2+, DSP Filters)

Upstream `mpv` releases introduce capabilities missing from the documented `0.35.1` baseline:

- **`mpv 0.41.0`:** Adds a native, JNI-free `ao/aaudio` audio output backend for Android, offering lower latency and cleaner format handling than legacy OpenSL ES.
- **`mpv 0.42.0`:** Adds `stream_curl` (HTTP/2, HTTP/3, and connection reuse for lower streaming setup overhead), exposes HLS/MPEG-TS variants as editions, and supports DSD-over-PCM passthrough (`--audio-spdif=dsd`).

### Prerequisites before adopting a custom `libmpv` build

1. **Reproducible build pipeline:** Build from pinned upstream `mpv` + FFmpeg + `libsoxr` source tags in CI (never drop opaque third-party `.so` files into `android/app/src/main/jniLibs/`).
2. **Integrity pinning:** Publish and verify SHA-256 checksums for every downloaded or generated artifact (stronger than MD5).
3. **16 KB page-size ELF alignment:** Confirm every shared library passes 16 KB segment alignment checks required for Android 15+/targetSdk 36 devices.
4. **Filter & resampler audit:** Explicitly include `libsoxr`, `alimiter`, `volume`, and `aresample` so Android can match desktop EQ headroom and limiter parity without falling back to `softvol`.
5. **License compliance:** Complete an LGPL/GPL audit of the linked FFmpeg and `mpv` build flags prior to distributing binaries.
6. **`media_kit 1.2.6` ABI/JNI compatibility:** Verify `libmpv` client API symbol compatibility (and `media_kit`'s native loader) across `arm64-v8a` before replacing `media_kit_libs_android_audio`.

## 8. Upgrade Path B — Optional Android Media3 / ExoPlayer Backend

Adding an optional Android-only Media3/ExoPlayer engine behind a player abstraction is an alternative for specific streaming and USB DAC goals:

| Dimension | Staying on `libmpv` (upgraded) | Optional Media3 / ExoPlayer backend |
| --- | --- | --- |
| **DASH / HLS ABR** | Manual profile selection (`stream_quality_selector.dart`) + adaptive demuxer buffers; `mpv 0.42.0` improves HLS/HTTP transport | Native adaptive bitrate switching with bandwidth estimation |
| **USB DAC format matching** | `ao_audiotrack` hides internal `AudioTrack` format from Kotlin/Dart | Direct `AudioTrack` / `AudioSink` control enables per-track `AudioFormat` matching for `MIXER_BEHAVIOR_BIT_PERFECT` |
| **Cross-platform parity** | Single engine across Android, Linux, Windows | Dual-engine maintenance (Android vs desktop) |
| **DSP / EQ / HRTF** | Full FFmpeg filter graph parity once rebuilt with `alimiter`/`aresample`/`soxr` | Separate Android audio processor implementation required for 10-band EQ / ReplayGain / spatial DSP |
| **Plugin headers & transitions** | Already integrated with `PlayerEngine` dual-deck crossfade, preload, and watchdog | Requires porting HTTP header injection, gapless/crossfade orchestration, error recovery, and watchdog invariants |

Recommendation: evaluate **Upgrade Path A** (reproducible newer `libmpv` with `ao/aaudio`, `soxr`, `alimiter`) first because it preserves single-engine parity across platforms. Consider **Path B** only if dynamic DASH/HLS ABR or guaranteed per-track `AudioFormat` matching for USB DACs becomes a strict requirement.

## 9. Verification Checklist for Future Native Upgrades

Before merging any native audio library upgrade or Media3 integration:

1. **Physical USB DAC verification (Android 14+):** Confirm `dumpsys media.audio_flinger` shows the USB mix port behavior (`BIT_PERFECT` or `DEFAULT` native-rate fallback) and actual sample rate/bit depth with a compatible DAC; verify rotation preserves active playback; verify MediaTek devices with MTK Hi-Fi (`oboe#2198`) and Android Auto / Car Mode (`UI_MODE_TYPE_CAR`).
2. **Pre-API-34 regression test:** Boot on Android 13 or lower (and API 24–30 for `Build.SOC_MODEL` API 31 guard) to verify zero `NoClassDefFoundError` / `NoSuchFieldError` / class-verification failures.
3. **16 KB alignment & binary hygiene:** Inspect packaged `arm64-v8a` `.so` files with `readelf -lW` / `llvm-readelf` for `0x4000` (16 KB) `LOAD` alignment.
4. **Native signal test:** Run the `MPV_TEST_LIBRARY` signal-path test suite to verify EQ, limiter/preamp, resampler (`libswresample` / `soxr`), and ReplayGain behavior against the real upgraded `libmpv`.
5. **Audio route regressions:** Verify Bluetooth (A2DP/BLE — never fabricate codecs omitted by Android public APIs), wired 3.5 mm, USB non-bit-perfect HALs, and built-in speaker routes.

## 10. Related Documentation Note

- `docs/spatial-audio.md` line 3 was updated in Phase 4 (`5ee79f3`) to reflect Phase 1's `High` lossy-first ordering (`High -> Medium -> Low -> Lossless`).
