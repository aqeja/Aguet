# Aguet

基于 Flutter 构建的 **原生 Material 3 [Frigate NVR](https://frigate.video/) 客户端**，专为 Android 手机与平板深度优化。

[English](./README.md) | 简体中文

[![CI](https://github.com/aqeja/Aguet/actions/workflows/ci.yml/badge.svg)](https://github.com/aqeja/Aguet/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/aqeja/Aguet?display_name=tag)](https://github.com/aqeja/Aguet/releases/latest)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE)
[![Platform: Android](https://img.shields.io/badge/Platform-Android%20(arm64--v8a)-3DDC84.svg)](#安装方式)

**Aguet**（源自法语 *être aux aguets*，意为“保持警觉、守望”）是一款轻量、响应迅速的 Frigate NVR 原生客户端，客户端直连你的自托管 Frigate 实例，无任何第三方云端中转与遥测追踪。

---

## 界面预览

### 手机端

<table>
  <tr>
    <td align="center" width="25%"><b>实时监控</b><br><br><img src="./docs/screenshots/live_phone_dark.webp" alt="实时监控" width="210"></td>
    <td align="center" width="25%"><b>事件中心</b><br><br><img src="./docs/screenshots/events_phone_dark.webp" alt="事件中心" width="210"></td>
    <td align="center" width="25%"><b>录像时间轴</b><br><br><img src="./docs/screenshots/timeline_phone_dark.webp" alt="录像时间轴" width="210"></td>
    <td align="center" width="25%"><b>设置与多语言</b><br><br><img src="./docs/screenshots/settings_phone_dark.webp" alt="设置与多语言" width="210"></td>
  </tr>
</table>

### 平板端自适应布局

<p align="center">
  <img src="./docs/screenshots/live_tablet_dark.webp" alt="平板实时监控" width="820">
</p>

---

## 核心特性

- **Material 3 响应式体验（手机 & 平板）**
  - 原生支持 Android 12+ **Material You** 壁纸动态取色，提供冷灰蓝（Slate Blue）兜底配色与浅色 / 深色 / 跟随系统切换。
  - 自适应布局断点：手机底部 `NavigationBar`（`<600dp`）、折叠屏/中等屏 `NavigationRail`（`600–839dp`）、平板大屏展开式导航 + 双栏主从分屏（`≥840dp`）。
  - 完整 **7 种国际语言支持**（`English`、`简体中文`、`繁體中文`、`日本語`、`Deutsch`、`Français`、`Español`），支持跟随系统与应用内下拉即时切换。

- **多服务器档案、TOFU 证书校验与内外网自动切换**
  - 支持配置多台 Frigate 服务器，账号密码与 JWT 会话仅存于 Android Keystore（`flutter_secure_storage`）。
  - 针对 Frigate `8971` 端口默认自签名 HTTPS 证书实现严格 **TOFU（首次信任并持久化 SHA-256 指纹）**，绝不静默跳过 TLS 校验。
  - 自动完成 `/api/login` JWT 登录与 `401` 令牌无感续期。
  - **零定位权限的内外网自动切换**：默认 300ms 局域网快速探测，内网不可达自动无缝回退公网 URL（亦支持可选 Wi-Fi SSID 辅助规则）。

- **智能分级实时流 & 同 IP 多目摄像头分组**
  - **局域网（LAN）**：优先 `go2rtc` **WebRTC** 超低延迟播放 → 自动降级 **MSE / fMP4** → **RTSP**。
  - **公网（WAN）**：默认省流量模糊缩略图待机（点击后拉流），走穿透友好的 HTTPS **MSE / fMP4**。
  - **同 IP 多目/多通道溯源分组**：自动追踪 `go2rtc.streams` 环回拉流，识别同一设备 IP 下的双目/多通道摄像头，支持合并单卡片镜头切换或独立平铺。
  - 全屏沉浸式播放器：双指缩放、横竖屏锁定、一键静音与镜头切换。

- **事件中心、连续录像时间轴与 Deep Link 直达**
  - 事件流无限滚动加载、摄像头/目标标签/时间范围多维筛选、检测框抓拍对比、星标保留/删除，支持一键「回看上下文」跳转时间轴对应时刻。
  - **交互式录像时间轴**：默认滚动「近 24 小时（过去 24h → 现在）」视图并支持历史日期切换，内置 `24h / 6h / 1h` 可拖动缩放连续标尺、录像覆盖与活动高亮色带、`-30s / +30s / 上一段 / 下一段` 快捷跳转，直连 Frigate 分片 HLS VOD 秒开播放并带运行时自动降级保护。
  - 支持 `aguet://event/<id>` 与 `aguet://camera/<name>` Deep Link，方便从外部飞书 / Webhook 通知卡片一键直达对应事件回放。

- **局域网摄像头发现、系统遥测与 Frigate 配置中心**
  - 内置 **ONVIF WS-Discovery** 局域网扫描与手动 RTSP 添加向导（默认联动写入 `go2rtc.streams` + `cameras.<name>` 环回复用，避免重复拉流），支持可选 PTZ 云台控制。
  - **系统脉搏（System Pulse）** 实时面板：CPU、探测器推理耗时、存储占用与单摄像头实时开关（`detect / record / snapshots / motion`）。
  - 对接 Frigate 模块化配置 API 的 **可视化配置中心 + 原始 YAML 编辑器**（`config/validation` 校验 → 差异确认 → 保存并重载/重启）。

- **克制、可选的开源内置更新器**
  - 原生对接 GitHub Releases（静态 `latest.json` 清单或 GitHub Releases API），后台静默检查并仅在「设置」角标提醒，绝不弹窗打断监控画面。
  - 内置 **启动时自动检查更新** 开关（纯内网设备可彻底关闭实现零外网请求）、自定义更新源地址，以及面向 F-Droid / Play 商店的 `--dart-define=AGUET_ENABLE_UPDATER=false` 编译裁切开关。

---

## 环境要求

- **Android**：Android 7.0+（64 位 `arm64-v8a` 设备）
- **Frigate NVR**：Frigate `0.16+` / `0.17+` / `0.18+`（推荐启用 `8971` 端口 HTTPS + JWT 鉴权，也兼容局域网 `5000` 端口）

---

## 安装方式

### 方式一：直接下载 APK 安装
1. 前往 [**GitHub Releases**](https://github.com/aqeja/Aguet/releases/latest) 下载最新的 `aguet-arm64-release.apk`。
2. 在 Android 手机或平板上安装（如提示请允许「安装未知应用」）。
3. 后续新版本可在应用内 **设置 → 关于 → 检查更新** 一键下载升级（纯内网设备可关闭自动检查）。

### 方式二：通过 Obtainium 订阅安装与自动追踪更新
Aguet 每个 Release 均提供固定文件名（`aguet-arm64-release.apk`），开箱兼容 [**Obtainium**](https://github.com/ImranR98/Obtainium)：
1. 打开 Obtainium → 点击 **添加应用**。
2. 输入仓库地址 `https://github.com/aqeja/Aguet`。
3. 点击添加即可自动追踪并安装正式签名版 GitHub Releases。

> 每个 Release 均附带 `SHA256SUMS.txt` 校验文件供验证安装包完整性。

---

## 常见问题（FAQ）

**需要搭配 Home Assistant 才能用吗？**  
不需要。Aguet 直接连接你的自托管 Frigate NVR，完全可独立使用，也与现有 Home Assistant 环境互不冲突。

**支持哪些版本的 Frigate NVR？**  
面向现代版本 Frigate（`0.16+`、`0.17+`、`0.18+`），完整支持 `8971` 端口 HTTPS + JWT 鉴权、模块化配置 API、`go2rtc` WebRTC/MSE 实时流与分片 HLS VOD 录像回放，同时也兼容内网 `5000` 端口。

**支持 Frigate 默认自签名证书（`:8971`）和公网穿透吗？**  
支持。首次连接自签名 HTTPS 时会展示证书 SHA-256 指纹供你确认并按服务器档案持久化固定（TOFU），绝不全局关闭证书校验；公网侧完整兼容 Nginx/Caddy 反代、Tailscale/WireGuard 组网及 FRP 穿透。

**不授予安卓定位权限如何实现内外网自动切换？**  
在 Wi-Fi 下默认通过约 300ms 快速内网探测判定连通性，内网不可达即无缝切换至外网 URL，全程零定位权限；同时也保留可选的 Wi-Fi SSID 辅助规则。

**同 IP 多目 / 双目摄像头分组是怎么识别的？**  
Aguet 会自动沿 `ffmpeg.inputs` 追踪 `go2rtc.streams` 环回流配置，识别同一设备 IP 下的多路镜头，支持合并为单卡片快捷切换镜头或独立平铺展示。

**纯内网平板可以彻底关闭外网更新检查吗？**  
可以。在 **设置 → 关于** 中关闭 **启动时自动检查更新** 后，应用将实现 100% 零外网请求；从源码编译时也可传入 `--dart-define=AGUET_ENABLE_UPDATER=false` 完整裁切内置更新器。

---

## 本地从源码构建

### 环境准备
- Flutter `3.47+`（Dart `3.13+`）
- Android SDK（API 36）与 OpenJDK 17

### 静态检查与测试
```bash
flutter pub get
flutter analyze
flutter test
```

### 构建 Release APK
```bash
# 可选：配置正式 Release 签名密钥（不配置时本地构建会自动回退 debug 签名）
cp android/key.properties.example android/key.properties
# 编辑 android/key.properties 填入你自己的密钥路径与密码

flutter build apk --release \
  --target-platform android-arm64 \
  --obfuscate \
  --split-debug-info=build/app/outputs/symbols
```

### 自定义应用内更新源
官方 GitHub Releases 构建默认指向：
```text
https://github.com/aqeja/Aguet/releases/latest/download/latest.json
```

如果你维护自己的 Fork 或私有镜像，编译时传入 `--dart-define` 即可覆盖：
```bash
flutter build apk --release \
  --target-platform android-arm64 \
  --dart-define=AGUET_UPDATE_MANIFEST_URL=https://github.com/<owner>/<repo>/releases/latest/download/latest.json
```

客户端内置更新器同时原生支持两种清单格式：
1. **静态 `latest.json`**（推荐：走静态下载无 API 限流、支持中英双语更新日志、可选局域网 `lanDownloadUrl`），可由 [`scripts/generate_update_manifest.py`](./scripts/generate_update_manifest.py) 自动生成。
2. **GitHub Releases API**（`https://api.github.com/repos/<owner>/<repo>/releases/latest`）。

---

## 自动化 GitHub Releases 发版（维护者指南）

仓库内置了两套标准 GitHub Actions 工作流：
- [`.github/workflows/ci.yml`](./.github/workflows/ci.yml)：每次 Push / PR 自动运行 `flutter analyze` 与 `flutter test`。
- [`.github/workflows/release.yml`](./.github/workflows/release.yml)：每当推送版本 Tag（如 `v0.5.0`）时，自动校验版本号、使用正式密钥签名构建 `arm64-v8a` Release APK、生成 `latest.json` 与 `SHA256SUMS.txt` 并自动发布 GitHub Release。

### 首次配置签名密钥（GitHub Repository Secrets）
1. 本地生成一把长期使用的 Android Release Keystore（务必妥善备份，严禁提交进 Git）：
   ```bash
   keytool -genkey -v -keystore aguet-release.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias aguet
   base64 -i aguet-release.jks | tr -d '\n'
   ```
2. 在 **GitHub 仓库 → Settings → Secrets and variables → Actions** 中添加以下 4 个 Secret：
   - `ANDROID_KEYSTORE_BASE64`
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS`
   - `ANDROID_KEY_PASSWORD`
3. 更新 `pubspec.yaml` 版本号与 `lib/core/app_info/app_changelog.dart`，提交并推送对应 Tag 即可触发全自动发版：
   ```bash
   git tag v0.5.0
   git push origin main --tags
   ```

---

## 安全与隐私

- Aguet 始终由客户端**直连**你的 Frigate 服务器，无任何遥测、统计上报或第三方中转。
- 服务器密码与 JWT Token 仅保存在 Android Keystore（`flutter_secure_storage`）。
- 详细安全模型与漏洞反馈方式请参阅 [SECURITY.md](./SECURITY.md)。

---

## 开源协议

本项目基于 **GNU General Public License v3.0（GPL-3.0）** 开源，详见 [LICENSE](./LICENSE)。
