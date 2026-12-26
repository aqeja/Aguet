Future<String> writeClipBytesToTempFile(List<int> bytes, String keyHint) async {
  throw UnsupportedError('Temp files are not used on Web.');
}

Future<void> deleteClipTempFile(String? path) async {}
