import 'dart:async';
import 'dart:io';

import '../models/server_profile.dart';
import 'lan_wan_router.dart';
import 'tls_tofu.dart';
import 'tls_tofu_io.dart';

/// Lightweight dart:io HTTP/HTTPS prober using the profile's TOFU pin.
///
/// Supports dynamic HTTP 3xx redirect portals (up to 2 hops) so servers behind
/// dynamic endpoints resolve to their direct URL once per session while still
/// enforcing TOFU TLS verification on the final endpoint.
class HttpEndpointProber implements EndpointProber {
  const HttpEndpointProber({this.allowLoopbackRedirect = false});

  /// Strictly `false` in production to prevent SSRF/loopback redirect abuse;
  /// may be enabled in local loopback unit tests.
  final bool allowLoopbackRedirect;

  static const int _maxRedirects = 2;

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    var currentBase = ServerProfile.normalizeBaseUrl(baseUrl);
    if (Uri.tryParse('$currentBase/api/version') == null) {
      return const ProbeOutcome(reachable: false, error: 'Invalid URL');
    }

    final stopwatch = Stopwatch()..start();

    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final uri = Uri.tryParse('$currentBase/api/version');
      if (uri == null) {
        stopwatch.stop();
        return ProbeOutcome(
          reachable: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          error: 'Invalid redirect URL',
        );
      }

      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        stopwatch.stop();
        return ProbeOutcome(
          reachable: false,
          latencyMs: stopwatch.elapsedMilliseconds,
          error: 'Timed out after ${timeout.inMilliseconds}ms',
        );
      }

      final capture = PendingCertificateCapture();
      final client = createTofuHttpClient(
        trustedSha256: trustedSha256,
        capture: capture,
        connectionTimeout: remaining,
      );

      try {
        final request = await client.getUrl(uri).timeout(remaining);
        request.followRedirects = false;
        final response = await request.close().timeout(remaining);
        final statusCode = response.statusCode;
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>().timeout(remaining);

        if (isHttpRedirectStatus(statusCode)) {
          if (hop >= _maxRedirects ||
              location == null ||
              location.trim().isEmpty) {
            stopwatch.stop();
            return ProbeOutcome(
              reachable: false,
              statusCode: statusCode,
              latencyMs: stopwatch.elapsedMilliseconds,
              error: 'Redirect limit exceeded or missing Location header',
            );
          }

          final nextBase = resolveRedirectTargetBaseUrl(
            requestUri: uri,
            locationHeader: location,
            allowLoopbackRedirect: allowLoopbackRedirect,
          );
          if (nextBase == null) {
            stopwatch.stop();
            return ProbeOutcome(
              reachable: false,
              statusCode: statusCode,
              latencyMs: stopwatch.elapsedMilliseconds,
              error: 'Unsafe or invalid redirect target',
            );
          }
          if (nextBase == currentBase) {
            stopwatch.stop();
            return ProbeOutcome(
              reachable: false,
              statusCode: statusCode,
              latencyMs: stopwatch.elapsedMilliseconds,
              error: 'Redirect loop detected',
            );
          }
          currentBase = nextBase;
          continue;
        }

        stopwatch.stop();
        if (isReachableFrigateProbeStatus(statusCode)) {
          return ProbeOutcome(
            reachable: true,
            statusCode: statusCode,
            latencyMs: stopwatch.elapsedMilliseconds,
            resolvedBaseUrl: currentBase,
          );
        }

        return ProbeOutcome(
          reachable: false,
          statusCode: statusCode,
          latencyMs: stopwatch.elapsedMilliseconds,
          error: 'Endpoint returned HTTP $statusCode',
        );
      } on HandshakeException catch (e) {
        stopwatch.stop();
        if (capture.certificate != null) {
          return ProbeOutcome(
            reachable: false,
            latencyMs: stopwatch.elapsedMilliseconds,
            resolvedBaseUrl: currentBase,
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
            resolvedBaseUrl: currentBase,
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

    stopwatch.stop();
    return ProbeOutcome(
      reachable: false,
      latencyMs: stopwatch.elapsedMilliseconds,
      error: 'Too many redirects',
    );
  }
}
