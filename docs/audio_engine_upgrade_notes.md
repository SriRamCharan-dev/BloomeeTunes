# Audio Engine & Adaptive Streaming Upgrade Notes

Assessment of BloomeeTunes' current Android audio stack and concrete prerequisites for upgrading beyond the bundled `media_kit_libs_android_audio` binary or adding an optional Media3/ExoPlayer backend. **No prebuilt native binaries were added to `android/app/src/main/jniLibs/` in Phase 3.**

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
  - The remote `v1.1.8` jar binary was not downloaded or disassembled during this Phase 3 audit; the `0.35.1` figure is cited from those repo comments.
- **Audio output default:**
  - `media_kit 1.2.6` defaults `'ao'` to `'opensles'` when `AndroidHelper.isPhysicalDevice || AndroidHelper.APILevel > 25`.
  - BloomeeTunes overrides `'ao'` to `'audiotrack,opensles'` by default (`PlayerEngine` / `AndroidAudioOutput.audioTrack`), falling back to OpenSL ES when needed.
- **Android app packaging (`android/app/build.gradle.kts`):**
  - `compileSdk = flutter.compileSdkVersion` (`36`), `targetSdk = flutter.targetSdkVersion` (`36`), `minSdk = flutter.minSdkVersion` (`24`), `ndkVersion = flutter.ndkVersion` (`28.2.13676358`).
  - ABI split restricted to `arm64-v8a` (`isUniversalApk = false`), `packagingOptions.jniLibs.useLegacyPackaging = true`.
  - `android/app/src/main/jniLibs/` does not exist in this repository.

## 2. Android 14+ Bit-Perfect USB Mixer Caveat

Phase 3 adds an opt-in Android 14+ (API 34) USB DAC request using `AudioManager.getSupportedMixerAttributes` / `setPreferredMixerAttributes` / `clearPreferredMixerAttributes` with `AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT` on `TYPE_USB_DEVICE` and `TYPE_USB_HEADSET` sinks:

- **Permission:** Requires the install-time `normal` permission `android.permission.MODIFY_AUDIO_SETTINGS`, added to `android/app/src/main/AndroidManifest.xml` in Phase 3.
- **HAL support is optional:** Devices require an AIDL Audio HAL exposing `AUDIO_OUTPUT_FLAG_BIT_PERFECT` on dynamic USB mix ports. OEM HALs that omit it return an empty list or fail gracefully (`supported: false`, `reason: "hal_unsupported"`).
- **Strict format matching:** Per Android documentation, AudioFlinger routes playback through the bit-perfect mix port **only** when the app's `AudioTrack` encoding, channel mask, and sample rate match the `AudioMixerAttributes.format` passed to `setPreferredMixerAttributes`.
- **Current `libmpv` limitation:** `libmpv`'s `ao_audiotrack` backend does not expose its internal `AudioTrack` creation format to Dart or Kotlin, so BloomeeTunes frames the toggle honestly as a *request* to Android's USB mixer and bypasses in-app EQ, ReplayGain, crossfade, and preloading **only** when Android reports `MIXER_BEHAVIOR_BIT_PERFECT` active on the connected USB output device. It does not guarantee end-to-end bit-perfect delivery across every sample rate or track.

## 3. Upgrade Path A — Newer `libmpv` Build (`ao/aaudio`, HTTP/2+, DSP Filters)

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

## 4. Upgrade Path B — Optional Android Media3 / ExoPlayer Backend

Adding an optional Android-only Media3/ExoPlayer engine behind a player abstraction is an alternative for specific streaming and USB DAC goals:

| Dimension | Staying on `libmpv` (upgraded) | Optional Media3 / ExoPlayer backend |
| --- | --- | --- |
| **DASH / HLS ABR** | Manual profile selection (`stream_quality_selector.dart`) + adaptive demuxer buffers; `mpv 0.42.0` improves HLS/HTTP transport | Native adaptive bitrate switching with bandwidth estimation |
| **USB DAC format matching** | `ao_audiotrack` hides internal `AudioTrack` format from Kotlin/Dart | Direct `AudioTrack` / `AudioSink` control enables per-track `AudioFormat` matching for `MIXER_BEHAVIOR_BIT_PERFECT` |
| **Cross-platform parity** | Single engine across Android, Linux, Windows | Dual-engine maintenance (Android vs desktop) |
| **DSP / EQ / HRTF** | Full FFmpeg filter graph parity once rebuilt with `alimiter`/`aresample`/`soxr` | Separate Android audio processor implementation required for 10-band EQ / ReplayGain / spatial DSP |
| **Plugin headers & transitions** | Already integrated with `PlayerEngine` dual-deck crossfade, preload, and watchdog | Requires porting HTTP header injection, gapless/crossfade orchestration, error recovery, and watchdog invariants |

Recommendation: evaluate **Upgrade Path A** (reproducible newer `libmpv` with `ao/aaudio`, `soxr`, `alimiter`) first because it preserves single-engine parity across platforms. Consider **Path B** only if dynamic DASH/HLS ABR or guaranteed per-track `AudioFormat` matching for USB DACs becomes a strict requirement.

## 5. Verification Checklist for Future Native Upgrades

Before merging any native audio library upgrade or Media3 integration:

1. **Physical USB DAC verification (Android 14+):** Confirm `dumpsys media.audio_flinger` shows the USB mix port behavior (`BIT_PERFECT`) and actual sample rate/bit depth with a compatible DAC, and verify rotation preserves active playback without prematurely clearing preferred mixer attributes.
2. **Pre-API-34 regression test:** Boot on Android 13 or lower (or API 24 emulator) to verify zero `NoClassDefFoundError` / class-verification failures from API 34+ types.
3. **16 KB alignment & binary hygiene:** Inspect packaged `arm64-v8a` `.so` files with `readelf -lW` / `llvm-readelf` for `0x4000` (16 KB) `LOAD` alignment.
4. **Native signal test:** Run the `MPV_TEST_LIBRARY` signal-path test suite to verify EQ, limiter/preamp, and ReplayGain behavior against the real upgraded `libmpv`.
5. **Audio route regressions:** Verify Bluetooth (A2DP/BLE — never fabricate codecs omitted by Android public APIs), wired 3.5 mm, USB non-bit-perfect HALs, and built-in speaker routes.

## 6. Related Documentation Note

- `docs/spatial-audio.md` line 3 still states `"High keeps its earlier lossless-first ordering."` That predates Phase 1 (`de6bed8`), which changed `High` to prefer lossy `Quality.high` before `Quality.lossless`. Update `docs/spatial-audio.md` separately when revising user-facing docs.
