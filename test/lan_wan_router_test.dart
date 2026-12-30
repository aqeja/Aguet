import 'dart:io';

import 'package:aguet/core/models/connection_state.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/models/server_profile.dart';
import 'package:aguet/core/network/frigate_api_client.dart';
import 'package:aguet/core/network/http_prober_io.dart';
import 'package:aguet/core/network/lan_wan_router.dart';
import 'package:aguet/core/network/tls_tofu.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProber implements EndpointProber {
  _FakeProber(this.handler);

  final Future<ProbeOutcome> Function(
    String baseUrl,
    Duration timeout,
    String? trustedSha256,
  ) handler;

  final List<(String url, Duration timeout)> calls = [];

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) {
    calls.add((baseUrl, timeout));
    return handler(baseUrl, timeout, trustedSha256);
  }
}

class _FakeSsidReader implements WifiSsidReader {
  _FakeSsidReader(this.ssid);
  final String? ssid;

  @override
  Future<String?> readCurrentSsid() async => ssid;
}

class _FakeTransportReader implements NetworkTransportReader {
  _FakeTransportReader(this.kind);
  final NetworkTransportKind kind;

  @override
  Future<NetworkTransportKind> readTransport() async => kind;
}

void main() {
  const baseProfile = ServerProfile(
    id: 'srv_1',
    name: 'Home Frigate',
    lanUrl: 'https://192.168.1.100:8971',
    wanUrl: 'https://frigate.example.com',
    username: 'admin',
    lanProbeTimeoutMs: 300,
  );

  group('LanWanRouter', () {
    test('selects LAN when LAN is reachable (including HTTP 401)', () async {
      final prober = _FakeProber((url, timeout, _) async {
        expect(url, 'https://192.168.1.100:8971');
        expect(timeout, const Duration(milliseconds: 300));
        return const ProbeOutcome(
          reachable: true,
          statusCode: 401,
          latencyMs: 14,
        );
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader(null),
      );

      final result = await router.resolve(baseProfile);
      expect(result.mode, ActiveRouteMode.lan);
      expect(result.baseUrl, 'https://192.168.1.100:8971');
      expect(result.latencyMs, 14);
      expect(prober.calls.length, 1);
    });

    test('uses generous 5000ms timeout when only a single URL or public IP is configured', () async {
      const publicOnlyProfile = ServerProfile(
        id: 'srv_pub',
        name: 'Public Only',
        lanUrl: 'https://203.0.113.10:8971',
        username: 'admin',
        lanProbeTimeoutMs: 300,
      );

      final prober = _FakeProber((url, timeout, _) async {
        expect(timeout, const Duration(milliseconds: 5000));
        return const ProbeOutcome(
          reachable: true,
          statusCode: 401,
          latencyMs: 420,
        );
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader(null),
      );

      final result = await router.resolve(publicOnlyProfile);
      expect(result.mode, ActiveRouteMode.wan);
      expect(result.latencyMs, 420);
      expect(isPrivateLanUrl('https://192.168.1.100:8971'), isTrue);
      expect(isPrivateLanUrl('https://203.0.113.10:8971'), isFalse);
    });

    test('falls back to WAN when LAN times out', () async {
      final prober = _FakeProber((url, timeout, _) async {
        if (url.contains('192.168.1.100')) {
          return const ProbeOutcome(reachable: false, error: 'Timeout');
        }
        return const ProbeOutcome(
          reachable: true,
          statusCode: 200,
          latencyMs: 62,
        );
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader(null),
      );

      final result = await router.resolve(baseProfile);
      expect(result.mode, ActiveRouteMode.wan);
      expect(result.baseUrl, 'https://frigate.example.com');
      expect(result.latencyMs, 62);
      expect(prober.calls.length, 2);
    });

    test('surfaces untrusted TLS cert immediately instead of failing over', () async {
      final fakeCert = TlsCertificateInfo(
        host: '192.168.1.100',
        port: 8971,
        subject: 'O=FRIGATE DEFAULT CERT, CN=*',
        issuer: 'O=FRIGATE DEFAULT CERT, CN=*',
        sha256Fingerprint: 'AA:BB:CC:DD',
        validFrom: DateTime.utc(2026, 12, 15),
        validUntil: DateTime.utc(2027, 12, 15),
      );

      final prober = _FakeProber((url, _, _) async {
        return ProbeOutcome(
          reachable: false,
          untrustedCert: fakeCert,
          error: 'Untrusted TLS certificate',
        );
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader(null),
      );

      final result = await router.resolve(baseProfile);
      expect(result.mode, ActiveRouteMode.lan);
      expect(result.untrustedCert?.sha256Fingerprint, 'AA:BB:CC:DD');
      expect(prober.calls.length, 1);
    });

    test('extends LAN probe window when optional SSID hint matches', () async {
      final prober = _FakeProber((url, timeout, _) async {
        return const ProbeOutcome(reachable: true, statusCode: 401, latencyMs: 18);
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader('HomeWiFi_5G'),
      );

      final profile = baseProfile.copyWith(
        enableSsidHint: true,
        lanSsids: const ['homewifi_5g'],
      );

      final result = await router.resolve(profile);
      expect(result.mode, ActiveRouteMode.lan);
      expect(result.matchedSsid, 'HomeWiFi_5G');
      expect(prober.calls.first.$2, const Duration(milliseconds: 800));
    });

    test('skips private LAN probe and connects directly to WAN on pure cellular', () async {
      final prober = _FakeProber((url, timeout, _) async {
        expect(url, 'https://frigate.example.com');
        return const ProbeOutcome(
          reachable: true,
          statusCode: 200,
          latencyMs: 48,
        );
      });

      final router = LanWanRouter(
        prober: prober,
        ssidReader: _FakeSsidReader(null),
        transportReader: _FakeTransportReader(NetworkTransportKind.cellularOnly),
      );

      final result = await router.resolve(baseProfile);
      expect(result.mode, ActiveRouteMode.wan);
      expect(result.baseUrl, 'https://frigate.example.com');
      expect(result.latencyMs, 48);
      expect(prober.calls.length, 1);
    });

    test('uses resolvedBaseUrl from primary WAN 3xx redirect and falls back to fallbackWanUrl on failure', () async {
      final profileWithBackup = baseProfile.copyWith(
        wanUrl: 'http://portal.example.com:8080/frigate',
        fallbackWanUrl: 'https://relay.example.com:8443',
      );
      expect(
        ServerProfile.fromJson(profileWithBackup.toJson()).fallbackWanUrl,
        'https://relay.example.com:8443',
      );

      // 1) Primary WAN resolves 302 redirect to a direct HTTPS endpoint.
      final redirectProber = _FakeProber((url, timeout, _) async {
        if (url.contains('192.168.1.100')) {
          return const ProbeOutcome(reachable: false, error: 'LAN unreachable');
        }
        expect(url, 'http://portal.example.com:8080/frigate');
        expect(timeout, const Duration(milliseconds: 3500));
        return const ProbeOutcome(
          reachable: true,
          statusCode: 401,
          latencyMs: 55,
          resolvedBaseUrl: 'https://203.0.113.5:28973',
        );
      });

      final router1 = LanWanRouter(
        prober: redirectProber,
        ssidReader: _FakeSsidReader(null),
      );
      final res1 = await router1.resolve(profileWithBackup);
      expect(res1.mode, ActiveRouteMode.wan);
      expect(res1.baseUrl, 'https://203.0.113.5:28973');
      expect(res1.latencyMs, 55);

      // 2) Primary WAN fails -> seamlessly falls back to fallbackWanUrl.
      final failoverProber = _FakeProber((url, timeout, _) async {
        if (url == 'https://relay.example.com:8443') {
          expect(timeout, const Duration(milliseconds: 6000));
          return const ProbeOutcome(
            reachable: true,
            statusCode: 401,
            latencyMs: 120,
          );
        }
        return const ProbeOutcome(reachable: false, error: 'Timeout');
      });

      final router2 = LanWanRouter(
        prober: failoverProber,
        ssidReader: _FakeSsidReader(null),
        transportReader: _FakeTransportReader(NetworkTransportKind.cellularOnly),
      );
      final res2 = await router2.resolve(profileWithBackup);
      expect(res2.mode, ActiveRouteMode.wan);
      expect(res2.baseUrl, 'https://relay.example.com:8443');
      expect(failoverProber.calls.map((c) => c.$1).toList(), [
        'http://portal.example.com:8080/frigate',
        'https://relay.example.com:8443',
      ]);
    });

    test('resolveRedirectTargetBaseUrl normalizes target and enforces security guards', () {
      final portalReq = Uri.parse('http://portal.example.com:8080/frigate/api/version');
      expect(
        resolveRedirectTargetBaseUrl(
          requestUri: portalReq,
          locationHeader: 'https://203.0.113.5:28973/api/version',
        ),
        'https://203.0.113.5:28973',
      );
      expect(
        resolveRedirectTargetBaseUrl(
          requestUri: portalReq,
          locationHeader: 'https://203.0.113.5:28973/',
        ),
        'https://203.0.113.5:28973',
      );
      // Blocks silent HTTPS -> HTTP downgrade
      expect(
        resolveRedirectTargetBaseUrl(
          requestUri: Uri.parse('https://portal.example.com/api/version'),
          locationHeader: 'http://203.0.113.5:8971/api/version',
        ),
        isNull,
      );
      // Blocks loopback SSRF redirects in production
      expect(
        resolveRedirectTargetBaseUrl(
          requestUri: portalReq,
          locationHeader: 'http://127.0.0.1:8971/api/version',
        ),
        isNull,
      );
      expect(isReachableFrigateProbeStatus(200), isTrue);
      expect(isReachableFrigateProbeStatus(401), isTrue);
      expect(isReachableFrigateProbeStatus(404), isFalse);
      expect(isReachableFrigateProbeStatus(502), isFalse);
      expect(isReachableFrigateProbeStatus(503), isFalse);
    });

    test('HttpEndpointProber follows 302 redirect and rejects 503/loopback safely', () async {
      final targetServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => targetServer.close(force: true));
      targetServer.listen((req) async {
        req.response.statusCode = HttpStatus.unauthorized; // Frigate 8971 auth
        await req.response.close();
      });

      final portalServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => portalServer.close(force: true));
      portalServer.listen((req) async {
        if (req.uri.path == '/down/api/version') {
          req.response.statusCode = HttpStatus.serviceUnavailable;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.found;
        req.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${targetServer.port}/api/version',
        );
        await req.response.close();
      });

      // Production default blocks loopback redirect targets
      const strictProber = HttpEndpointProber();
      final blocked = await strictProber.probe(
        baseUrl: 'http://127.0.0.1:${portalServer.port}/frigate',
        timeout: const Duration(seconds: 3),
      );
      expect(blocked.reachable, isFalse);

      // With loopback allowed for local test, resolves to direct target URL
      const testProber = HttpEndpointProber(allowLoopbackRedirect: true);
      final ok = await testProber.probe(
        baseUrl: 'http://127.0.0.1:${portalServer.port}/frigate',
        timeout: const Duration(seconds: 3),
      );
      expect(ok.reachable, isTrue);
      expect(ok.statusCode, HttpStatus.unauthorized);
      expect(ok.resolvedBaseUrl, 'http://127.0.0.1:${targetServer.port}');

      // 503 gateway error is treated as unreachable so fallback WAN triggers
      final down = await testProber.probe(
        baseUrl: 'http://127.0.0.1:${portalServer.port}/down',
        timeout: const Duration(seconds: 3),
      );
      expect(down.reachable, isFalse);
      expect(down.statusCode, HttpStatus.serviceUnavailable);
    });
  });

  group('TLS TOFU & Frigate parsing', () {
    test('normalizes and matches SHA-256 fingerprints', () {
      final fp = formatSha256Fingerprint([1, 2, 3, 4]);
      expect(fp.contains(':'), isTrue);
      expect(fingerprintsMatch(fp.toLowerCase().replaceAll(':', ''), fp), isTrue);
      expect(fingerprintsMatch('00:11', fp), isFalse);
    });

    test('extracts frigate_token from Set-Cookie header', () {
      final headers = Headers.fromMap({
        'set-cookie': [
          'frigate_token=eyJhbGciOiJIUzI1NiJ9.payload.sig; Path=/; HttpOnly; SameSite=Strict',
        ],
      });
      expect(
        extractFrigateToken(headers, null),
        'eyJhbGciOiJIUzI1NiJ9.payload.sig',
      );
    });

    test('parses Frigate /api/stats and /api/config into snapshot', () {
      final snapshot = FrigateSystemSnapshot.fromApi(
        statsJson: {
          'service': {
            'version': '0.17.2',
            'uptime': 90061,
            'storage': {
              '/media/frigate/recordings': {
                'total': 102400.0,
                'used': 25600.0,
                'free': 76800.0,
                'mount_type': 'ext4',
              },
            },
          },
          'cpu_usages': {
            'frigate.full_system': {'cpu': '14.5', 'mem': '38.2'},
          },
          'detectors': {
            'ov_gpu': {'inference_speed': 9.4, 'pid': 420},
          },
          'cameras': {
            'front_door': {
              'camera_fps': 15.0,
              'process_fps': 5.0,
              'detection_fps': 2.5,
              'detection_enabled': true,
            },
          },
        },
        configJson: {
          'cameras': {
            'front_door': {
              'enabled': true,
              'detect': {'enabled': true, 'width': 1280, 'height': 720},
              'record': {'enabled': true},
              'snapshots': {'enabled': false},
              'motion': {'enabled': true},
            },
          },
        },
      );

      expect(snapshot.version, '0.17.2');
      expect(snapshot.uptimeSeconds, 90061);
      expect(snapshot.systemCpuPercent, 14.5);
      expect(snapshot.detectors.single.name, 'ov_gpu');
      expect(snapshot.storage.single.usedRatio, closeTo(0.25, 0.001));
      expect(snapshot.cameras.single.name, 'front_door');
      expect(snapshot.cameras.single.detectEnabled, isTrue);
      expect(snapshot.cameras.single.recordEnabled, isTrue);
      expect(snapshot.cameras.single.snapshotsEnabled, isFalse);
    });
  });
}
