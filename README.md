# Aguet

**Native Material 3 Flutter client for [Frigate NVR](https://frigate.video/)** — crafted for Android phones and tablets.

English | [简体中文](./README_ZH.md)

[![CI](https://github.com/aqeja/Aguet/actions/workflows/ci.yml/badge.svg)](https://github.com/aqeja/Aguet/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/aqeja/Aguet?display_name=tag)](https://github.com/aqeja/Aguet/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE)
[![Platform: Android](https://img.shields.io/badge/Platform-Android%20(arm64--v8a)-3DDC84.svg)](#installation)

**Aguet** (from the French idiom *être aux aguets* — "to be on the watch") is a fast, native Frigate NVR mobile & tablet client built with Flutter and Material 3. It connects directly to your self-hosted Frigate instance over LAN and WAN with zero cloud middleman.

---

## Screenshots

### Phone

<table>
  <tr>
    <td align="center" width="25%"><b>Live View</b><br><br><img src="./docs/screenshots/live_phone_dark.webp" alt="Live View" width="210"></td>
    <td align="center" width="25%"><b>Events Feed</b><br><br><img src="./docs/screenshots/events_phone_dark.webp" alt="Events Feed" width="210"></td>
    <td align="center" width="25%"><b>Timeline</b><br><br><img src="./docs/screenshots/timeline_phone_dark.webp" alt="Recording Timeline" width="210"></td>
    <td align="center" width="25%"><b>Settings</b><br><br><img src="./docs/screenshots/settings_phone_dark.webp" alt="Settings" width="210"></td>
  </tr>
</table>

### Tablet Adaptive Layout

<p align="center">
  <img src="./docs/screenshots/live_tablet_dark.webp" alt="Tablet Live View" width="820">
</p>

---

## Key Features

- **Adaptive Material 3 UI (Phone & Tablet)**
  - Android 12+ **Material You** dynamic color with a Slate Blue fallback palette and Light / Dark / System theme modes.
  - Responsive layout breakpoints: bottom `NavigationBar` on phones (`<600dp`), `NavigationRail` on foldables/medium screens (`600–839dp`), and extended rail + two-pane master-detail layouts on tablets (`≥840dp`).
  - Full **7-language localization** (`English`, `简体中文`, `繁體中文`, `日本語`, `Deutsch`, `Français`, `Español`) with instant in-app dropdown switching and system-locale following.

- **Multi-Server Profiles, TOFU TLS & Automatic LAN/WAN Routing**
  - Store multiple Frigate server profiles with credentials encrypted via Android Keystore (`flutter_secure_storage`).
  - Native **Trust-On-First-Use (TOFU)** verification for Frigate's port `8971` self-signed HTTPS certificate (SHA-256 fingerprint prompt & per-server pinning — never blindly disables TLS verification).
  - Automatic JWT session authentication (`/api/login`) and transparent `401` token refresh.
  - **Zero-location-permission LAN/WAN auto-switching**: fast ~300ms LAN reachability probe with instant WAN fallback (plus optional Wi-Fi SSID matching).

- **Adaptive Live Streaming & Multi-Channel Camera Grouping**
  - **LAN**: low-latency `go2rtc` **WebRTC** → automatic fallback to **MSE / fMP4** → **RTSP**.
  - **WAN**: bandwidth-safe standby thumbnails by default (tap to stream) over NAT/proxy-friendly **MSE / fMP4** via HTTPS.
  - **Same-IP Multi-Lens Grouping**: automatically traces `go2rtc.streams` loopback restreams to detect dual-lens/multi-channel cameras on the same IP, letting you merge them into a single card with a lens switcher pill or tile them separately.
  - Fullscreen immersive player with pinch-to-zoom, orientation toggle, audio mute/unmute, and instant lens switching.

- **Events, Continuous Recording Timeline & Deep Links**
  - Infinite-scrolling Events feed with camera, label, and time-range filters, annotated snapshots, retain/delete actions, and quick **View in Timeline** context jumps.
  - Interactive **Recording Timeline** with a rolling trailing 24-hour window (`now - 24h → now`) and historical day picker, draggable `24h / 6h / 1h` time ruler, activity highlights, `-30s / +30s / Prev / Next` step chips, and segmented Frigate HLS VOD playback with automatic runtime fallback.
  - Deep links (`aguet://event/<id>`, `aguet://camera/<name>`) for jumping straight from external webhook/Feishu notification cards into playback.

- **LAN Camera Provisioning, System Telemetry & Frigate Config Studio**
  - **ONVIF WS-Discovery** LAN scanner + manual RTSP camera wizard (auto-wires `go2rtc.streams` + `cameras.<name>` loopback restream so cameras are pulled only once), plus PTZ controls where supported.
  - Real-time **System Pulse** dashboard (CPU, detector inference latency, storage usage, live `detect / record / snapshots / motion` toggles).
  - Visual & raw YAML **Config Studio** backed by Frigate's modular config API (`config/validation` → diff preview → save & reload/restart).

- **Quiet, Optional Open-Source Updater**
  - Checks for new releases quietly via GitHub Releases (`latest.json` static manifest or GitHub Releases API) and displays only a non-intrusive badge on Settings — never interrupts live monitoring with popups.
  - Includes an **Auto-check updates on startup** toggle (disable for 100% offline/LAN-only installs), custom update manifest URL support, and a build-time `--dart-define=AGUET_ENABLE_UPDATER=false` switch for app-store builds.

---

## Requirements

- **Android**: Android 7.0+ (`arm64-v8a`, 64-bit devices)
- **Frigate NVR**: Frigate `0.16+` / `0.17+` / `0.18+` (port `8971` HTTPS with JWT auth recommended; port `5000` LAN HTTP also supported)

---

## Installation

### Option 1: Direct APK Download
1. Download the latest `aguet-arm64-release.apk` from [**GitHub Releases**](https://github.com/aqeja/Aguet/releases/latest).
2. Install the APK on your Android phone or tablet (enable *Install unknown apps* if prompted).
3. Future updates can be checked and installed directly inside **Settings → About → Check for Updates** (or disabled for offline/LAN-only installs).

### Option 2: Install & Track Updates via Obtainium
Aguet ships a stable release asset filename (`aguet-arm64-release.apk`) and works out of the box with [**Obtainium**](https://github.com/ImranR98/Obtainium):
1. Open Obtainium → **Add App**.
2. Paste `https://github.com/aqeja/Aguet`.
3. Tap **Add** — Obtainium will automatically track and install signed GitHub Releases.

> You can verify APK integrity against `SHA256SUMS.txt` attached to each release.

---

## FAQ

**Does Aguet require Home Assistant?**  
No. Aguet connects directly to your self-hosted Frigate NVR instance and works completely standalone (and alongside Home Assistant if you already run both).

**Which Frigate NVR versions are supported?**  
Aguet is built for modern Frigate (`0.16+`, `0.17+`, and `0.18+`), supporting port `8971` HTTPS with JWT cookie authentication, modular config APIs, `go2rtc` WebRTC/MSE streaming, and segmented HLS VOD playback. Port `5000` LAN HTTP is also supported.

**Does it work with Frigate's self-signed HTTPS certificate (`:8971`) and WAN reverse proxies?**  
Yes. On first connection to a self-signed certificate, Aguet shows its SHA-256 fingerprint for explicit Trust-On-First-Use (TOFU) pinning per server profile. It also works over Nginx/Caddy reverse proxies, Tailscale/WireGuard VPNs, FRP, and tunnels.

**How does automatic LAN/WAN switching work without location permission?**  
By default, Aguet runs a fast ~300ms LAN reachability probe when on Wi-Fi and falls back immediately to your WAN URL when unreachable — no Android location permission required. Optional Wi-Fi SSID hints remain available in server settings.

**How does multi-lens / dual-channel camera grouping work?**  
Aguet traces `ffmpeg.inputs` through `go2rtc.streams` loopback restreams to detect lenses sharing the same camera IP, letting you merge them into a single card with a quick lens switcher or tile them separately.

**Can I disable update checks completely for air-gapped / LAN-only tablets?**  
Yes. Toggle off **Auto-check updates on startup** under **Settings → About** for zero outbound requests, or build from source with `--dart-define=AGUET_ENABLE_UPDATER=false`.

---

## Building From Source

### Prerequisites
- Flutter `3.47+` (Dart `3.13+`)
- Android SDK (API 36) & OpenJDK 17

### Run Analysis & Tests
```bash
flutter pub get
flutter analyze
flutter test
```

### Build a Local Release APK
```bash
# Optional: configure Release signing (otherwise falls back to debug signing locally)
cp android/key.properties.example android/key.properties
# Edit android/key.properties with your own keystore path and credentials

flutter build apk --release \
  --target-platform android-arm64 \
  --obfuscate \
  --split-debug-info=build/app/outputs/symbols
```

### Customizing the In-App Update Source
Official GitHub Releases builds automatically point to:
```text
https://github.com/aqeja/Aguet/releases/latest/download/latest.json
```

To point a custom build to your own fork or self-hosted mirror:
```bash
flutter build apk --release \
  --target-platform android-arm64 \
  --dart-define=AGUET_UPDATE_MANIFEST_URL=https://github.com/<owner>/<repo>/releases/latest/download/latest.json
```

Aguet's updater natively supports both:
1. **Static `latest.json`** (recommended — zero API rate limit, bilingual release notes, optional `lanDownloadUrl`), generated by [`scripts/generate_update_manifest.py`](./scripts/generate_update_manifest.py).
2. **GitHub Releases API** (`https://api.github.com/repos/<owner>/<repo>/releases/latest`).

---

## Automated GitHub Releases (Maintainers)

This repository includes GitHub Actions workflows:
- [`.github/workflows/ci.yml`](./.github/workflows/ci.yml): runs `flutter analyze` and `flutter test` on every push and pull request.
- [`.github/workflows/release.yml`](./.github/workflows/release.yml): builds a signed `arm64-v8a` Release APK, generates `latest.json` and `SHA256SUMS.txt`, and publishes a GitHub Release whenever a version tag (`vX.Y.Z`) is pushed.

### One-Time Signing Setup in GitHub Repository Secrets
1. Generate a persistent Android Release Keystore (keep a secure backup; never commit it):
   ```bash
   keytool -genkey -v -keystore aguet-release.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias aguet
   base64 -i aguet-release.jks | tr -d '\n'
   ```
2. Add the following secrets under **GitHub Repo → Settings → Secrets and variables → Actions**:
   - `ANDROID_KEYSTORE_BASE64`
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS`
   - `ANDROID_KEY_PASSWORD`
3. Bump `pubspec.yaml` and `lib/core/app_info/app_changelog.dart`, commit, and push a matching tag:
   ```bash
   git tag v0.5.0
   git push origin main --tags
   ```

---

## Project Structure

```text
Aguet/
├── .github/workflows/        # CI & automated signed Android Release workflows
├── android/                  # Android Gradle (Kotlin DSL) & native channels
├── lib/
│   ├── app/                  # Root app, Material 3 theme, GoRouter, adaptive shell
│   ├── core/                 # Layout breakpoints, LAN/WAN router, TOFU TLS, updater, storage
│   ├── l10n/                 # English & Simplified Chinese localization
│   └── features/
│       ├── live/             # Multi-camera grid, grouping, WebRTC/MSE/RTSP player
│       ├── events/           # Events feed, detail view, interactive recording timeline
│       ├── cameras/          # ONVIF discovery, RTSP provisioning, PTZ
│       ├── settings/         # Config Studio, YAML editor, server & app settings
│       └── system/           # System telemetry, detectors, storage, live toggles
├── scripts/                  # Update manifest generator & developer utilities
└── test/                     # Unit & widget test suites
```

---

## Security & Privacy

- Aguet connects **directly** to your Frigate server — there is no telemetry, analytics, or third-party cloud relay.
- Credentials and JWTs are stored exclusively in Android Keystore (`flutter_secure_storage`).
- See [SECURITY.md](./SECURITY.md) for TLS TOFU details and vulnerability reporting.

---

## License

Aguet is free software licensed under the **GNU General Public License v3.0 (GPL-3.0)** — see [LICENSE](./LICENSE) for details.
