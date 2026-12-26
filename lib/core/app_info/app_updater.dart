import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_preferences.dart';
import 'app_update_installer.dart';
import 'app_version_info.dart';

/// Compile-time toggle allowing distribution channels that prohibit self-update
/// (e.g. Google Play or F-Droid) to disable the in-app updater completely via
/// `--dart-define=AGUET_ENABLE_UPDATER=false`.
const bool kBuildEnableInAppUpdater = bool.fromEnvironment(
  'AGUET_ENABLE_UPDATER',
  defaultValue: true,
);

/// Default open-source update manifest hosted on GitHub Releases (static asset
/// download — no GitHub API rate limit, supports bilingual release notes).
/// Can be overridden at build time via `--dart-define=AGUET_UPDATE_MANIFEST_URL=...`
/// or at runtime in Settings -> Update source.
const String kBuildUpdateManifestUrl = String.fromEnvironment(
  'AGUET_UPDATE_MANIFEST_URL',
  defaultValue:
      'https://github.com/aqeja/Aguet/releases/latest/download/latest.json',
);

/// Optional build-time LAN mirror manifest URL for instant local Wi-Fi checks:
/// `--dart-define=AGUET_UPDATE_LAN_MANIFEST_URL=http://192.168.x.x:...`
const String kBuildUpdateLanManifestUrl = String.fromEnvironment(
  'AGUET_UPDATE_LAN_MANIFEST_URL',
  defaultValue: '',
);

const _kAutoCheckUpdatesKey = 'aguet.auto_check_updates';
const _kCustomUpdateUrlKey = 'aguet.update_manifest_url';
const _kDismissedUpdateKey = 'aguet.dismissed_update_tag';

/// Overridable to `false` in widget tests so startup checks don't make live
/// HTTP requests.
final enableAutoUpdateCheckProvider = Provider<bool>((ref) => true);

@immutable
class AppUpdateRelease {
  const AppUpdateRelease({
    required this.version,
    this.buildNumber,
    required this.downloadUrl,
    this.lanDownloadUrl,
    this.releaseDate = '',
    this.apkSizeBytes,
    this.changelogZh = const [],
    this.changelogEn = const [],
  });

  final String version;
  final int? buildNumber;
  final String downloadUrl;
  final String? lanDownloadUrl;
  final String releaseDate;
  final int? apkSizeBytes;
  final List<String> changelogZh;
  final List<String> changelogEn;

  String get versionTag =>
      buildNumber != null && buildNumber! > 0 ? '$version+$buildNumber' : version;

  String get fullLabel => 'v$versionTag';

  List<String> notesFor(bool isZh) {
    if (isZh) {
      return changelogZh.isNotEmpty ? changelogZh : changelogEn;
    }
    return changelogEn.isNotEmpty ? changelogEn : changelogZh;
  }
}

/// Parses either Aguet's compact static `latest.json` manifest OR a standard
/// GitHub Releases API `/releases/latest` JSON payload.
AppUpdateRelease? parseAppUpdateRelease(dynamic raw) {
  final Object? decoded = raw is String ? _tryDecodeJson(raw) : raw;
  if (decoded is! Map) return null;
  final map = decoded.map((k, v) => MapEntry(k.toString(), v));

  // Format 1: Compact static `latest.json` manifest
  final directDownload = (map['downloadUrl'] ?? map['download_url'] ?? '')
      .toString()
      .trim();
  final rawVersion = (map['version'] ?? '').toString().trim();
  if (rawVersion.isNotEmpty && directDownload.isNotEmpty) {
    final parsedVer = _splitVersionAndBuild(rawVersion);
    final explicitBuild = _parseInt(map['buildNumber'] ?? map['build_number']);
    final lanDownload =
        (map['lanDownloadUrl'] ?? map['lan_download_url'] ?? '')
            .toString()
            .trim();
    return AppUpdateRelease(
      version: parsedVer.$1,
      buildNumber: explicitBuild ?? parsedVer.$2,
      downloadUrl: directDownload,
      lanDownloadUrl: lanDownload.isNotEmpty ? lanDownload : null,
      releaseDate:
          (map['releaseDate'] ?? map['release_date'] ?? '').toString().trim(),
      apkSizeBytes: _parseInt(map['apkSizeBytes'] ?? map['apk_size_bytes']),
      changelogZh: _parseStringList(map['changelogZh'] ?? map['changelog_zh']),
      changelogEn: _parseStringList(
        map['changelogEn'] ?? map['changelog_en'] ?? map['changelog'],
      ),
    );
  }

  // Format 2: GitHub Releases API (`GET /repos/<owner>/<repo>/releases/latest`)
  final tagName = (map['tag_name'] ?? '').toString().trim();
  final assets = map['assets'];
  if (tagName.isNotEmpty && assets is List) {
    Map<String, dynamic>? apkAsset;
    for (final item in assets) {
      if (item is! Map) continue;
      final a = item.map((k, v) => MapEntry(k.toString(), v));
      final name = (a['name'] ?? '').toString().toLowerCase();
      final url = (a['browser_download_url'] ?? '').toString().trim();
      if (name.endsWith('.apk') && url.isNotEmpty) {
        if (name.contains('arm64')) {
          apkAsset = a;
          break;
        }
        apkAsset ??= a;
      }
    }
    if (apkAsset != null) {
      final parsedVer = _splitVersionAndBuild(tagName);
      final body = (map['body'] ?? '').toString().trim();
      final lines = body
          .split('\n')
          .map((l) => l.trim().replaceFirst(RegExp(r'^[-*•]\s*'), ''))
          .where((l) => l.isNotEmpty)
          .take(8)
          .toList();
      final publishedAt = (map['published_at'] ?? '').toString().trim();
      final dateOnly =
          publishedAt.length >= 10 ? publishedAt.substring(0, 10) : publishedAt;
      return AppUpdateRelease(
        version: parsedVer.$1,
        buildNumber: parsedVer.$2,
        downloadUrl: (apkAsset['browser_download_url'] ?? '').toString().trim(),
        releaseDate: dateOnly,
        apkSizeBytes: _parseInt(apkAsset['size']),
        changelogZh: lines,
        changelogEn: lines,
      );
    }
  }

  return null;
}

