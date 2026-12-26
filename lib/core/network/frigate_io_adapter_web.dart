import 'package:dio/dio.dart';

import '../models/server_profile.dart';
import 'http_prober_web.dart';
import 'tls_tofu.dart';

/// Web preview Dio interceptor that rewrites outgoing Frigate API calls through
/// the same-origin `/__proxy?target=...` endpoint and forwards `Cookie` via
/// `X-Aguet-Cookie` (since browsers forbid setting raw `Cookie` headers in JS).
void configureTofuDioAdapter({
  required Dio dio,
  required String? trustedSha256,
  required PendingCertificateCapture capture,
}) {
  final targetBase = ServerProfile.normalizeBaseUrl(dio.options.baseUrl);
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final fullTarget = options.path.startsWith('http')
            ? options.path
            : '$targetBase${options.path}';
        final uriWithQuery = options.queryParameters.isEmpty
            ? fullTarget
            : Uri.parse(fullTarget).replace(
                queryParameters: options.queryParameters.map(
                  (k, v) => MapEntry(k, v.toString()),
                ),
              ).toString();

        // Move forbidden browser `cookie` header into `X-Aguet-Cookie` for proxy.
        final cookieVal = options.headers.remove('cookie') ??
            options.headers.remove('Cookie');
        if (cookieVal != null) {
          options.headers['X-Aguet-Cookie'] = cookieVal;
        }

        options.baseUrl = '';
        options.queryParameters = {};
        options.path = buildWebProxyUrl(uriWithQuery);
        handler.next(options);
      },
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
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      validateStatus: (_) => true,
    ),
  );
  try {
    final origin = Uri.base.origin;
    final resp = await dio.post<dynamic>(
      '$origin/__ws_publish',
      data: {
        'baseUrl': ServerProfile.normalizeBaseUrl(baseUrl),
        'token': token ?? '',
        'topic': topic,
        'payload': payload,
      },
      options: Options(contentType: Headers.jsonContentType),
    );
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw Exception('WS publish failed (HTTP ${resp.statusCode})');
    }
  } finally {
    dio.close(force: true);
  }
}
