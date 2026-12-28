<div align="center">

<img src="./assets/docs/bloomeetunes_new_banner.png" alt="BloomeeTunes Banner" width="100%">

# 🌸 Bloomee — Afterglow Personal Edition

**A liquid-glass, local-first & plugin-powered music player built with Flutter & Rust.**

<p align="center">
  <img alt="Version" src="https://img.shields.io/badge/version-3.2.0--personal.13%20(2013)-ffb2be?style=for-the-badge" />
  <img alt="Platform" src="https://img.shields.io/badge/Android-ARM64-3DDC84?style=for-the-badge&logo=android&logoColor=white" />
  <img alt="Windows" src="https://img.shields.io/badge/Windows-0078D6?style=for-the-badge&logo=windows&logoColor=white" />
  <img alt="Linux" src="https://img.shields.io/badge/Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black" />
  <img alt="License" src="https://img.shields.io/github/license/SriRamCharan-dev/BloomeeTunes?style=for-the-badge&color=1881cc" />
</p>

Personal fork of **[HemantKArya/BloomeeTunes](https://github.com/HemantKArya/BloomeeTunes)** (`ls.bloomee.musicplayer.personal`) redesigned around the **Afterglow Liquid Glass** experience, fluid physics-driven transitions, HD artwork everywhere, local-first listening intelligence, and OnePlus Buds Pro 3 auto-switching.

**[Upstream Releases](https://github.com/HemantKArya/BloomeeTunes/releases/latest)** · **[Upstream Website](https://tunes.bloomeex.org)** · **[This Fork](https://github.com/SriRamCharan-dev/BloomeeTunes)**

</div>

---

## 📸 Screenshots

<div align="center">

| Afterglow Launcher Icon | Mobile Now Playing | Playback Island (Compact) | Playback Island (Expanded) |
| :---: | :---: | :---: | :---: |
| <img src="./assets/docs/afterglow_icon.png" width="180" alt="Afterglow 5-Bar Wave Icon" /> | <img src="./assets/docs/afterglow_now_playing.jpg" width="180" alt="Afterglow Mobile Now Playing" /> | <img src="./assets/docs/playback_island.png" width="180" alt="Android Playback Island Compact" /> | <img src="./assets/docs/playback_island_expanded.png" width="180" alt="Android Playback Island Expanded" /> |

</div>

<details>
<summary><b>More Views (Desktop & Upstream Bloomee Showcase)</b></summary>
<br/>
<div align="center">
  <p>
    <img src="./assets/docs/playlistview.png" width="48%" alt="Playlist View" />
    <img src="./assets/docs/artistview.png" width="48%" alt="Artist View" />
  </p>
  <p>
    <img src="./assets/docs/playerview.png" width="48%" alt="Desktop Player View" />
    <img src="./assets/docs/lyricsview1.png" width="48%" alt="Synced Lyrics View" />
  </p>
  <img src="./assets/docs/banner2BloomeScrnShot.png" width="90%" alt="Bloomee Showcase Banner" />
</div>
</details>

---

## ✨ What's New in the Afterglow Personal Edition (`3.2.0-personal.13`)

### 🎚️ Audio Pipeline Upgrades (`2013`)
- **Live Source Quality Badge:** Compact glass pill in Now Playing & Up Next showing real pre-mixer `codec · bitrate · sample rate` from `libmpv` (omitting fake bit depth on lossy streams). Tap it to compare pre-mixer source vs post-mixer output (`Audio Signal`).
- **Automatic EQ Preamp & Limiter Protection:** Cascaded RBJ peaking-EQ headroom calculation keeps cut-only `Buds Pro 3` presets at `0.0 dB` while attenuating boosts automatically. Uses `aformat=sample_fmts=fltp` + `volume=…dB` + `alimiter` on full desktop `libmpv`, and `format=format=floatp` + cubic `softvol` auto-preamp on Android's bundled `libmpv 0.35.1` (fixing silent cut-only EQ failure on integer-decoded 16-bit WAV / 24-bit FLAC).
- **Optional ReplayGain / Loudness Normalization:** `Off` / `Track` / `Album` modes in Player Settings (`replaygain-clip=no`, `replaygain-fallback=0` so untagged plugin streams stay at unity gain).
- **Modern Android Output Backend:** Prefers `audiotrack,opensles` over legacy `opensles` (with a toggle in Player Settings; bundled Android `libmpv 0.35.1` does not include `aaudio`).
- **Native-Rate Spatial Math:** Removed forced `48 kHz` resampling in `spatial_audio.dart` so `Custom HRTF` / `Virtual surround` compute Woodworth delays at the track's native sample rate on full `libmpv`.
- **Smart Lossless / Hi-Res Selector:** Accepts untagged `Quality.lossless`, falls back `Lossless → Hi-Res`, and `Hi-Res → any Lossless → lossy` in both Dart playback selection and Rust downloader resolution.
- **Auto-Download Liked Tracks:** Optional Wi-Fi-only caching of liked tracks at your preferred quality, with offline/mobile-data status feedback and duplicate-enqueue protection.

### 🫧 Afterglow Liquid Glass UI & Fluid Motion
- **5-Tab Shell:** Clean `Home (Listen Now)`, `Explore`, `Library` (`Playlists` / `Local` / `Offline`), `Search`, and unified `Settings` (all player, audio, plugin, offline, local music, notification, backup, and app preferences consolidated cleanly under Settings).
- **Custom Optical Glass Shader:** `shaders/liquid.frag` refractive diffusion with chromatic lavender/rose lens rim, directional highlights, and subtle touch-point light bloom on persistent chrome (`LiquidDock` and `MiniPlayerWidget`).
- **Full-Luminosity Ambient Lighting:** Dynamic `(glow, spill)` radial gradients (`AmbientField`) extracted from cover art across **Now Playing**, **Home**, **Albums**, **Online Playlists**, **Artists**, **Charts**, and **Library Playlists** — no opaque dark slabs or dead grey panels.
- **Fluid Transitions Everywhere:**
  - **Fast Directional Tab Switching:** `ShellBranchContainer` clears outgoing tabs in ~`94ms` (eliminating Search-over-Library linger) while keeping scroll and navigation state preserved.
  - **Unified Minimize Morph:** `PlayerOverlayWrapper` smoothly compacts the entire Now Playing sheet into the mini-player pill as one continuous rounded glass card — staying solid until landing in the dock, with swipe-down drag continuity.
  - **iOS 26-Style Liquid Bubble Up Next Reveal:** `LiquidBubbleReveal` blooms the queue directly from the top-right circular button with soft droplet overshoot, asymmetric corner rounding, and zero leftover outer border once settled.
  - **App-Wide Liquid Press Feedback:** Global ripple-free `AppTheme` (`NoSplash.splashFactory`), rose-petal obsidian glass theme, and `AfterglowPressSurface` / `AfterglowIconButton` across screens and sheets.
  - **5-Bar Wave Icon & Cold-Launch Intro:** Matching adaptive/legacy Android launcher icons and a `1.5s` obsidian-and-chromatic-ribbon 5-bar cold-launch intro.

### 🖼️ HD Artwork Everywhere
- Shared [`lib/utils/artwork_url.dart`](lib/utils/artwork_url.dart) upgrades low-resolution CDN thumbnail URLs automatically (with safe fallback chains inside `LoadImageCached`):
  - **JioSaavn (`saavncdn.com`):** `50x50` / `150x150` / `250x250` → `500x500`
  - **YouTube Music (`googleusercontent.com` / `ggpht.com`):** `=w120-h120` / `=w544-h544` / `=s120` → `=w1200-h1200` / `=s1200`
  - **Spotify (`scdn.co`):** `4851` / `1e02` → `b273` (`640px`)
  - **Apple Music (`mzstatic.com`):** → `1200x1200` · **Deezer (`dzcdn.net`):** → `1000x1000` · **SoundCloud (`sndcdn.com`):** → `t500x500`
  - **YouTube (`i.ytimg.com`):** upgrades speculatively to `maxresdefault.jpg` inside `LoadImageCached` with automatic fallback to the original URL
- `trackToMediaItem` now sends upgraded `urlHigh` to Android's `MediaItem.artUri` (sharp **Lock Screen** and **Notification Center** art), and `mediaItemToTrack` preserves `urlHigh` / `urlLow` through round-trips.
- `LoadImageCached` uses `FilterQuality.medium` and defaults unsized decodes to `1080px` (clamped `120..1600`).

### 🎧 Discovery, Gestures & Personal Features
- **Unlimited Cross-App Discovery Swiping:** Horizontal cover swipes and Next connect to radio, charts, and home sections across loaded plugins with session deduplication (`DiscoveryQueueService`).
- **Natural Cover Gestures:** Double-tap cover to like (glowing heart + sparkle burst) and swipe up on cover to open live synced lyrics.
- **Refined Local Recommendations:** Time-of-day circular cosine affinity (`Morning Mix` / `Afternoon Flow` / `Evening Vibes` / `Late Night`), weekday/weekend match, persisted fast-skip negative feedback (`SkipFeedbackStore`), and exploration mode.
- **Listening DNA Card:** 100% local on-device summary in Settings showing top time-of-day mood, favorite artists, streaks, and discovery ratio.
- **Auto-Switch OnePlus Buds Pro 3 Profile:** Zero-permission Bluetooth audio output detection via Android `AudioDeviceCallback` that switches your chosen EQ/audio profile on connect and restores the previous state on disconnect.
- **Opt-In Android Playback Island:** Floating playback pill support (`PlaybackIsland.kt`).

---

## 🧩 Core Upstream Bloomee Features

- **Ad-Free Playback:** Zero interruptions, pure music.
- **Rust-Backed `.bex` Plugin System:** Extensible, auto-updating music sources alongside seamless local music playback.
- **Time-Synced Lyrics:** Karaoke-style lyrics with manual timing offset adjustment.
- **Audio Equalizer & Crossfade:** Built-in equalizer, device processing toggle, and crossfade transitions.
- **Smart Replace & Playback Recovery:** Automatic stream recovery for dead links and stalled playback.
- **Last.fm Scrobbling & Discord Rich Presence:** Listening history logging and live status integration.
- **Backup & Restore:** Library and settings export/import via JSON or M3U.
- **Multi-Language Support:** English, Hindi, Korean, German, Spanish, Japanese, Chinese, French, Portuguese, and Turkish.

---

## 🛠️ Building & Testing

```bash
# Run unit & widget tests
flutter test --no-pub

# Run static analysis on modified code
flutter analyze --no-pub

# Build signed personal ARM64 APK (requires gitignored android/key.properties & android/app/bloomee.jks)
flutter build apk --release --no-pub --split-per-abi \
  --target-platform android-arm64 \
  --build-name 3.2.0-personal.13 \
  --build-number 13
```

> **Note:** Signing credentials (`android/key.properties` and `android/app/bloomee.jks`) are gitignored and must remain local.

---

## 🙏 Credits & Upstream

BloomeeTunes was originally created by **[HemantKArya](https://github.com/HemantKArya/BloomeeTunes)**.

> ⚠️ **Security Note:** The official upstream websites are `https://tunes.bloomeex.org` and `https://hemantkarya.github.io/BloomeeTunes/`. Be cautious of third-party websites distributing unofficial APKs.
