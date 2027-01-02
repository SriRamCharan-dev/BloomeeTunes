# Playback quality and spatial audio

Open Player Settings and pick a streaming quality. A downloaded copy still wins over remote streams. The next online resolution uses the selected preference. High prefers lossy sources (`High -> Medium -> Low -> Lossless`, ranking Opus/Vorbis/AAC within each tier) so mobile and everyday listening avoid unnecessary lossless bandwidth. Lossless favors standard or unspecified resolution to avoid extra bandwidth. Hi-Res prefers the highest reported rate among lossless sources of 24 bits or higher above 48 kHz. Both fall back to the existing High order if needed. The preference cannot guarantee bit-perfect playback.

Check player output reads the format, rate and channels from mpv before OS or receiver processing. A float output or a high output rate alone does not establish the source bit depth. The new controls are in English.

## OnePlus Buds Pro 3

Open Player Settings > Equalizer > OnePlus Buds Pro 3. These are manual listening preferences, not lab calibration, manufacturer presets or automatic Bluetooth detection. They affect all outputs until you switch presets or disable the EQ. Selecting a curve replaces your previous EQ, so record any custom settings you want to keep.

- Balanced softens mid-bass and the top end for everyday listening.
- Cinema keeps dialogue and low-end impact while trimming the low mids. This is a stereo EQ curve.
- Vocals brings speech forward relative to bass and upper treble.
- Deep bass keeps sub-bass intact and lowers surrounding bands.

All four use the existing editable ten-band EQ and apply cuts only. Start with the earbuds' EQ neutral and other effects off. Tap Flat to reset the curve.

For spatial listening choose Device processing. This disables the built-in EQ and app spatial modes while retaining the current curve. Start a new track after routing changes. Use the Bluetooth settings shortcut on Android and select the earbuds. Enable the Buds' spatial audio and head tracking through Earbuds Functions or HeyMelody, or select Dolby Atmos on a compatible phone instead. Avoid running two spatial renderers at once. Earbud-side processing can work even if the Android spatializer status says unavailable. The app does not turn on vendor effects, force LHDC or send an HDMI Dolby bitstream over Bluetooth.

OnePlus reference: https://www.oneplus.com/us/oneplus-buds-pro-3

## Provider contract

Use the existing StreamSource.format field with optional semicolon-delimited parameters. No plugin ABI changes are required. Only advertise metadata verified from the actual source. Example values follow.

| Quality | Format | Selection |
| --- | --- | --- |
| lossless | flac;bits=24;rate=96000 | Hi-Res |
| lossless | flac;bits=16;rate=44100 | Lossless |
| high | aac;channels=6 | Android 5.1 |
| high | ec-3;atmos=true;channels=6 | Dolby Digital Plus Atmos |
| lossless | truehd;atmos=1 | Dolby TrueHD Atmos |

Legacy plain format strings continue to work. A provider must return playable URLs for these variants. No streaming service, protected-content decoder or Atmos catalog is included. When available, a requested spatial variant takes priority over the quality preference. A bare E-AC-3 stream is insufficient to trigger passthrough.

## Output modes

- Windows x64 and Linux support headphone DSP. Virtual surround simulates early reflections. Custom HRTF approximates two virtual speakers at 45 degrees using a spherical head model with adjustable radius, delayed crossfeed and frequency-dependent shadowing. This is a stereo model without measured individual ear responses or head tracking. Both effects process at 48 kHz. Switch them off for native-rate playback.
- Windows x64 builds fetch a SHA-256 pinned full libmpv from shinchiro/mpv-winbuild-cmake. This increases build download and package size. Linux requires system libmpv with full FFmpeg filters and the SPDIF muxer. Review the distribution terms of bundled dependencies before releasing binaries.
- Android 13+ checks Android Spatializer availability for 48 kHz 5.1 PCM on the current output. It requests multichannel AudioTrack output when supported. Enable spatial audio and head tracking in device settings. Refresh the route status after connecting headphones. Android controls tracking. Tracker availability is not proof that the current song is tracked. No simulated phone motion is used. The stock Android audio library lacks the desktop DSP filters.
- HDMI mode is experimental on Windows x64 and Linux. Select the receiver as the system audio output and lower its volume first. Passthrough can bypass app volume. Confirm the prompt each session. Changes to routing take effect on the next track. The player requests exclusive E-AC-3 or TrueHD passthrough only for tagged sources. Crossfade and preloading are suspended in HDMI mode. In-app EQ is bypassed on passthrough tracks. The connected receiver must render Atmos. Verify the format on the receiver itself. Unsupported routes may decode to PCM or fail.

## Verification

Run flutter pub get --enforce-lockfile and flutter test --no-pub with MPV_TEST_LIBRARY set to the full libmpv path to enable native tests. The automated tests check preference migration, source ordering, expiry, spatial metadata, DSP configuration, both players, HDMI guards and resetting playback. The native test uses silent PCM and cannot verify a real receiver.

Before shipping, test an authorized 24-bit 96 kHz stream, an Android 5.1 stream with compatible headphones while turning your head, and both Atmos carrier formats over HDMI. Check device changes, ordinary stereo playback after HDMI, EQ, queue transitions and loss of network access.
