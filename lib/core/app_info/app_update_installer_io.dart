import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _updaterChannel = MethodChannel('dev.aqeja.aguet/app_updater');

bool get isInAppApkInstallSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<bool> canRequestPackageInstalls() async {
  if (!isInAppApkInstallSupported) return false;
  try {
    final allowed =
        await _updaterChannel.invokeMethod<bool>('canRequestPackageInstalls');
    return allowed ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> openUnknownAppSourcesSettings() async {
  if (!isInAppApkInstallSupported) return;
  try {
    await _updaterChannel.invokeMethod<bool>('openUnknownAppSourcesSettings');
  } catch (_) {}
}

Future<void> launchApkInstaller(String filePath) async {
  if (!isInAppApkInstallSupported) {
    throw UnsupportedError('APK installation is only supported on Android.');
  }
  await _updaterChannel.invokeMethod<bool>(
    'installApk',
    {'filePath': filePath},
  );
}

Future<bool> doesDownloadedApkExist(String? path) async {
  if (path == null || path.trim().isEmpty) return false;
  final file = File(path);
  if (!await file.exists()) return false;
  return await file.length() > 1024 * 1024;
}

/// Probes optional [lanUrl] with a tight 600ms timeout first; if reachable and
/// returning an APK/binary payload, downloads over LAN for near-instant speed,
/// otherwise downloads from [primaryUrl].
Future<String> downloadUpdateApk({
  required String primaryUrl,
  String? lanUrl,
  required String versionTag,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
}) async {
  final cacheDir = await getApplicationCacheDirectory();
  final updatesDir = Directory('${cacheDir.path}/updates');
  if (!await updatesDir.exists()) {
    await updatesDir.create(recursive: true);
  }

  // Clean previous cached update APKs before writing the new one.
  await for (final entity in updatesDir.list()) {
    if (entity is File && entity.path.endsWith('.apk')) {
      try {
        await entity.delete();
      } catch (_) {}
    }
  }

  final safeTag = versionTag.replaceAll(RegExp(r'[^a-zA-Z0-9._+-]'), '_');
  final targetPath = '${updatesDir.path}/aguet-$safeTag.apk';
  final tempPath = '$targetPath.part';
  final tempFile = File(tempPath);
  if (await tempFile.exists()) {
    await tempFile.delete();
  }

  var activeUrl = primaryUrl.trim();
  final candidateLan = lanUrl?.trim() ?? '';
  if (candidateLan.isNotEmpty && candidateLan != activeUrl) {
    final probeDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 600),
        receiveTimeout: const Duration(milliseconds: 800),
        followRedirects: true,
        validateStatus: (s) => s != null && s < 500,
      ),
    );
    try {
      final head = await probeDio.head<void>(candidateLan);
      final ct = (head.headers.value('content-type') ?? '').toLowerCase();
      if (head.statusCode == 200 && !ct.contains('text/html')) {
        activeUrl = candidateLan;
      }
    } catch (_) {
      // Fall back to primaryUrl cleanly.
    } finally {
      probeDio.close(force: true);
    }
  }

  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 5),
      followRedirects: true,
    ),
  );

  try {
    await dio.download(
      activeUrl,
      tempPath,
      cancelToken: cancelToken,
      deleteOnError: true,
      onReceiveProgress: onProgress,
      options: Options(
        headers: const {'accept': 'application/vnd.android.package-archive, */*'},
      ),
    );

    if (!await tempFile.exists()) {
      throw const FileSystemException('Downloaded APK file is missing');
    }
    final size = await tempFile.length();
    if (size < 512 * 1024) {
      await tempFile.delete();
      throw const FormatException('Downloaded file is too small to be an APK');
    }

    // Verify ZIP/APK magic header (`PK`) so an accidental HTML error page
    // is never passed to the Android package installer.
    final raf = await tempFile.open();
    try {
      final header = await raf.read(2);
      if (header.length < 2 || header[0] != 0x50 || header[1] != 0x4B) {
        await tempFile.delete();
        throw const FormatException(
          'Downloaded file is not a valid APK archive (unexpected response).',
        );
      }
    } finally {
      await raf.close();
    }

    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tempFile.rename(targetPath);
    return targetPath;
  } catch (_) {
    if (await tempFile.exists()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    rethrow;
  } finally {
    dio.close(force: true);
  }
}
