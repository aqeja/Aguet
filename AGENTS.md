# AGENTS.md — Aguet Engineering Playbook

This document defines the architecture, conventions, build/test workflow, and hard constraints for AI agents and developers working on **Aguet** (a native Flutter Material 3 client for Frigate NVR).

---

## 1. Project Identity & Environment

- **App Name**: `Aguet` (package: `aguet`, Android applicationId: `dev.aqeja.aguet`)
- **License**: GNU General Public License v3.0 (`GPL-3.0`)
- **Primary Target**: Android phones and tablets (responsive Material 3, `arm64-v8a`)
- **Toolchain**: Flutter `3.47+` / Dart `3.13+` / Android SDK `36` / OpenJDK `17`

### Mandatory Build & Verification Workflow
Run verification locally (or on a remote macOS/Linux build host configured via `AGUET_REMOTE_HOST` using `scripts/remote.sh`):

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64 --obfuscate --split-debug-info=build/app/outputs/symbols
```

**Rules:**
1. Every meaningful code change must pass `flutter analyze` and `flutter test` with zero issues before committing.
2. **Slim Production APK Policy**: Always deliver production Release APKs targeting **ARMv8 64-bit (`android-arm64` / `arm64-v8a`)**, with R8 code shrinking (`isMinifyEnabled = true`), resource shrinking (`isShrinkResources = true`), and `--obfuscate --split-debug-info`.
3. **Version Bump & Changelog**: Before cutting a release, increment `version: X.Y.Z+B` in `pubspec.yaml` and add a matching bilingual entry in `lib/core/app_info/app_changelog.dart`.
4. **Signed Public Releases**: Official releases are built and signed automatically by `.github/workflows/release.yml` when pushing a matching `vX.Y.Z` tag. The workflow injects `AGUET_UPDATE_MANIFEST_URL=https://github.com/<owner>/<repo>/releases/latest/download/latest.json`, generates `latest.json` via `scripts/generate_update_manifest.py`, and publishes `aguet-arm64-release.apk`, `latest.json`, and `SHA256SUMS.txt` as GitHub Release assets.
5. **Local Signing & Private Overrides**: Never commit `android/key.properties`, `*.jks`, `*.keystore`, `.env`, or `.env.local`. Local private overrides (if used for personal testing) belong strictly in git-ignored `.env.local`.

---

## 2. Architecture & Folder Structure

Use a **feature-first modular structure** with clean separation of `data`, `domain`, and `presentation` inside each feature as complexity grows:

```text
lib/
├── main.dart                     # Entrypoint, ProviderScope
├── app/
│   ├── app.dart                  # MaterialApp.router, DynamicColor, l10n, ThemeMode
│   ├── router.dart               # GoRouter routes + deep links (aguet://)
│   ├── theme/                    # Material 3 ColorScheme, Slate Blue seed, typography
│   └── shell/                    # Adaptive navigation scaffold (Phone/Tablet)
├── core/
│   ├── layout/                   # WindowSizeClass breakpoints & adaptive helpers
│   ├── network/                  # Dio/HttpClient, TLS TOFU, LAN/WAN router, JWT auth
│   ├── storage/                  # Preferences & flutter_secure_storage wrappers
│   └── models/                   # Shared models (ServerProfile, ConnectionMode, etc.)
├── l10n/                         # EN / ZH localization (zero hardcoded user-facing strings)
└── features/
    ├── live/                     # Live grid, fullscreen player, WebRTC/MSE/HLS/RTSP engine
    ├── events/                   # Review/Events feed, filters, recording timeline playback
    ├── cameras/                  # ONVIF discovery, RTSP provisioning, PTZ, go2rtc wiring
    ├── settings/                 # Frigate modular config forms, YAML editor, app/server settings
    └── system/                   # Stats, detectors, storage, real-time camera toggles
```

### State Management & Routing
- **State**: `flutter_riverpod` (`Notifier` / `AsyncNotifier` patterns; avoid legacy `StateProvider` bloat for complex state).
- **Routing**: `go_router` with stateful shell branches for primary destinations and deep-link routes (`aguet://event/:id`, `aguet://camera/:name`).

---

## 3. UI / UX & Material 3 Standards

1. **Material 3 First (`useMaterial3: true`)**:
   - Support Android 12+ **Dynamic Color (Material You)** via `dynamic_color`, falling back cleanly to a calm **Slate Blue** seed (`Color(0xFF3B6084)`).
   - Always support **Light**, **Dark**, and **System** theme modes. Never hardcode light-only or dark-only colors (`Colors.white`, `Colors.black`) in feature widgets; use `Theme.of(context).colorScheme` semantic roles (`surface`, `surfaceContainerLow`, `surfaceContainerHigh`, `onSurfaceVariant`, `primaryContainer`, etc.).
2. **Adaptive Breakpoints (Phone & Tablet)**:
   - `compact` (`width < 600dp`): Bottom `NavigationBar`, 1–2 column grids, single-pane master/detail navigation.
   - `medium` (`600dp <= width < 840dp`): `NavigationRail`, 2–3 column grids.
   - `expanded` (`width >= 840dp`): Extended `NavigationRail` / persistent rail + **two-pane master-detail layouts** (e.g., Events list + Timeline player side-by-side, Settings categories + Editor side-by-side, 3–4 column live grids).
