import 'dart:async';
import 'dart:io';

import '../models/server_profile.dart';
import 'lan_wan_router.dart';
import 'tls_tofu.dart';
import 'tls_tofu_io.dart';

/// Lightweight dart:io HTTP/HTTPS prober using the profile's TOFU pin.
/// Any HTTP response (including 401 from Frigate port 8971) counts as reachable.
class HttpEndpointProber implements EndpointProber {
  const HttpEndpointProber();

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    final uri = Uri.tryParse(
      '${ServerProfile.normalizeBaseUrl(baseUrl)}/api/version',
    );
    if (uri == null) {
      return const ProbeOutcome(reachable: false, error: 'Invalid URL');
    }

    final capture = PendingCertificateCapture();
    final client = createTofuHttpClient(
      trustedSha256: trustedSha256,
      capture: capture,
      connectionTimeout: timeout,
    );
    final stopwatch = Stopwatch()..start();

    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      stopwatch.stop();

      return ProbeOutcome(
        reachable: true,
        statusCode: response.statusCode,
        latencyMs: stopwatch.elapsedMilliseconds,
      );
    } on HandshakeException catch (e) {
      stopwatch.stop();
      if (capture.certificate != null) {
        return ProbeOutcome(
          reachable: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          untrustedCert: capture.certificate,
          error: 'Untrusted TLS certificate',
        );
      }
      return ProbeOutcome(
        reachable: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        error: e.message,
      );
    } on TimeoutException {
      stopwatch.stop();
      return ProbeOutcome(
        reachable: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        error: 'Timed out after ${timeout.inMilliseconds}ms',
      );
    } catch (e) {
      stopwatch.stop();
      if (capture.certificate != null) {
        return ProbeOutcome(
          reachable: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          untrustedCert: capture.certificate,
          error: 'Untrusted TLS certificate',
        );
      }
      return ProbeOutcome(
        reachable: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        error: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }
}
