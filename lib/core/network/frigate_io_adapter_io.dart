import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../models/server_profile.dart';
import 'tls_tofu.dart';
import 'tls_tofu_io.dart';

void configureTofuDioAdapter({
  required Dio dio,
  required String? trustedSha256,
  required PendingCertificateCapture capture,
}) {
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => createTofuHttpClient(
      trustedSha256: trustedSha256,
      capture: capture,
      connectionTimeout: const Duration(seconds: 8),
    ),
  );
}

Future<void> publishFrigateWsToggle({
  required String baseUrl,
  required String? trustedSha256,
  required String? token,
  required String topic,
  required String payload,
}) async {
  final uri = Uri.parse(ServerProfile.normalizeBaseUrl(baseUrl));
  final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
  final normalizedPath = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  final wsUri = uri.replace(
    scheme: wsScheme,
    path: '$normalizedPath/ws',
  );

  final capture = PendingCertificateCapture();
  final httpClient = createTofuHttpClient(
    trustedSha256: trustedSha256,
    capture: capture,
    connectionTimeout: const Duration(seconds: 6),
  );

  try {
    final socket = await WebSocket.connect(
      wsUri.toString(),
      headers: token != null && token.isNotEmpty
          ? {HttpHeaders.cookieHeader: 'frigate_token=$token'}
          : null,
      customClient: httpClient,
    ).timeout(const Duration(seconds: 6));

    socket.add(jsonEncode({'topic': topic, 'payload': payload}));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await socket.close();
  } on HandshakeException {
    if (capture.certificate != null) {
      throw UntrustedCertificateException(capture.certificate!);
    }
    rethrow;
  } finally {
    httpClient.close(force: true);
  }
}
