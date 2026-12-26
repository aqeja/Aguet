import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_changelog.dart';

@immutable
class AppVersionInfo {
  const AppVersionInfo({
    required this.version,
    required this.buildNumber,
  });

  final String version;
  final String buildNumber;

  /// Compact badge label, e.g. `v0.4.35+40` or `v0.4.35`.
  String get fullLabel =>
      buildNumber.isNotEmpty ? 'v$version+$buildNumber' : 'v$version';

  /// Human-readable version string, e.g. `v0.4.35 (Build 40)`.
  String get displayLabel =>
      buildNumber.isNotEmpty ? 'v$version ($buildNumber)' : 'v$version';
}

/// Fallback version aligned with the latest changelog entry for environments
/// without platform channels (widget tests or stripped web previews).
const AppVersionInfo kFallbackAppVersion = AppVersionInfo(
  version: kLatestChangelogVersion,
  buildNumber: kLatestChangelogBuild,
);

/// Reads the live runtime package version & build number from Android / Web,
/// falling back gracefully to [kFallbackAppVersion] in headless tests.
final appVersionInfoProvider = FutureProvider<AppVersionInfo>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    final ver = info.version.trim();
    final build = info.buildNumber.trim();
    if (ver.isNotEmpty) {
      return AppVersionInfo(version: ver, buildNumber: build);
    }
  } catch (_) {
    // MissingPluginException in widget tests: use compile-time fallback.
  }
  return kFallbackAppVersion;
});
