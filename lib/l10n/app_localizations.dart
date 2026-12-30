import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/models/app_preferences.dart';
import 'translations/translations_de.dart';
import 'translations/translations_es.dart';
import 'translations/translations_fr.dart';
import 'translations/translations_ja.dart';
import 'translations/translations_zh_hant.dart';

class AppLocalizations {
  const AppLocalizations(this.locale);

  final Locale locale;

  static const supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale('ja'),
    Locale('de'),
    Locale('fr'),
    Locale('es'),
  ];

  static const Map<String, Map<String, String>> _translationsByLocale = {
    'zh_Hant': kTranslationsZhHant,
    'ja': kTranslationsJa,
    'de': kTranslationsDe,
    'fr': kTranslationsFr,
    'es': kTranslationsEs,
  };

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) {
    final result = Localizations.of<AppLocalizations>(context, AppLocalizations);
    assert(result != null, 'AppLocalizations not found in widget tree.');
    return result!;
  }

  String get _localeKey {
    final lang = locale.languageCode.toLowerCase();
    if (lang == 'zh') {
      final script = locale.scriptCode?.toLowerCase() ?? '';
      final country = locale.countryCode?.toUpperCase() ?? '';
      if (script == 'hant' ||
          country == 'TW' ||
          country == 'HK' ||
          country == 'MO') {
        return 'zh_Hant';
      }
      return 'zh';
    }
    return lang;
  }

  bool get isZh => locale.languageCode.toLowerCase().startsWith('zh');

  String _t(String en, String zh) {
    final key = _localeKey;
    if (key == 'en') return en;
    if (key == 'zh') return zh;
    return _translationsByLocale[key]?[en] ?? en;
  }

  String _tf(String en, String zh, Map<String, String> params) {
    var result = _t(en, zh);
    params.forEach((k, v) {
      result = result.replaceAll('{$k}', v);
    });
    return result;
  }

  String languageDisplayName(AppLanguagePreference pref) => switch (pref) {
        AppLanguagePreference.system => settingsLanguageSystem,
        AppLanguagePreference.en => 'English',
        AppLanguagePreference.zh => '简体中文',
        AppLanguagePreference.zhHant => '繁體中文',
        AppLanguagePreference.ja => '日本語',
        AppLanguagePreference.de => 'Deutsch',
        AppLanguagePreference.fr => 'Français',
        AppLanguagePreference.es => 'Español',
      };

  String get appName => 'Aguet';
  String get appTagline => _t(
        'Native Material 3 client for Frigate NVR',
        'Frigate NVR 原生 Material 3 客户端',
      );

  // Common actions
  String get actionCancel => _t('Cancel', '取消');
  String get actionSave => _t('Save', '保存');
  String get actionDelete => _t('Delete', '删除');
  String get actionRetry => _t('Retry', '重试');
  String get actionRefresh => _t('Refresh', '刷新');
  String get actionConnect => _t('Connect', '连接');
  String get actionAdd => _t('Add', '添加');
  String get actionEdit => _t('Edit', '编辑');
  String get actionClose => _t('Close', '关闭');
  String get actionTrust => _t('Trust & Continue', '信任并继续');
  String get actionTestConnection => _t('Test Connection', '测试连接');
  String get testingConnection => _t('Testing...', '测试中...');
  String get testSuccessPrefix => _t('Connected', '连接成功');
  String get testAuthFailed => _t(
        'Server reachable, but login failed. Please check username and password.',
        '服务器可达，但登录鉴权失败，请检查用户名和密码。',
      );
  String get testCertDeclined => _t(
        'TLS certificate was not trusted.',
        '未信任该服务器的自签名证书。',
      );
  String get testUnreachable => _t(
        'Unable to reach server.',
        '无法连接到服务器，请检查地址和网络。',
      );

  // Primary navigation
  String get navLive => _t('Live', '实时');
  String get navEvents => _t('Events', '事件');
  String get navCameras => _t('Cameras', '摄像头');
  String get navSettings => _t('Settings', '设置');

  // Network / Route badges
  String get statusUnconfigured => _t('No Server', '未连接');
  String get statusProbing => _t('Probing...', '探测中...');
  String get statusLan => _t('LAN', '内网');
  String get statusWan => _t('WAN', '外网');
  String get statusOffline => _t('Offline', '离线');
  String get statusUntrustedCert => _t('Verify Cert', '需确认证书');
  String get statusAuthRequired => _t('Auth Failed', '鉴权失败');

  // Route preference
  String get routeAuto => _t('Auto', '自动');
  String get routeForceLan => _t('Force LAN', '仅内网');
  String get routeForceWan => _t('Force WAN', '仅外网');

  // Live screen
  String get liveTitle => _t('Live View', '实时监控');
  String get liveHeroTitle =>
      _t('Ready to watch over your Frigate NVR', '准备好接入你的 Frigate NVR');
  String get liveHeroSubtitle => _t(
        'Add your Frigate server profile (e.g. https://192.168.x.x:8971) to enable automatic LAN/WAN switching, TLS fingerprint verification, and live system telemetry.',
        '添加你的 Frigate 服务器档案（如 https://192.168.x.x:8971），即可体验内外网自动切换、自签名证书指纹信任与实时状态控制。',
      );
  String get liveAddServerCta => _t('Add Frigate Server', '添加 Frigate 服务器');
  String get liveManageServers => _t('Manage Servers', '管理服务器');
  String get liveSystemPulseCta => _t('System Pulse', '系统状态');
  String get liveStreamingStrategyTitle =>
      _t('Adaptive Streaming Ladder', '智能分级流媒体策略');
  String get liveStreamingStrategyDesc => _t(
        'LAN prefers low-latency go2rtc WebRTC; WAN gracefully falls back to MSE / HLS with RTSP backup.',
        '内网优先 go2rtc WebRTC 超低延迟，外网自动降级 MSE / HLS，并保留 RTSP 回退。',
      );
  String get livePreviewSlot => _t('Camera Slot', '画面占位');
  String get liveAdaptiveGridHint => _t('Adaptive grid columns', '当前自适应列数');
  String get liveNoCameras => _t(
        'Connected to Frigate, but no cameras are configured yet.',
        '已连接到 Frigate，但当前尚未配置任何摄像头。',
      );
  String get liveCameraStreamReady => _t(
        'Video playback engine lands in Phase 2. Quick runtime controls are live below.',
        '视频流播放引擎将在 Phase 2 接入，下方已可实时切换运行状态。',
      );

  // Quick camera toggles
  String get toggleDetect => _t('AI Detection', 'AI 目标检测');
  String get toggleDetectDesc => _t(
        'Identify people, cars & pets and create events',
        '识别画面中的人、车、宠物并生成事件',
      );
  String get toggleRecord => _t('Recordings', '视频录制');
  String get toggleRecordDesc => _t(
        'Save event video clips and timeline recordings',
        '保存事件回放视频与历史时间轴录像',
      );
  String get toggleSnapshots => _t('Snapshots', '事件快照');
  String get toggleSnapshotsDesc => _t(
        'Capture a still image when an object is detected',
        '识别到目标时单独抓拍高清静态图片',
      );
  String get toggleMotion => _t('Motion Detection', '移动侦测');
  String get toggleMotionDesc => _t(
        'Detect pixel movement to trigger AI detection',
        '监测画面动态变化，作为 AI 检测的前置触发',
      );
  String get toggleEnabled => _t('Enabled', '启用');
  String get toggleFailed => _t('Failed to update camera setting', '更新摄像头开关失败');

  // Events screen
  String get eventsTitle => _t('Events & Timeline', '事件与回放');
  String get eventsEmptyTitle =>
      _t('Review & Timeline Workspace', '事件审阅与录像时间轴');
  String get eventsEmptyDesc => _t(
        'Filter detections by camera and object label, scrub recordings on an interactive timeline, and jump directly from Feishu / webhook deep links.',
        '支持按摄像头与检测对象筛选事件、时间轴拖动回放录像，以及通过飞书/Webhook Deep Link 直达回放。',
      );
  String get eventsTimelinePaneTitle =>
      _t('Timeline Preview Pane', '时间轴双栏预览区');
  String get eventsTimelinePaneDesc => _t(
        'On tablet screens (>= 840dp), Aguet automatically presents the event stream and recording player side-by-side.',
        '在平板大屏（>= 840dp）下，Aguet 自动启用左事件列表、右录像回放双栏布局。',
      );

  // Cameras screen
  String get camerasTitle => _t('Cameras', '摄像头管理');
  String get camerasOnboardingTitle =>
      _t('Connect to Frigate First', '请先连接 Frigate 服务器');
  String get camerasOnboardingDesc => _t(
        'Once connected, you can toggle camera switches, scan LAN ONVIF devices, or add RTSP streams.',
        '连接服务器后，可管理已接入摄像头的开关状态、扫描局域网 ONVIF 设备或手动添加 RTSP 码流。',
      );
  String get camerasGo2rtcBadge => _t('go2rtc restream by default', '默认启用 go2rtc 中转');
  String get camerasPtzBadge => _t('Optional ONVIF PTZ', '支持可选 ONVIF 云台');

  // Settings screen
  String get settingsTitle => _t('Settings & System', '设置与系统');
  String get settingsAppearanceSection => _t('Appearance & Language', '外观与语言');
  String get settingsThemeMode => _t('Theme Mode', '深浅色模式');
  String get settingsThemeSystem => _t('Auto', '自动');
  String get settingsThemeLight => _t('Light', '浅色');
  String get settingsThemeDark => _t('Dark', '深色');
  String get settingsDynamicColor =>
      _t('Material You Dynamic Color', 'Material You 动态取色');
  String get settingsDynamicColorDesc => _t(
        'Match Android 12+ wallpaper palette (falls back to Slate Blue when unavailable).',
        '跟随 Android 12+ 系统壁纸动态取色（不支持或关闭时使用冷灰蓝主题）。',
      );
  String get settingsLanguage => _t('Language', '界面语言');
  String get settingsLanguageSystem => _t('Follow System', '跟随系统');
  String get settingsLanguageZh => '简体中文';
  String get settingsLanguageEn => 'English';

  String get settingsFrigateSection => _t('Frigate & Infrastructure', 'Frigate 与基础设施');
  String get settingsServersTitle =>
      _t('Server Profiles & LAN/WAN Routing', '服务器档案与内外网切换');
  String get settingsServersDesc => _t(
        'Multi-server profiles, HTTPS TOFU fingerprint verification, JWT auth, and 300ms LAN probing.',
        '多服务器档案、HTTPS 自签名指纹信任、8971 JWT 登录与 300ms 内外网无感切换。',
      );
  String get settingsConfigStudioTitle => _t('Frigate Config Studio', 'Frigate 配置中心');
  String get settingsConfigStudioDesc => _t(
        'Visual forms (config/cameras, config/global) + raw YAML editor with online validation and safe restart.',
        '模块化可视化表单 + 原始 YAML 编辑器，支持在线校验、差异确认与安全重启。',
      );
  String get settingsNotificationsTitle =>
      _t('External Notifications & Deep Links', '外部通知与直达链接');
  String get settingsNotificationsDesc => _t(
        'Reserved Feishu / Webhook bridge configuration and aguet:// event deep links.',
        '预留飞书 / Webhook 外部通知桥接配置与 aguet:// 事件直达链接。',
      );
  String get settingsSystemPulseTitle =>
      _t('System Pulse & Quick Toggles', '系统状态与快捷开关');
  String get settingsSystemPulseDesc => _t(
        'Detectors, storage, CPU/memory metrics, and instant camera detect/record/snapshot toggles.',
        '探测器、存储与资源监控，以及单摄像头检测/录制/快照实时开关。',
      );

  // Server Profiles screen
  String get serversTitle => _t('Server Profiles', '服务器档案');
  String get serversEmptyTitle => _t('No Frigate servers yet', '还没有添加 Frigate 服务器');
  String get serversEmptyDesc => _t(
        'Create a server profile with your LAN URL (and optional WAN URL). Passwords and JWT tokens stay inside Android Keystore.',
        '添加包含内网地址（及可选外网地址）的服务器档案。密码与 JWT 会话仅存于 Android Keystore 安全存储中。',
      );
  String get serverFormAddTitle => _t('Add Server Profile', '新建服务器档案');
  String get serverFormEditTitle => _t('Edit Server Profile', '编辑服务器档案');
  String get serverNameLabel => _t('Profile Name', '档案名称');
  String get serverNameHint => _t('e.g. Home Frigate', '例如：家里 Frigate');
  String get serverEmojiLabel => _t('Server Icon', '服务器图标');
  String get liveSwitchToGridView => _t('Grid View', '切换为宫格视图');
  String get liveSwitchToListView => _t('List View', '切换为列表视图');
  String get liveViewOptionsTooltip => _t('View Options', '视图选项');
  String get serverLanUrlLabel => _t('LAN URL', '内网地址');
  String get serverLanUrlHint => 'https://192.168.1.100:8971';
  String get serverWanUrlLabel => _t('WAN URL (Optional)', '外网地址（可选）');
  String get serverWanUrlHint => 'https://frigate.example.com';
  String get serverFallbackWanUrlLabel =>
      _t('Fallback WAN URL (Optional)', '备用外网地址（可选）');
  String get serverFallbackWanUrlHint => 'https://backup.example.com';
  String get serverFallbackWanUrlHelper => _t(
        'Used automatically if the primary WAN URL (or its 3xx redirect target) is unreachable.',
        '当主外网地址（或其 3xx 动态跳转目标）不可达时自动切换至此地址。',
      );
  String get statusWanFallback => _t('WAN 2', '备用外网');
  String get serverUsernameLabel => _t('Username', '用户名');
  String get serverUsernameHint => 'admin';
  String get serverPasswordLabel => _t('Password', '密码');
  String get serverPasswordHint => _t('Leave empty to keep unchanged', '留空则保持原密码不变');
  String get serverRoutePrefLabel => _t('Network Routing Policy', '内外网路由策略');
  String get serverProbeTimeoutLabel => _t('LAN Probe Timeout (ms)', '内网探测超时（毫秒）');
  String get serverEnableSsidHint => _t('Optional Wi-Fi SSID Hint', '启用 Wi-Fi SSID 辅助匹配（可选）');
  String get serverEnableSsidHintDesc => _t(
        'Zero-permission 300ms probing is always active. Enable only if you want SSID hints (requires Android location permission).',
        '默认零定位权限 300ms 探测已开启；仅在需要按家庭 Wi-Fi 名称优先时开启（Android 需授权定位）。',
      );
  String get serverLanSsidsLabel => _t('Home Wi-Fi SSIDs (comma-separated)', '家庭 Wi-Fi 名称（逗号分隔）');
  String get serverTrustedCertLabel => _t('Trusted TLS Certificate', '已信任的 TLS 证书');
  String get serverCertVerifiedShort => _t('Cert verified', '证书已信任');
  String get serverReconnectAction => _t('Reconnect', '重新连接');
  String get serverConnectedLabel => _t('Connected', '已连接');
  String get serverStandbyLabel => _t('Standby', '待命');
  String get pressBackAgainToExit =>
      _t('Press back again to exit Aguet', '再按一次返回退出 Aguet');
  String get serverClearCert => _t('Clear Fingerprint', '清除指纹');
  String get serverFieldRequired => _t('Required', '不能为空');
  String get serverInvalidUrl => _t('Enter a valid http(s):// URL', '请输入有效的 http:// 或 https:// 地址');
  String get serverActiveBadge => _t('Active', '当前使用');
  String get serverSetActive => _t('Switch to Server', '切换到此服务器');
  String get serverDeleteConfirmTitle => _t('Delete Server Profile?', '删除此服务器档案？');
  String get serverDeleteConfirmDesc => _t(
        'Saved credentials and trusted certificate fingerprint for this server will also be removed.',
        '该服务器保存的凭据与已信任的证书指纹也会一并清除。',
      );

  // TLS TOFU dialog
  String get tofuTitle => _t('Verify Self-Signed Certificate', '确认自签名证书指纹');
  String get tofuSubtitle => _t(
        'This Frigate server presented an untrusted HTTPS certificate. Verify its SHA-256 fingerprint before trusting it for future connections.',
        '该 Frigate 服务器使用了未受系统信任的 HTTPS 证书（例如 Frigate 默认自签名证书）。请核对 SHA-256 指纹后决定是否持久化信任。',
      );
  String get tofuHost => _t('Host', '主机');
  String get tofuSubject => _t('Subject', '主体');
  String get tofuIssuer => _t('Issuer', '签发者');
  String get tofuValidity => _t('Validity', '有效期');
  String get tofuFingerprint => _t('SHA-256 Fingerprint', 'SHA-256 指纹');

  // System Pulse screen
  String get systemPulseTitle => _t('System Pulse', '系统状态监控');
  String get systemNoConnection => _t(
        'Connect to a Frigate server to inspect detectors, storage, CPU/GPU telemetry, and camera controls.',
        '连接 Frigate 服务器后，可查看探测器推理耗时、存储容量、CPU/内存负载与摄像头实时开关。',
      );
  String get systemOverviewSection => _t('Server Telemetry', '服务器概览');
  String get systemVersion => _t('Frigate Version', 'Frigate 版本');
  String get systemUptime => _t('Uptime', '运行时长');
  String get systemRoute => _t('Active Route', '当前链路');
  String get systemLatency => _t('Probe Latency', '探测延迟');
  String get systemCpuMem => _t('System CPU / RAM', '系统 CPU / 内存');
  String get systemDetectorsSection => _t('Detectors', 'AI 探测器');
  String get systemNoDetectors => _t('No detector telemetry reported.', '暂无探测器指标。');
  String get systemInferenceSpeed => _t('Inference', '推理耗时');
  String get systemStorageSection => _t('Storage Volumes', '存储卷');
  String get systemNoStorage => _t('No storage mounts reported.', '暂无存储挂载信息。');
  String get systemCamerasSection => _t('Camera Quick Controls', '摄像头快捷控制');

  String get phaseLabelPrefix => _t('Roadmap', '规划阶段');
  String get phase1Badge => 'Phase 1';
  String get phase2Badge => 'Phase 2';
  String get phase3Badge => 'Phase 3';
  String get phase4Badge => 'Phase 4';
  String get activeBadge => _t('Live', '已就绪');

  // Phase 2: Streaming, Same-IP Multi-Channel Merge & Fullscreen Player
  String get mergeSameIpTitle => _t('Merge Same-IP Cameras', '合并同 IP 多通道摄像头');
  String get mergeSameIpDesc => _t(
        'Combine dual-lens or multi-channel cameras sharing one IP into a single card with a quick channel switcher.',
        '将共享同一设备 IP 的双目/多通道摄像头合二为一显示，并在卡片与全屏页提供快捷镜头切换。',
      );
  String get mergeTooltipMerged =>
      _t('Same-IP cameras merged (tap to tile all)', '已开启同 IP 合并（点击全部平铺）');
  String get mergeTooltipTiled =>
      _t('All cameras tiled (tap to merge same-IP)', '当前全部平铺（点击合并同 IP 镜头）');
  String get menuSplitGroup => _t('Split into separate cards', '拆分为独立卡片');
  String get menuMergeGroup => _t('Merge same-IP channels', '合并同 IP 多通道');
  String get menuOpenFullscreen => _t('Open Fullscreen', '全屏查看');
  String get streamModeAuto => _t('Auto', '自动');
  String get streamModeWebRtc => 'WebRTC';
  String get streamModeMse => 'MSE';
  String get streamModeRtsp => 'RTSP';
  String get streamModeSnapshot => _t('Snapshot', '快照');
  String get streamQualityHd => _t('HD', '高清');
  String get streamQualitySub => _t('SD', '流畅');
  String get streamConnecting => _t('Connecting stream...', '正在建立实时流...');
  String get streamFallbackHint => _t('Switched to fallback stream', '已自动切换备用流');
  String get motionActiveBadge => _t('Motion', '移动中');
  String get snapshotSavedHint => _t('Snapshot refreshed', '已刷新最新画面');
  String get audioMute => _t('Mute', '静音');
  String get audioUnmute => _t('Unmute', '取消静音');
  String get clipNoAudioTrack => _t('No audio track in this clip', '该片段无音轨');
  String get toggleOrientation => _t('Rotate Screen', '横竖屏切换');
  String get fullscreenControlsHint =>
      _t('Pinch to zoom · Tap to toggle controls', '双指缩放 · 轻点隐藏/显示控制栏');
  String get fullscreenSettingsTooltip =>
      _t('Stream & Camera Settings', '播放与摄像头设置');
  String get fullscreenStreamSection => _t('Video Stream', '视频流设置');
  String get fullscreenQualityLabel => _t('Quality', '清晰度');
  String get fullscreenTransportLabel => _t('Transport Mode', '传输模式');
  String get fullscreenActiveLinkLabel => _t('Active Link', '当前链路');
  String get fullscreenReconnectStream =>
      _t('Reconnect Live Stream', '重新连接实时流');
  String get fullscreenSnapshotDegraded =>
      _t('Snapshot fallback', '已降级为快照');
  String get fullscreenCameraSwitchesSection =>
      _t('Camera Switches', '摄像头运行开关');
  String get liveWsConnected => _t('Live WS', '实时推送');
  String get liveGridLiveMode => _t('Live Stream in Grid', '网格内直接播放视频流');
  String get liveGridLiveModeDesc => _t(
        'Off uses ultra-lightweight live snapshots in the grid and full WebRTC/MSE in fullscreen.',
        '关闭时网格采用极省资源的实时快照，点进全屏即启 WebRTC / MSE 低延迟视频流。',
      );
  String get wanTapToPlay => _t('Tap to preview (WAN)', '外网模式 · 点击播放预览');

  // Phase 3: Events, Review, Recording Timeline & Notification Channels
  String get eventsTabEvents => _t('Events', '事件');
  String get eventsTabReview => _t('Review', '审核');
  String get eventsTabTimeline => _t('Timeline', '录像');
  String get filterAllCameras => _t('All Cameras', '全部摄像头');
  String get filterAllLabels => _t('All Objects', '全部目标');
  String get filterTimeToday => _t('Today', '今天');
  String get filterTime24h => _t('24h', '近24小时');
  String get filterTime7d => _t('7 Days', '近7天');
  String get filterTimeAll => _t('All', '全部');
  String get filterUnreviewed => _t('Unreviewed', '仅未审核');
  String get filterAlertsOnly => _t('Alerts', '仅警报');
  String get filterRetainedOnly => _t('Starred', '仅保留');
  String get eventsNoMatchesTitle => _t('No events found', '暂无符合条件的事件');
  String get eventsNoMatchesDesc => _t(
        'Try broadening the time range or clearing camera and object filters.',
        '可以放宽时间范围，或清除摄像头与目标筛选条件后再试。',
      );
  String get eventsLoadingMore => _t('Loading older items...', '正在加载更早记录...');
  String get eventsLoadMoreAction => _t('Load more', '加载更多');
  String get eventsLoadMoreFailed =>
      _t('Failed to load more', '加载更早记录失败');
  String eventsAllLoadedCount(int count) =>
      _tf('All {count} items loaded', '已加载全部 {count} 条记录', {'count': '$count'});
  String get reviewsEmptyTitle => _t('All caught up', '暂无待审核动态');
  String get reviewsEmptyDesc => _t(
        'No Frigate review items match your current filter.',
        '当前筛选条件下没有新的 Frigate 审核记录。',
      );
  String get markReviewed => _t('Mark Reviewed', '标为已读');
  String get markAllReviewed => _t('Mark all reviewed', '全部标为已读');
  String get reviewSeverityAlert => _t('Alert', '警报');
  String get reviewSeverityDetection => _t('Detection', '检测');
  String get reviewedBadge => _t('Reviewed', '已读');
  String get eventRetain => _t('Retain', '永久保留');
  String get eventRetained => _t('Retained', '已保留');
  String get eventDeleteTitle => _t('Delete Event?', '删除此事件？');
  String get eventDeleteDesc => _t(
        'This permanently deletes the event record, snapshot, and clip from Frigate.',
        '将从 Frigate 服务器永久删除该事件记录、抓拍图与录像片段，且无法恢复。',
      );
  String get eventClipTab => _t('Clip', '视频片段');
  String get eventSnapshotTab => _t('Snapshot', '标注抓拍');
  String get eventMediaVideo => _t('Video', '视频');
  String get eventMediaPhoto => _t('Photo', '图片');
  String get eventNoClipHint =>
      _t('No recorded clip available for this event.', '该事件暂无关联录像片段。');
  String get eventShowBbox => _t('Bounding box', '显示识别框');
  String get eventOpenCamera => _t('Open Live', '查看实时画面');
  String get eventCopyDeepLink => _t('Copy Deep Link', '复制直达链接');
  String get eventDeepLinkCopied =>
      _t('Deep link copied to clipboard', '已复制 aguet:// 事件直达链接');
  String get eventNotFound => _t('Event not found', '未找到该事件记录');
  String get clipPlaybackError =>
      _t('Unable to play this video clip.', '暂时无法播放该视频片段');
  String get playbackSpeedLabel => _t('Playback', '倍速播放');
  String get clipQuality1080p => '1080p';
  String get clipQualityOriginal => _t('Orig', '原画');
  String get timelineSelectCamera => _t('Camera', '摄像头');
  String get timelineNoRecordings =>
      _t('No recordings available for this camera.', '该摄像头暂无录像归档。');
  String get timelineSelectHourHint =>
      _t('Tap any highlighted hour bar to jump straight into playback.', '点击任意高亮时段柱条即可直接定位回放。');
  String get timelineHourSegments => _t('Recorded Segments', '该时段录像片段');
  String get timelinePlayingWindow => _t('Playing window', '正在回放时段');
  String get timelineActivityLegend =>
      _t('Blue: Recorded · Amber: Motion/Objects', '蓝色：已有录像 · 琥珀色：移动/目标活跃');
  String get notificationsTitle => _t('Notification Channels', '通知渠道与推送桥接');
  String get notificationsIntro => _t(
        'Configure Feishu Bot or custom Webhook endpoints for external server-side push bridges. Cards link straight back into Aguet via aguet://event/<id>.',
        '配置飞书机器人或自定义 Webhook 通道，供外部服务端推送桥接使用。通知卡片支持通过 aguet://event/<id> 一键唤起 Aguet 直达回放。',
      );
  String get notificationsAddChannel => _t('Add Channel', '添加通知渠道');
  String get notificationsEmptyTitle =>
      _t('No notification channels yet', '尚未配置外部通知渠道');
  String get notificationsEmptyDesc => _t(
        'Add a Feishu group robot Webhook or generic JSON Webhook to test cards and export bridge configuration.',
        '添加飞书群机器人 Webhook 或通用 Webhook，即可发送测试告警卡片并导出服务端桥接配置。',
      );
  String get channelTypeFeishu => _t('Feishu Bot', '飞书机器人');
  String get channelTypeWebhook => _t('Custom Webhook', '通用 Webhook');
  String get channelNameLabel => _t('Channel Name', '渠道名称');
  String get channelWebhookUrlLabel => _t('Webhook URL', 'Webhook 地址');
  String get channelSigningSecretLabel =>
      _t('Signing Secret (Optional)', '加签密钥（可选）');
  String get channelCameraFilterLabel =>
      _t('Camera Filter (comma-separated, blank = all)', '监控摄像头过滤（逗号分隔，留空表示全部）');
  String get channelLabelFilterLabel =>
      _t('Object Filter (e.g. person,car)', '目标类型过滤（如 person,car，留空表示全部）');
  String get channelDeepLinkTemplateLabel =>
      _t('Deep Link Template', 'Deep Link 唤起模板');
  String get channelSendTest => _t('Send Test Push', '发送测试卡片');
  String get channelTestSuccess =>
      _t('Test notification delivered!', '测试推送发送成功！');
  String get channelTestFailed => _t('Test push failed', '测试推送失败');
  String get channelCopyBridgeJson =>
      _t('Copy Bridge Config', '复制桥接配置 JSON');
  String get channelBridgeCopied =>
      _t('Bridge configuration copied', '已复制推送桥接配置到剪贴板');
  String get channelEnabled => _t('Enabled', '已启用');
  String get channelDisabled => _t('Paused', '已暂停');
  String get fieldRequired => _t('This field is required', '此项不能为空');
  String get fieldInvalidUrl =>
      _t('Enter a valid http(s) URL', '请输入有效的 http:// 或 https:// 地址');

  // Phase 4: LAN Camera Provisioning & Frigate Config Studio
  String get camerasAddAction => _t('Add', '添加');
  String get camerasManualAddAction => _t('Manual RTSP', '手动添加');
  String get camerasDiscoverSectionTitle =>
      _t('Add New Camera', '添加新摄像头');
  String get camerasDiscoverSectionDesc => _t(
        'Scan your LAN for ONVIF devices automatically, or enter an RTSP URL manually.',
        '自动扫描局域网内支持 ONVIF 的设备，或手动填写 RTSP 地址接入 Frigate。',
      );
  String get camerasScanOnvif => _t('Scan LAN', '扫描局域网');
  String get camerasScanning => _t('Scanning...', '扫描中...');
  String get camerasScanEmpty => _t(
        'No ONVIF cameras responded on this subnet. You can still add any RTSP camera manually.',
        '当前网段未发现响应 ONVIF 的摄像头，可直接点击右侧「手动添加」输入 RTSP 地址。',
      );
  String get camerasDiscoveredTitle => _t('Discovered Devices', '发现的设备');
  String get camerasConfiguredTitle => _t('Connected Cameras', '已接入摄像头');
  String get camerasAdoptAction => _t('Add', '接入');
  String get camerasOnline => _t('Online', '在线');
  String get camerasOffline => _t('Offline', '离线');
  String get camerasPreviewTooltip => _t('Live Preview', '实时预览');
  String get cameraWizardTitle => _t('Add LAN Camera', '添加局域网摄像头');
  String get cameraWizardNameLabel => _t('Camera ID (English / digits / _)', '摄像头标识（英文/数字/下划线）');
  String get cameraWizardNameHint => _t('e.g. front_porch', '例如：front_porch');
  String get cameraWizardBrandLabel => _t('Brand RTSP Preset', '品牌 RTSP 模板');
  String get cameraWizardIpLabel => _t('Camera IP (Quick Fill)', '摄像头局域网 IP（快捷填充）');
  String get cameraWizardUserLabel => _t('Camera Username', '摄像头账号');
  String get cameraWizardPassLabel => _t('Camera Password', '摄像头密码');
  String get cameraWizardApplyPreset => _t('Fill RTSP URLs', '按模板填充 RTSP');
  String get cameraWizardMainRtspLabel => _t('Main Stream RTSP (Record / HD)', '主码流 RTSP（录像 / 高清）');
  String get cameraWizardSubRtspLabel =>
      _t('Sub Stream RTSP (Optional, for Detect)', '子码流 RTSP（可选，用于低负载 AI 检测）');
  String get cameraWizardProbeAction => _t('Test Stream', '探测码流');
  String get cameraWizardProbing => _t('Probing...', '探测中...');
  String get cameraWizardUseGo2rtc => _t('Proxy via go2rtc (Recommended)', '自动托管至 go2rtc（推荐）');
  String get cameraWizardUseGo2rtcDesc => _t(
        'Writes go2rtc.streams + loopback restream so live WebRTC/MSE and recording share a single camera connection.',
        '自动写入 go2rtc.streams 并走本地回环拉流，实时预览与录像共享单路连接更稳定。',
      );
  String get cameraWizardDetectFps => _t('Detect FPS', 'AI 检测帧率');
  String get cameraWizardTrackObjects => _t('Tracked Objects', '追踪目标');
  String get cameraWizardOnvifPtz => _t('Configure ONVIF PTZ', '配置 ONVIF 云台控制（可选）');
  String get cameraWizardSaveOnly => _t('Save Config', '仅写入配置');
  String get cameraWizardSaveRestart => _t('Save & Restart Frigate', '写入并重启 Frigate');
  String get cameraWizardSaved => _t('Camera configuration saved', '摄像头配置已写入 Frigate');
  String get cameraInvalidId => _t(
        'Use letters, digits, or underscores only',
        '仅支持英文字母、数字和下划线',
      );
  String get cameraInvalidRtsp =>
      _t('Enter a valid rtsp:// or rtsps:// URL', '请输入有效的 rtsp:// 地址');

  String get configStudioTitle => _t('Frigate Config Studio', 'Frigate 配置中心');
  String get configTabVisual => _t('Visual Form', '可视化表单');
  String get configTabYaml => _t('Raw YAML', '原始 YAML');
  String get configSectionDetect => _t('Detection & Tracked Objects', '全局检测与追踪目标');
  String get configSectionRecord => _t('Recordings, Review & Snapshots', '录像、审核留存与抓拍');
  String get configSectionMotion => _t('Motion Sensitivity', '移动侦测灵敏度');
  String get configRecordEnabled => _t('Enable Recordings', '开启录像');
  String get configSnapshotsEnabled => _t('Enable Snapshots', '开启事件抓拍');
  String get configSnapshotsBbox => _t('Draw Bounding Boxes', '抓拍图绘制识别框');
  String get configAlertsRetainDays => _t('Alert Clip Retention (days)', '警报录像保留天数');
  String get configDetectionsRetainDays =>
      _t('Detection Clip Retention (days)', '检测录像保留天数');
  String get configPreCapture => _t('Pre-capture (sec)', '前置预录（秒）');
  String get configPostCapture => _t('Post-capture (sec)', '后置延录（秒）');
  String get configReviewAlertsLabels => _t('Alert Labels (Video)', '警报级别目标（留视频）');
  String get configReviewDetectionsLabels =>
      _t('Detection Labels (Video)', '检测级别目标（留视频）');
  String get configMotionThreshold => _t('Motion Threshold', '移动像素阈值');
  String get configMotionContour => _t('Min Contour Area', '最小轮廓面积');
  String get configMotionContrast => _t('Improve Contrast', '自动对比度增强');
  String get configReviewDiff => _t('Review Diff & Save', '核对变更并保存');
  String get configDiffTitle => _t('Confirm Configuration Changes', '确认配置变更差异');
  String get configNoChanges => _t('No unsaved changes.', '当前没有未保存的改动。');
  String get configSaveOnly => _t('Validate & Save', '校验并仅保存');
  String get configSaveAndRestart => _t('Validate, Save & Restart', '校验保存并重启');
  String get configRestartAction => _t('Restart Frigate', '重启 Frigate');
  String get configRestartConfirmTitle => _t('Restart Frigate NVR?', '重启 Frigate 服务？');
  String get configRestartConfirmDesc => _t(
        'Streams and detection will briefly interrupt for ~5–10 seconds while Frigate reloads.',
        '重启期间实时画面与检测会短暂中断约 5~10 秒，确认继续吗？',
      );
  String get configRestartTriggered =>
      _t('Restart signal sent to Frigate', '已向 Frigate 发送安全重启指令');
  String get configResetChanges => _t('Reset', '还原');
  String get configAdminHint => _t(
        'Frigate validates every YAML change via Pydantic before writing to disk.',
        '每次保存前 Frigate 都会通过 Pydantic 执行在线语法与字段校验，校验不通过不会写入磁盘。',
      );
  String get ptzControlsTooltip => _t('PTZ Controls', '云台转向控制');
  String get ptzPresetsLabel => _t('Presets', '预置位');
  String get settingsCamerasTitle => _t('Cameras & ONVIF Discovery', '摄像头与设备管理');
  String get settingsCamerasDesc => _t(
        'Scan LAN ONVIF cameras, configure RTSP streams, and manage connected channels.',
        '扫描局域网 ONVIF 摄像头、接入 RTSP 码流并管理已连接通道。',
      );
  String get liveManageCameras => _t('Manage Cameras', '添加 / 管理摄像头');
  String get systemHealthyTitle => _t('All Systems Normal', '系统运行正常');
  String get systemElevatedTitle => _t('Elevated Load', '系统负载偏高');
  String get systemPartialOfflineTitle => _t('Partial Cameras Offline', '部分通道离线');
  String get systemAllOfflineTitle => _t('All Cameras Offline', '全部通道离线');
  String systemOfflineCountChip(int count) =>
      _tf('{count} offline', '{count} 路离线', {'count': '$count'});
  String get systemCameraOfflineBadge => _t('Offline · 0 fps', '离线 · 0 fps');
  String get systemCameraOfflineHint => _t(
        'No video stream received. Switches will unlock once this camera reconnects.',
        '暂未收到视频流，恢复在线后可调整开关。',
      );
  String get systemCpuLabel => _t('CPU Load', 'CPU 负载');
  String get systemMemoryLabel => _t('Memory', '内存占用');
  String get systemInferenceLabel => _t('AI Inference', 'AI 推理耗时');
  String get systemLatencyLabel => _t('Network Latency', '网络探测延迟');
  String get systemPrimaryStorage => _t('Primary Storage Volume', '主存储分区');
  String get systemMemoryCache => _t('Memory Caches', '内存临时缓存');
  String get systemFreeSpace => _t('Free', '剩余');
  String get filterSelectTimeTitle => _t('Time Range', '选择时间范围');
  String get filterSelectCameraTitle => _t('Select Camera', '选择摄像头');
  String get filterSelectLabelsTitle => _t('Object Types', '筛选目标类型');
  String get filterResetAction => _t('Reset', '重置');
  String get filterApplyAction => _t('Done', '完成');
  String get eventMetaCamera => _t('Camera', '摄像头');
  String get eventMetaTime => _t('Time', '触发时间');
  String get eventMetaDuration => _t('Duration', '片段时长');
  String get eventMetaZones => _t('Zones', '触发区域');

  // Cold-start & inline connection states
  String get liveConnecting => _t('Connecting', '正在连接');
  String liveSyncingCameras(int count) =>
      _tf('Syncing {count} cameras', '同步 {count} 路画面', {'count': '$count'});
  String get liveSyncingCameraConfig =>
      _t('Loading camera layout', '同步摄像头配置');
  String get liveOfflineBanner =>
      _t('Unable to reach server', '无法连接到服务器');
  String get liveOfflineSubtitle => _t(
        'Check your network connection or server profile settings, then try again.',
        '请检查当前网络连接或服务器地址配置后重试。',
      );
  String get liveAuthFailedSubtitle => _t(
        'Authentication failed. Check your username and password in Server Profiles.',
        '登录鉴权失败，请在服务器档案中检查用户名和密码。',
      );
  String get liveUntrustedCertSubtitle => _t(
        'Verify this server’s self-signed TLS certificate fingerprint before connecting.',
        '请先核对并信任该服务器的自签名 TLS 证书指纹。',
      );
  String get liveCachedPreviewBadge => _t('Cached', '上次缓存');
  String get liveReorderCameras => _t('Reorder Cameras', '排序摄像头');
  String get liveReorderCamerasHint => _t(
        'Drag the handle to reorder cameras on the Live screen.',
        '按住右侧手柄上下拖动，即可调整实时画面顺序。',
      );
  String get liveReorderReset => _t('Reset', '恢复默认');
  String get liveReorderDone => _t('Done', '完成');
  String liveReorderMergedSubtitle(int count) =>
      _tf('Merged · {count} channels', '已合并 · {count} 路镜头', {'count': '$count'});

  // About & Changelog
  String get settingsAboutSection => _t('About', '关于');
  String get aboutTagline => _t(
        'Native Material 3 client for Frigate NVR',
        'Frigate NVR 原生 Material 3 客户端',
      );
  String get settingsVersionTitle => _t('Version', '当前版本');
  String get changelogTitle => _t('Changelog', '更新日志');
  String get changelogSubtitle => _t(
        'View recent features, improvements, and fixes',
        '查看各版本新特性、体验优化与问题修复',
      );
  String get changelogLatestBadge => _t('Latest', '最新');

  // In-app update
  String get checkUpdateTitle => _t('Check for Updates', '检查更新');
  String get checkUpdateSubtitle => _t(
        'Manually check and install newer Aguet releases',
        '手动检查新版本并一键下载升级',
      );
  String get updateCheckingHint => _t('Checking for updates...', '正在检查更新...');
  String get updateUpToDateHint =>
      _t('You are already on the latest version', '当前已是最新版本');
  String get updateAvailableTitle => _t('New Version Available', '发现新版本');
  String updateAvailableBanner(String version) =>
      _tf('Update available: {version}', '有新版本可升级：{version}', {'version': version});
  String get updateLaterAction => _t('Later', '稍后');
  String get updateDownloadUpgradeAction => _t('Upgrade Now', '立即下载升级');
  String get updateInstallNowAction => _t('Install Now', '立即安装');
  String updateDownloadingLabel(int percent) =>
      _tf('Downloading update... {percent}%', '正在下载安装包... {percent}%', {'percent': '$percent'});
  String get updatePermissionHint => _t(
        'Please allow Aguet to install app updates in Android settings, then tap Install Now.',
        '请在系统设置中允许 Aguet 安装未知应用，返回后点击「立即安装」即可升级。',
      );
  String get updateGrantPermissionAction => _t('Allow & Install', '去授权并安装');
  String get updateSourceTooltip => _t('Update source', '配置更新源');
  String get updateSourceDialogTitle => _t('Update Source URL', '配置更新源地址');
  String get updateSourceDialogDesc => _t(
        'Supports a static latest.json manifest or a GitHub Releases API URL (/releases/latest). Leave blank to use the built-in default.',
        '支持静态 latest.json 清单或 GitHub Releases API 地址（/releases/latest），留空则恢复默认内置更新源。',
      );
  String get updateSourceUrlLabel => _t('Manifest URL', '清单地址');
  String get updateSourceReset => _t('Reset Default', '恢复默认');
  String get updateNotConfiguredHint => _t(
        'No update source configured yet. Tap the link icon to set one.',
        '尚未配置更新源，点击右侧链接图标即可设置。',
      );
  String get updateAutoCheckTitle => _t(
        'Auto-check updates on startup',
        '启动时自动检查更新',
      );
  String get updateAutoCheckSubtitle => _t(
        'Quietly show a Settings badge without popups (disable for LAN-only use)',
        '后台静默检查并仅在设置角标提醒，不弹窗打扰（纯内网可关闭）',
      );

  // Enhanced Recording Timeline
  String get timelineZoom24h => _t('24h', '24小时');
  String get timelineZoom6h => _t('6h', '6小时');
  String get timelineZoom1h => _t('1h', '1小时');
  String get timelineScrubHint => _t(
        'Drag or tap the timeline ruler to jump to any time',
        '拖动或点击时间尺，自由定位任意时刻回看',
      );
  String get timelinePrevChunk => _t('Prev', '上一段');
  String get timelineNextChunk => _t('Next', '下一段');
  String get timelineOnlyActivity => _t('Activity only', '仅看活动');
  String get timelineNoActivityInHour => _t(
        'No detected activity in this hour',
        '该时段暂无检测到活动',
      );
  String get timelineRolling24h => _t('Last 24h', '近 24 小时');
  String get timelineNowLabel => _t('Now', '现在');
  String get timelineLegendRecorded => _t('Recorded', '已有录像');
  String get timelineLegendActivity => _t('Activity', '有活动');
  String get eventViewInTimeline => _t('Timeline', '回看上下文');
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => const {
        'en',
        'zh',
        'ja',
        'de',
        'fr',
        'es',
      }.contains(locale.languageCode.toLowerCase());

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(AppLocalizations(locale));
  }

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}

extension AppLocalizationsContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}