/// Returns `true` when [remote] is strictly newer than [current], comparing
/// semantic version components first and `buildNumber` second.
bool isRemoteVersionNewer(AppVersionInfo current, AppUpdateRelease remote) {
  final curParts = _parseSemverParts(current.version);
  final remParts = _parseSemverParts(remote.version);
  final maxLen =
      curParts.length > remParts.length ? curParts.length : remParts.length;
  for (var i = 0; i < maxLen; i++) {
    final c = i < curParts.length ? curParts[i] : 0;
    final r = i < remParts.length ? remParts[i] : 0;
    if (r != c) return r > c;
  }
  final curBuild = int.tryParse(current.buildNumber.trim()) ?? 0;
  final remBuild = remote.buildNumber ?? 0;
  if (remBuild > 0 && curBuild > 0) {
    return remBuild > curBuild;
  }
  return false;
}

Object? _tryDecodeJson(String raw) {
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}

(String, int?) _splitVersionAndBuild(String raw) {
  var cleaned = raw.trim();
  if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
    cleaned = cleaned.substring(1);
  }
  final plusIdx = cleaned.indexOf('+');
  if (plusIdx < 0) return (cleaned, null);
  final ver = cleaned.substring(0, plusIdx).trim();
  final build = int.tryParse(cleaned.substring(plusIdx + 1).trim());
  return (ver, build);
}

List<int> _parseSemverParts(String version) {
  final clean = version.trim().replaceFirst(RegExp(r'^[vV]'), '').split('-').first;
  return clean
      .split('.')
      .map((seg) => int.tryParse(seg.trim()) ?? 0)
      .toList();
}

int? _parseInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

List<String> _parseStringList(dynamic value) {
  if (value is List) {
    return value
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }
  if (value is String && value.trim().isNotEmpty) {
    return value
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }
  return const [];
}

enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyToInstall,
  permissionRequired,
  error,
}

@immutable
class AppUpdateState {
  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.autoCheckEnabled = true,
    this.customManifestUrl = '',
    this.latestRelease,
    this.downloadProgress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.downloadedApkPath,
    this.dismissedVersionTag,
    this.errorMessage,
    this.lastCheckedAt,
  });

  final AppUpdateStatus status;
  final bool autoCheckEnabled;
  final String customManifestUrl;
  final AppUpdateRelease? latestRelease;
  final double downloadProgress;
  final int receivedBytes;
  final int totalBytes;
  final String? downloadedApkPath;
  final String? dismissedVersionTag;
  final String? errorMessage;
  final DateTime? lastCheckedAt;

  String get effectiveManifestUrl {
    final custom = customManifestUrl.trim();
    if (custom.isNotEmpty) return custom;
    return kBuildUpdateManifestUrl.trim();
  }

  String get effectiveLanManifestUrl {
    if (customManifestUrl.trim().isNotEmpty) return '';
    return kBuildUpdateLanManifestUrl.trim();
  }

  bool get isConfigured =>
      kBuildEnableInAppUpdater &&
      (effectiveManifestUrl.isNotEmpty || effectiveLanManifestUrl.isNotEmpty);

  bool get hasUpdate =>
      kBuildEnableInAppUpdater &&
      latestRelease != null &&
      (status == AppUpdateStatus.available ||
          status == AppUpdateStatus.downloading ||
          status == AppUpdateStatus.readyToInstall ||
          status == AppUpdateStatus.permissionRequired);

  bool get shouldPromptUser =>
      hasUpdate &&
      status == AppUpdateStatus.available &&
      latestRelease != null &&
      dismissedVersionTag != latestRelease!.versionTag;

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    bool? autoCheckEnabled,
    String? customManifestUrl,
    AppUpdateRelease? latestRelease,
    bool clearLatestRelease = false,
    double? downloadProgress,
    int? receivedBytes,
    int? totalBytes,
    String? downloadedApkPath,
    bool clearDownloadedApkPath = false,
    String? dismissedVersionTag,
    String? errorMessage,
    bool clearError = false,
    DateTime? lastCheckedAt,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      autoCheckEnabled: autoCheckEnabled ?? this.autoCheckEnabled,
      customManifestUrl: customManifestUrl ?? this.customManifestUrl,
      latestRelease:
          clearLatestRelease ? null : (latestRelease ?? this.latestRelease),
      downloadProgress: downloadProgress ?? this.downloadProgress,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedApkPath: clearDownloadedApkPath
          ? null
          : (downloadedApkPath ?? this.downloadedApkPath),
      dismissedVersionTag: dismissedVersionTag ?? this.dismissedVersionTag,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    );
  }
}

