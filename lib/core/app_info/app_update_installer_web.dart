import 'package:dio/dio.dart';

bool get isInAppApkInstallSupported => false;

Future<bool> canRequestPackageInstalls() async => false;

Future<void> openUnknownAppSourcesSettings() async {}

Future<void> launchApkInstaller(String filePath) async {
  throw UnsupportedError('APK installation is only supported on Android.');
}

Future<bool> doesDownloadedApkExist(String? path) async => false;

Future<String> downloadUpdateApk({
  required String primaryUrl,
  String? lanUrl,
  required String versionTag,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
}) async {
  throw UnsupportedError('In-app APK download is only supported on Android.');
}