3. **Live Home Screen Layout Spec (Phase 2+)**:
   - **Unconfigured state**: Clean centered onboarding view with single CTA (no dummy placeholder camera cards).
   - **Connected state**:
     - Compact, ultra-slim single-row **System Telemetry Strip** at top (online camera count, detector inference ms, CPU %) tappable to open System Pulse.
     - **Minimal video-first 16:9 camera cards** filling the viewport (default pure video with only a top-left status indicator dot; tap card to toggle overlay controls including identical `32×32` Fullscreen & overflow `⋮` menu buttons).
     - **WAN Bandwidth-Safe Standby**: Auto-preview immediately on `LAN`; on `WAN`, default each camera card to a Gaussian-blurred low-res thumbnail backdrop with a centered Play button—live preview starts only when the user taps Play.
     - **Same-IP Multi-Channel Camera Grouping**: Trace `config.cameras.<name>.ffmpeg.inputs[].path` (and resolve `127.0.0.1:8554/<stream>` through `config.go2rtc.streams`) to identify cameras sharing the same device IP. Let users choose globally or per-device-group between **merged** (single card + channel/lens switcher pill, also available in fullscreen) and **tiled** (independent cards).
     - AppBar includes LAN/WAN status pill + merge/tile toggle + grid column density toggle.
4. **Bilingual (ZH / EN)**:
   - All user-visible strings must go through `AppLocalizations` (`lib/l10n/`). Never leave untranslated hardcoded strings in widgets.
   - Respect system locale by default and allow instant in-app override (`system` / `zh` / `en`).

---

## 4. Frigate NVR Integration Rules

1. **Target Frigate API Generation**:
   - Designed for modern Frigate (`0.16+` / `0.17+`) exposing port `8971` HTTPS with mandatory JWT Cookie authentication (`/api/login` -> `frigate_token` cookie, also usable as Bearer where supported) and modular config APIs:
     - `GET /api/version`, `GET /api/stats`, `GET /api/config`, `GET /api/config/raw`
     - Modular config endpoints: `config/cameras`, `config/global`, `config/groups`, `config/set`, `config/validation`, `/api/config/save`
     - Streaming via bundled `go2rtc` (`/api/go2rtc/...` & WebSocket signaling)
     - Real-time state via `/ws`
2. **HTTPS Self-Signed Certificate Handling (TOFU)**:
   - Frigate port `8971` uses a default self-signed certificate (`O=FRIGATE DEFAULT CERT`).
   - **Never silently disable TLS verification globally.**
   - Implement **Trust-On-First-Use (TOFU)**: when encountering an untrusted certificate for a configured server host, compute and display its SHA-256 fingerprint, require explicit user confirmation, persist the approved fingerprint per `ServerProfile`, and validate against it on subsequent connections.
3. **Multi-Server & LAN/WAN Auto-Switching**:
   - Every server is stored as a `ServerProfile` with `lanUrl`, optional `wanUrl`, auth metadata, approved cert fingerprint, and optional `lanSsids`.
   - **Default routing policy (zero location permission)**: concurrently/rapidly probe `lanUrl` with a tight timeout (~300ms). If reachable (even returning `401` from Frigate nginx), select `LAN`; otherwise fall back to `WAN`.
   - **Optional enhancement**: if user enables Wi-Fi SSID matching and grants Android location permission, use SSID hints first with reachability fallback.
   - Re-evaluate on app resume and connectivity transitions; display active mode (`LAN` / `WAN` / `Offline`) clearly in UI.
4. **Adaptive Live Streaming Ladder**:
   - `LAN` default: `go2rtc` **WebRTC** (lowest latency) -> fallback **MSE / fMP4 / HLS** -> fallback **RTSP**.
   - `WAN` / constrained network default: **MSE / fMP4 / HLS** over HTTPS (NAT/proxy friendly) -> optional WebRTC if user enables it.
   - Always release decoders/peer connections cleanly on widget dispose and app backgrounding.
5. **Camera Provisioning & Config Safety**:
   - When adding a LAN camera (via ONVIF WS-Discovery or manual RTSP), default to configuring **both** `go2rtc.streams.<name>` and `cameras.<name>` (pointing Frigate to the local go2rtc restream so the camera is only pulled once). Provide an advanced toggle for direct RTSP.
   - **Runtime vs. Structural Changes**:
     - Runtime toggles (`detect`, `record`, `snapshots`, `motion`, `audio`, `ptz`) invoke live API endpoints immediately.
     - Structural config edits (camera add/edit/delete, global settings, raw YAML) must follow: **Draft -> `config/validation` check -> Diff/Summary confirmation -> Save / Reload or Restart**.
6. **External Notifications & Deep Links**:
   - Reserve clean models and settings UI for external notification channels (e.g., Feishu/Lark webhook, generic webhook bridge URL) without assuming mobile background reliability.
   - Support deep links (`aguet://event/<id>`, `aguet://camera/<name>`) so notification cards from external bridges open directly into the target playback or camera view.

---

## 5. Security & Hygiene Rules

- **NEVER** commit real server IPs, domains, usernames, passwords, JWTs, TLS private keys, or webhook tokens into git.
- Store passwords/tokens only in `flutter_secure_storage` (Android Keystore-backed).
- Redact credentials (`rtsp://user:***@host/...`) in logs, error messages, and UI previews unless explicitly revealed by the user.
- Keep commits atomic and aligned with the phased roadmap in `README.md`.

---

## Git 提交与推送规范

- **及时提交并推送远端**：每次完成功能开发、Bug 修复或文档/配置改动并验证通过后，应**及时执行 `git commit` 并 `git push` 同步到 GitHub 远程仓库（`origin`）**，避免改动长期滞留本地。
- **提交信息尽量使用中文**：Commit Message 统一使用简明清晰的**中文**描述改动内容与目的（推荐使用常规前缀 + 中文说明，例如 `feat: 新增xxx功能`、`fix: 修复xxx问题`、`docs: 补充xxx文档`、`refactor: 优化xxx结构`、`chore: 调整xxx配置`）。
- **提交前安全自检**：提交前确认未误将 `.env`、密码/密钥/Token、数据库、运行日志或大型构建产物纳入暂存区。