final appUpdaterProvider =
    NotifierProvider<AppUpdaterNotifier, AppUpdateState>(
  AppUpdaterNotifier.new,
);

class AppUpdaterNotifier extends Notifier<AppUpdateState> {
  CancelToken? _downloadCancelToken;
  bool _startupCheckTriggered = false;

  @override
  AppUpdateState build() {
    ref.onDispose(() {
      _downloadCancelToken?.cancel('disposed');
      _downloadCancelToken = null;
    });
    final prefs = ref.watch(sharedPreferencesProvider);
    return AppUpdateState(
      autoCheckEnabled: prefs.getBool(_kAutoCheckUpdatesKey) ?? true,
      customManifestUrl: prefs.getString(_kCustomUpdateUrlKey) ?? '',
      dismissedVersionTag: prefs.getString(_kDismissedUpdateKey),
    );
  }

  /// Runs once per app session in the background without blocking UI or
  /// surfacing modal popups / transient network errors. Respects the user's
  /// [AppUpdateState.autoCheckEnabled] toggle so LAN-only installs make zero
  /// outbound update requests when disabled.
  Future<void> checkOnStartup() async {
    if (_startupCheckTriggered) return;
    _startupCheckTriggered = true;
    if (!kBuildEnableInAppUpdater) return;
    if (!ref.read(enableAutoUpdateCheckProvider)) return;
    if (!state.autoCheckEnabled) return;
    if (!state.isConfigured) return;
    await checkForUpdates(silent: true);
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(_kAutoCheckUpdatesKey, enabled);
    state = state.copyWith(autoCheckEnabled: enabled);
  }

