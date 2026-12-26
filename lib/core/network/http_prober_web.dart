import 'package:dio/dio.dart';

import '../models/server_profile.dart';
import 'lan_wan_router.dart';

/// Builds a same-origin dev-proxy URL when running inside Aguet Web Preview.
String buildWebProxyUrl(String targetUrl) {
  final origin = Uri.base.origin;
  final encoded = Uri.encodeQueryComponent(targetUrl);
  return '$origin/__proxy?target=$encoded';
}

/// Browser-safe prober used for Flutter Web UI previews.
/// Routes requests through the local dev preview server's `/__proxy` endpoint
/// so browsers can reach local self-signed HTTPS Frigate instances without CORS
/// or TLS blocks.
class HttpEndpointProber implements EndpointProber {
  const HttpEndpointProber();

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: timeout,
        receiveTimeout: timeout,
        validateStatus: (_) => true,
      ),
    );
    final stopwatch = Stopwatch()..start();

    try {
      final target = '${ServerProfile.normalizeBaseUrl(baseUrl)}/api/version';
      final response = await dio.get<dynamic>(buildWebProxyUrl(target));
      stopwatch.stop();

      // 502 from our dev proxy means the target Frigate server was unreachable.
      if (response.statusCode == 502 || response.statusCode == 403) {
        return ProbeOutcome(
          reachable: false,
          statusCode: response.statusCode,
          latencyMs: stopwatch.elapsedMilliseconds,
          error: response.data?.toString() ?? 'Proxy could not reach target',
        );
      }

      return ProbeOutcome(
        reachable: true,
        statusCode: response.statusCode,
        latencyMs: stopwatch.elapsedMilliseconds,
      );
    } catch (e) {
      stopwatch.stop();
      return ProbeOutcome(
        reachable: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        error: e.toString(),
      );
    } finally {
      dio.close(force: true);
    }
  }
}
