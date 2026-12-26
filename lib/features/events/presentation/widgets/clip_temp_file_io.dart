import 'dart:io';

Future<String> writeClipBytesToTempFile(List<int> bytes, String keyHint) async {
  final safeKey = keyHint.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
  final hash = keyHint.hashCode.toUnsigned(32).toRadixString(16);
  final file = File(
    '${Directory.systemTemp.path}/aguet_clip_${hash}_${safeKey.length > 24 ? safeKey.substring(safeKey.length - 24) : safeKey}.mp4',
  );
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

Future<void> deleteClipTempFile(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}