  Future<void> setCustomManifestUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    final prefs = ref.read(sharedPreferencesProvider);
    if (trimmed.isEmpty) {
      await prefs.remove(_kCustomUpdateUrlKey);
    } else {
      await prefs.setString(_kCustomUpdateUrlKey, trimmed);
    }
    state = state.copyWith(
      customManifestUrl: trimmed,
      status: AppUpdateStatus.idle,
      clearLatestRelease: true,
      clearError: true,
    );
  }

  Future<void> dismissCurrentPrompt() async {
    final tag = state.latestRelease?.versionTag;
    if (tag == null) return;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_kDismissedUpdateKey, tag);
    state = state.copyWith(dismissedVersionTag: tag);
  }

  Future<AppUpdateStatus> checkForUpdates({bool silent = false}) async {
    if (state.status == AppUpdateStatus.downloading) {
      return state.status;
    }

    final primaryUrl = state.effectiveManifestUrl;
    final lanUrl = state.effectiveLanManifestUrl;
    if (primaryUrl.isEmpty && lanUrl.isEmpty) {
      if (!silent) {
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage: 'Update source URL is not configured.',
        );
      }
      return state.status;
    }

    if (!silent) {
      state = state.copyWith(
        status: AppUpdateStatus.checking,
        clearError: true,
      );
    }

    try {
      final release = await _fetchManifest(
        primaryUrl: primaryUrl,
        lanUrl: lanUrl,
      );
      if (release == null) {
        throw const FormatException('Invalid update manifest response.');
      }

      final current = await ref.read(appVersionInfoProvider.future);
      final hasNewer = isRemoteVersionNewer(current, release);
      final now = DateTime.now();

      if (!hasNewer) {
        state = state.copyWith(
          status: AppUpdateStatus.upToDate,
          latestRelease: release,
          clearError: true,
          lastCheckedAt: now,
        );
        return AppUpdateStatus.upToDate;
      }

      // Preserve already-downloaded APK if matching the same release.
      final sameDownloaded =
          state.latestRelease?.versionTag == release.versionTag &&
              await doesDownloadedApkExist(state.downloadedApkPath);

      state = state.copyWith(
        status: sameDownloaded
            ? AppUpdateStatus.readyToInstall
            : AppUpdateStatus.available,
        latestRelease: release,
        clearDownloadedApkPath: !sameDownloaded,
        clearError: true,
        lastCheckedAt: now,
      );
      return state.status;
    } catch (e) {
      if (!silent) {
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage: e.toString(),
          lastCheckedAt: DateTime.now(),
        );
      }
      return state.status;
    }
  }

  Future<AppUpdateRelease?> _fetchManifest({
    required String primaryUrl,
    required String lanUrl,
  }) async {
    Future<AppUpdateRelease?> tryFetch(String url, Duration timeout) async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: timeout,
          receiveTimeout: timeout,
          followRedirects: true,
          validateStatus: (s) => s != null && s < 500,
        ),
      );
      try {
        final resp = await dio.get<dynamic>(
          url,
          options: Options(
            headers: const {
              'accept': 'application/json',
              'cache-control': 'no-cache',
            },
          ),
        );
        if (resp.statusCode != 200) return null;
        return parseAppUpdateRelease(resp.data);
      } finally {
        dio.close(force: true);
      }
    }

    if (lanUrl.isNotEmpty) {
      try {
        final lanRelease =
            await tryFetch(lanUrl, const Duration(milliseconds: 900));
        if (lanRelease != null) return lanRelease;
      } catch (_) {
        // Fall through to primary WAN/public URL.
      }
    }

    if (primaryUrl.isNotEmpty) {
      return tryFetch(primaryUrl, const Duration(seconds: 8));
    }
    return null;
  }

  /// Manually triggered by the user tapping "Download & Upgrade".
  Future<void> startDownloadAndInstall() async {
    final release = state.latestRelease;
    if (release == null || state.status == AppUpdateStatus.downloading) return;

    if (!isInAppApkInstallSupported) {
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: 'In-app APK upgrade is only available on Android.',
      );
      return;
    }

    // If the APK for this version is already cached on disk, skip re-downloading.
    if (await doesDownloadedApkExist(state.downloadedApkPath)) {
      await installDownloadedApk();
      return;
    }

    final cancelToken = CancelToken();
    _downloadCancelToken = cancelToken;

    state = state.copyWith(
      status: AppUpdateStatus.downloading,
      downloadProgress: 0,
      receivedBytes: 0,
      totalBytes: release.apkSizeBytes ?? 0,
      clearError: true,
    );

    try {
      final path = await downloadUpdateApk(
        primaryUrl: release.downloadUrl,
        lanUrl: release.lanDownloadUrl,
        versionTag: release.versionTag,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          final effectiveTotal = total > 0 ? total : (release.apkSizeBytes ?? 0);
          final progress = effectiveTotal > 0
              ? (received / effectiveTotal).clamp(0.0, 1.0)
              : 0.0;
          state = state.copyWith(
            status: AppUpdateStatus.downloading,
            receivedBytes: received,
            totalBytes: effectiveTotal,
            downloadProgress: progress,
          );
        },
      );

      _downloadCancelToken = null;
      state = state.copyWith(
        status: AppUpdateStatus.readyToInstall,
        downloadedApkPath: path,
        downloadProgress: 1.0,
        clearError: true,
      );

      await installDownloadedApk();
    } on DioException catch (e) {
      _downloadCancelToken = null;
      if (CancelToken.isCancel(e)) {
        state = state.copyWith(
          status: AppUpdateStatus.available,
          downloadProgress: 0,
          receivedBytes: 0,
          clearError: true,
        );
        return;
      }
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: e.message ?? e.toString(),
      );
    } catch (e) {
      _downloadCancelToken = null;
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  void cancelDownload() {
    _downloadCancelToken?.cancel('user_cancelled');
    _downloadCancelToken = null;
  }

  Future<void> installDownloadedApk() async {
    final path = state.downloadedApkPath;
    if (!await doesDownloadedApkExist(path)) {
      state = state.copyWith(
        status: AppUpdateStatus.available,
        clearDownloadedApkPath: true,
      );
      return;
    }

    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      state = state.copyWith(
        status: AppUpdateStatus.permissionRequired,
        clearError: true,
      );
      return;
    }

    try {
      await launchApkInstaller(path!);
      state = state.copyWith(
        status: AppUpdateStatus.readyToInstall,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> openInstallPermissionSettings() async {
    await openUnknownAppSourcesSettings();
  }
}
