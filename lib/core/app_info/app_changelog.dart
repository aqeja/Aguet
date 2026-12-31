import 'package:flutter/foundation.dart';

/// Latest documented release version matching `pubspec.yaml` on release builds.
const String kLatestChangelogVersion = '0.4.44';
const String kLatestChangelogBuild = '49';

@immutable
class AppChangelogEntry {
  const AppChangelogEntry({
    required this.version,
    required this.date,
    required this.titleZh,
    required this.titleEn,
    required this.highlightsZh,
    required this.highlightsEn,
  });

  final String version;
  final String date;
  final String titleZh;
  final String titleEn;
  final List<String> highlightsZh;
  final List<String> highlightsEn;

  String titleFor(bool isZh) => isZh ? titleZh : titleEn;
  List<String> highlightsFor(bool isZh) => isZh ? highlightsZh : highlightsEn;
}

/// Reverse-chronological release history displayed in Settings -> Changelog.
const List<AppChangelogEntry> kAppChangelogEntries = <AppChangelogEntry>[
  AppChangelogEntry(
    version: '0.4.44',
    date: '2027-01-01',
    titleZh: '支持 WAN 3xx 动态跳转解析、备用外网容灾与标准 Frigate 直连优化',
    titleEn: 'Dynamic 3xx WAN Resolution, Fallback WAN Failover & Vanilla Frigate VOD Optimization',
    highlightsZh: [
      '服务器配置新增「备用外网地址（可选）」，主外网地址或其动态跳转目标不可达时在 3.5 秒内自动无缝切换至备用外网。',
      '外网探测支持自动解析 HTTP 301/302/307/308 动态跳转入口并锁定直连地址（同时强制执行 TOFU 证书指纹校验，拦截 HTTPS 降级与回环重定向）。',
      '优化标准原版 Frigate 服务器体验：按服务器缓存可选加速端点的探测状态，首次确认不存在后直接跳过多余 404 请求直连原生 VOD HLS，并同步延长客户端事件预热等待窗口避免抢跑未落盘尾段。',
    ],
    highlightsEn: [
      'Added an optional Fallback WAN URL to Server Profiles with automatic 3.5s failover when the primary WAN URL or its dynamic redirect target is unreachable.',
      'Added dynamic HTTP 301/302/307/308 endpoint resolution during WAN probing while preserving TOFU TLS pinning and blocking HTTPS-to-HTTP downgrades or loopback redirects.',
      'Cached optional clip-proxy capability per server so standard vanilla Frigate instances skip redundant 404 probes and stream native VOD HLS directly, and extended the event prewarm settle window to avoid racing unflushed tail segments.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.43',
    date: '2026-12-26',
    titleZh: '全局生命周期修复：彻底杜绝切 Tab 与后台续播及轮询泄漏',
    titleEn: 'Global Lifecycle Fixes: Stop Background Playback & Polling Leaks',
    highlightsZh: [
      '修复在事件/录像时间轴播放视频时切换底部导航栏 Tab 或退到后台后，画面与声音仍在后台继续播放的问题；并对异步加载中的视频加了可见性门禁。',
      '修复实时监控列表切离 Tab、打开全屏或锁屏退后台后，网格快照轮询、网格硬解解码器与屏幕常亮锁未及时释放的耗电问题。',
      '全屏实时播放器退后台/锁屏时自动断开流媒体并释放常亮锁，后台挂起系统状态 WebSocket 并在回到前台后自动探测恢复 LAN/WAN 连接。',
    ],
    highlightsEn: [
      'Fixed event and timeline videos continuing to play video and audio after switching tabs or backgrounding the app, with a visibility guard for in-flight media loads.',
      'Fixed live camera grid cards keeping 1.5s snapshot polling, hardware decoders, and screen wakelocks active when switching away, opening fullscreen, or locking the screen.',
      'Fullscreen live streams and wakelocks now release immediately in the background, while system pulse WebSockets suspend and LAN/WAN routing automatically recovers on resume.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.42',
    date: '2026-12-26',
    titleZh: '7 种全球语言支持与静默无打扰更新体验',
    titleEn: '7 Global Languages & Quiet Non-Intrusive Updates',
    highlightsZh: [
      '新增繁體中文、日本語、Deutsch、Français、Español 五套完整翻译（共支持 7 种语言），设置页语言切换升级为 Material 3 下拉选择器。',
      '更新检查改为后台静默角标提醒，取消启动自动弹窗打扰；新增「启动时自动检查更新」开关（纯内网可彻底关闭实现零外网请求）。',
      '预留商店分发编译开关（AGUET_ENABLE_UPDATER=false），完善中英文开源文档与手机/平板实机预览截图。',
    ],
    highlightsEn: [
      'Added full translations for Traditional Chinese, Japanese, German, French, and Spanish (7 languages total) with a new Material 3 dropdown language selector.',
      'Switched startup update checks to a quiet Settings badge with zero interrupting popups, and added an Auto-check updates on startup toggle for offline/LAN-only setups.',
      'Added a compile-time AGUET_ENABLE_UPDATER flag for store builds and updated bilingual README docs with phone & tablet screenshots.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.41',
    date: '2026-12-26',
    titleZh: '修复公网录像播放超时与本地代理报错透传',
    titleEn: 'Fix WAN Recording Playback Timeout & Proxy Error Reporting',
    highlightsZh: [
      '录像时间轴（5 分钟长片段）在公网下改为直连 Frigate 分片 HLS VOD 流，秒开且自由拖动不再触发单文件转码超时。',
      '补齐播放器运行时自动降级机制：单文件转码或无损封装流在拉流阶段遇到 502/超时时，自动无缝回退至 HLS VOD 重试。',
      '本地回环代理透传真实上游错误原因，不再把内部 127.0.0.1 随机端口地址暴露在错误提示中。',
    ],
    highlightsEn: [
      'Multi-minute recording timeline chunks now stream directly via segmented Frigate HLS VOD on both LAN and WAN instead of timing out on single-file transcoding.',
      'Added runtime fallback so direct clip streams automatically downgrade to HLS VOD if upstream returns 502 or times out after HEAD probing.',
      'Replaced raw internal 127.0.0.1 loopback proxy URLs in playback errors with clear upstream diagnostics.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.40',
    date: '2026-12-26',
    titleZh: '双视图精简与滚动「近 24 小时」时间轴',
    titleEn: 'Dual-Tab Events & Rolling Trailing 24h Timeline',
    highlightsZh: [
      '移除冗余的「审核」标签页，事件与回放顶部精简为「事件 ｜ 录像」双视图。',
      '时间轴默认改为滚动「近 24 小时（过去 24h → 现在）」，无缝跨越昨今两天且彻底消除未发生的未来空白时段。',
      '时间轴图例改用主题自适应色点，列表移动图标同步优化。',
    ],
    highlightsEn: [
      'Removed the redundant Review tab to keep Events & Playback focused on Events and Recordings.',
      'Changed the default timeline window to a rolling trailing 24 hours (now - 24h to now), seamlessly spanning yesterday and today with zero future blank space.',
      'Updated timeline legend dots to match the active theme color and refined motion icons.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.39',
    date: '2026-12-26',
    titleZh: '修复录像时间轴 404 并重做连续拖动回看',
    titleEn: 'Fix Recordings 404 & Interactive Continuous Timeline',
    highlightsZh: [
      '修复 Frigate 0.16+ 录像汇总接口路径变更导致的 404 错误（/recordings/summary）并自动透传本地时区，兼容旧版自动回退。',
      '全新录像时间轴：吸顶固定播放器（平板双栏布局）、支持 24h/6h/1h 可拖动缩放连续标尺、录像覆盖与活动高亮色带、-30s/+30s/上下段快捷跳转与「仅看活动」筛选。',
      '事件详情页新增「回看上下文」按钮，一键跳转时间轴精确时间点自由前后拖动查看。',
    ],
    highlightsEn: [
      'Fixed Frigate 0.16+ recordings summary 404 (/recordings/summary) with local timezone support and legacy fallback.',
      'Redesigned Recording Timeline with sticky player (two-pane on tablets), draggable 24h/6h/1h continuous ruler, activity highlights, -30s/+30s/Prev/Next controls, and activity-only filtering.',
      'Added a Timeline jump button in Event Detail to inspect full recording context around any event.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.38',
    date: '2026-12-26',
    titleZh: '首页服务器 Emoji 图标去底框',
    titleEn: 'Clean Borderless Server Emoji in Live Header',
    highlightsZh: [
      '首页左上角服务器 Emoji 图标移除外层圆/方背景底框，直接裸显更清爽。',
    ],
    highlightsEn: [
      'Removed the background container behind the server profile emoji in the Live header for a cleaner look.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.37',
    date: '2026-12-26',
    titleZh: '恢复首页服务器自定义图标展示',
    titleEn: 'Restore Server Profile Icon on Live Header',
    highlightsZh: [
      '已配置服务器时，首页左上角恢复展示服务器档案中选择的自定义图标；未配置状态、平板侧边栏与关于页保留纯圆品牌 Logo。',
    ],
    highlightsEn: [
      'Restored each server profile\'s custom icon in the Live screen header while keeping the circular brand logo in the tablet rail, empty state, and About page.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.36',
    date: '2026-12-26',
    titleZh: '圆形无边框 Logo 与应用内一键检查升级',
    titleEn: 'Circular Brand Logo & In-App Self-Update',
    highlightsZh: [
      '品牌 Logo 改为纯圆无边框造型并微调视觉缩放，彻底告别方形灰框。',
      '新增应用内版本检查与温和更新提示，设置 Tab 自动展示小红点徽标。',
      '支持手动点击「立即下载升级」，自动局域网加速下载并调起 Android 系统安装器，免去反复传包。',
      '支持自定义更新源（兼容静态 latest.json 与 GitHub Releases API）。',
    ],
    highlightsEn: [
      'Refined brand logo into a clean borderless circle with balanced optical zoom.',
      'Added non-intrusive update check & Settings badge when a newer release is available.',
      'Added manual Download & Upgrade with progress bar, LAN acceleration, and native Android APK installer.',
      'Supports custom update source URLs (static latest.json or GitHub Releases API).',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.35',
    date: '2026-12-26',
    titleZh: '品牌视觉统一与版本更新日志',
    titleEn: 'Brand Icon & In-App Changelog',
    highlightsZh: [
      '首页左上角与平板侧边栏统一替换为 Aguet 自有品牌图标。',
      '设置页新增「关于 Aguet」卡片，实时显示应用版本号与构建号。',
      '新增「更新日志」页面，随时回顾各版本新特性与问题修复。',
    ],
    highlightsEn: [
      'Replaced top-left app bar and tablet rail icons with Aguet\'s custom brand icon.',
      'Added an About Aguet card in Settings showing live version and build number.',
      'Added a dedicated Changelog screen to browse release history in-app.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.34',
    date: '2026-12-26',
    titleZh: '事件片段无音轨识别与音频稳定性优化',
    titleEn: 'Clip Audio Track Detection & Reliability',
    highlightsZh: [
      '事件播放器（含全屏）新增音轨状态识别：片段无音轨时自动灰显喇叭并提示「该片段无音轨」。',
      '真实音轨绑定就绪后自动重申音量状态，减少部分机型偶发静音问题。',
    ],
    highlightsEn: [
      'Event clip player (including fullscreen) detects missing audio tracks, dims the speaker icon, and shows a clear hint.',
      'Re-asserts playback volume once real audio tracks are bound for consistent Android audio.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.33',
    date: '2026-12-24',
    titleZh: '事件与审核列表无限分页加载',
    titleEn: 'Paginated Events & Review Feeds',
    highlightsZh: [
      '突破事件与 Review 列表单次 60 条上限，支持滚动自动加载更多历史记录。',
      '「全部时间」筛选准确透传查询下界，翻阅多天历史事件更流畅。',
    ],
    highlightsEn: [
      'Added cursor-based infinite pagination for Events and Review feeds beyond the initial 60 items.',
      'Anchored time-range bounds cleanly when loading older pages across multi-day history.',
    ],
  ),
  AppChangelogEntry(
    version: '0.4.0',
    date: '2026-12-20',
    titleZh: '局域网摄像头接入与 Frigate 配置中心',
    titleEn: 'LAN Camera Provisioning & Config Studio',
    highlightsZh: [
      '支持局域网 ONVIF 自动发现与 RTSP 主/子码流检测，一键联动写入 go2rtc 与 Frigate 配置。',
      '新增模块化配置中心与原始 YAML 编辑器，完整覆盖校验、差异确认与保存重启流程。',
      '支持 PTZ 云台方向与预设位控制。',
    ],
    highlightsEn: [
      'Added LAN ONVIF discovery and RTSP stream probing wired into go2rtc and Frigate camera config.',
      'Launched Config Studio with visual forms, raw YAML editor, validation, diff preview, and safe save/restart.',
      'Added PTZ pan/tilt/zoom and preset controls.',
    ],
  ),
  AppChangelogEntry(
    version: '0.3.0',
    date: '2026-12-18',
    titleZh: '事件回放、时间轴与外网 1080p 极速片段',
    titleEn: 'Events Playback, Timeline & Fast WAN Clips',
    highlightsZh: [
      '支持事件/Review 列表多维筛选、检测框快照、全屏沉浸式片段回放与倍速控制。',
      '内置录像时间轴回放，支持 LAN 原画直拷与 WAN 1080p 按需转码极速起播。',
      '预留飞书等外部通知渠道配置与 aguet:// Deep Link 直达事件详情。',
    ],
    highlightsEn: [
      'Built Events & Review feeds with multi-filters, annotated snapshots, fullscreen clip player, and speed controls.',
      'Added recording timeline playback with instant LAN remux and WAN 1080p faststart delivery.',
      'Added external notification channel settings and aguet:// deep links.',
    ],
  ),
  AppChangelogEntry(
    version: '0.2.0',
    date: '2026-12-16',
    titleZh: '多画面实时监控与智能流媒体引擎',
    titleEn: 'Live Multi-Camera Grid & Adaptive Streaming',
    highlightsZh: [
      '支持手机/平板响应式网格与列表视图、摄像头自定义排序、同 IP 多目设备智能合并切换。',
      '实现内网 WebRTC / RTSP 低延迟与外网 MSE/HLS 自动分级播放，外网默认模糊待机省流量。',
      '支持冷启动本地帧缓存秒开（SWR）与 /ws 实时移动检测高亮。',
    ],
    highlightsEn: [
      'Added responsive live grid/list layouts, drag reordering, and same-IP multi-lens camera grouping.',
      'Built adaptive streaming ladder (LAN WebRTC/RTSP, WAN MSE/HLS) with WAN blurred standby.',
      'Added cold-start frame caching and real-time /ws motion/object state updates.',
    ],
  ),
  AppChangelogEntry(
    version: '0.1.0',
    date: '2026-12-15',
    titleZh: 'Material 3 基础架构与内外网自动路由',
    titleEn: 'Material 3 Foundation & LAN/WAN Routing',
    highlightsZh: [
      '采用 Material 3 与 Android 12+ 动态取色，支持深浅色、中英双语与平板双栏自适应布局。',
      '支持多 Frigate 服务器档案、HTTPS 自签名证书 TOFU 指纹校验与 JWT 自动续签。',
      '默认 300ms 零定位权限内外网自动探测切换，并支持系统脉搏监控与单镜头实时开关。',
    ],
    highlightsEn: [
      'Crafted Material 3 UI with Dynamic Color, Dark/Light themes, EN/ZH localization, and tablet two-pane layouts.',
      'Implemented multi-server profiles, HTTPS TOFU certificate pinning, and JWT session management.',
      'Built zero-location-permission 300ms LAN/WAN auto-routing and live camera runtime switches.',
    ],
  ),
];
