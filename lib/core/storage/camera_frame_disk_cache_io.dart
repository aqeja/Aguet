import 'dart:io';
import 'dart:typed_data';

const int _maxDiskFrameBytes = 350 * 1024;
const Duration _minWriteInterval = Duration(seconds: 20);

final Map<String, DateTime> _lastWriteTimestamps = <String, DateTime>{};

String _cacheDirPath() => '${Directory.systemTemp.path}/aguet_frame_cache_v1';

String _keyFileName(String profileId, String cameraName) {
  final pHash = profileId.hashCode.toUnsigned(32).toRadixString(16);
  final cHash = cameraName.hashCode.toUnsigned(32).toRadixString(16);
  final safeCam = cameraName.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
  final tail = safeCam.length > 24 ? safeCam.substring(safeCam.length - 24) : safeCam;
  return '${pHash}_${cHash}_$tail.jpg';
}

/// Persists a camera's latest preview frame to the app cache directory
/// (throttled per camera to avoid flash write amplification during polling).
Future<void> writeCameraFrameToDisk({
  required String profileId,
  required String cameraName,
  required Uint8List bytes,
  bool force = false,
}) async {
  if (profileId.isEmpty ||
      cameraName.isEmpty ||
      bytes.isEmpty ||
      bytes.length > _maxDiskFrameBytes) {
    return;
  }

  final throttleKey = '$profileId::$cameraName';
  final now = DateTime.now();
  if (!force) {
    final prev = _lastWriteTimestamps[throttleKey];
    if (prev != null && now.difference(prev) < _minWriteInterval) {
      return;
    }
  }
  _lastWriteTimestamps[throttleKey] = now;

  try {
    final dir = Directory(_cacheDirPath());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final target = File('${dir.path}/${_keyFileName(profileId, cameraName)}');
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: false);
    await tmp.rename(target.path);
  } catch (_) {
    // Non-fatal: disk thumbnail caching is strictly best-effort.
  }
}

/// Reads a single cached camera preview frame from disk, or returns `null`.
Future<Uint8List?> readCameraFrameFromDisk({
  required String profileId,
  required String cameraName,
}) async {
  if (profileId.isEmpty || cameraName.isEmpty) return null;
  try {
    final file = File('${_cacheDirPath()}/${_keyFileName(profileId, cameraName)}');
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > _maxDiskFrameBytes) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

/// Deletes all cached preview frames for a deleted server profile.
Future<void> deleteCameraFramesForProfile(String profileId) async {
  if (profileId.isEmpty) return;
  try {
    final dir = Directory(_cacheDirPath());
    if (!await dir.exists()) return;
    final pHash = '${profileId.hashCode.toUnsigned(32).toRadixString(16)}_';
    await for (final entity in dir.list()) {
      if (entity is File) {
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (name.startsWith(pHash)) {
          await entity.delete();
        }
      }
    }
  } catch (_) {
    // Ignore cleanup errors.
  }
}
