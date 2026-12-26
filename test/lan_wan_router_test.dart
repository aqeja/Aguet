import 'package:aguet/core/models/connection_state.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/models/server_profile.dart';
import 'package:aguet/core/network/frigate_api_client.dart';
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
