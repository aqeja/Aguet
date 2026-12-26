import 'dart:typed_data';

Future<void> writeCameraFrameToDisk({
  required String profileId,
  required String cameraName,
  required Uint8List bytes,
  bool force = false,
}) async {}

Future<Uint8List?> readCameraFrameFromDisk({
  required String profileId,
  required String cameraName,
}) async =>
    null;

Future<void> deleteCameraFramesForProfile(String profileId) async {}
