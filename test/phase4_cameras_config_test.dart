import 'dart:convert';

import 'package:aguet/core/models/app_preferences.dart';
import 'package:aguet/core/models/frigate_config_models.dart';
import 'package:aguet/core/models/frigate_event_models.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/models/server_profile.dart';
import 'package:aguet/core/network/connection_controller.dart';
import 'package:aguet/core/network/frigate_api_client.dart';
import 'package:aguet/core/network/lan_wan_router.dart';
import 'package:aguet/core/storage/secure_credential_store.dart';
import 'package:aguet/features/cameras/data/onvif_parser.dart';
import 'package:aguet/features/cameras/presentation/cameras_screen.dart';
import 'package:aguet/features/settings/presentation/config_studio_screen.dart';
import 'package:aguet/features/system/application/system_pulse_controller.dart';
import 'package:aguet/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Phase4MockProber implements EndpointProber {
  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async =>
      const ProbeOutcome(reachable: true, statusCode: 401, latencyMs: 6);
}

class _Phase4FakeClient implements FrigateClient {
  String rawYaml = 'detect:\n  enabled: true\n  fps: 5\nrecord:\n  enabled: true\n';
  bool restartCalled = false;
  Map<String, dynamic>? lastPatch;

  @override
  Future<String> getVersion() async => '0.18.4';

  @override
  Future<FrigateSystemSnapshot> fetchSystemSnapshot() async {
    return FrigateSystemSnapshot(
      version: '0.18.4',
      uptimeSeconds: 1800,
      cameras: const [
        FrigateCameraSummary(
          name: 'front_left',
          sourceIp: '192.168.1.90',
          hdStreamName: 'front_left_main',
          subStreamName: 'front_left_sub',
          hdIsHevc: true,
          cameraFps: 15.0,
        ),
      ],
      fetchedAt: DateTime.utc(2026, 12, 15),
    );
  }

  @override
  Future<List<int>?> fetchCameraSnapshot(
    String cameraName, {
    int height = 720,
    String? go2rtcStreamName,
    bool preferHdFrame = false,
  }) async =>
      null;

  @override
  Future<String> exchangeWebRtcOffer({
    required String streamName,
    required String offerSdp,
  }) async =>
      'v=0\r\n';

  @override
  Future<void> setCameraFeature({
    required String cameraName,
    required FrigateCameraFeature feature,
    required bool enabled,
  }) async {}

  @override
  Future<List<FrigateEventItem>> fetchEvents({
    String? camera,
    String? label,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? hasClip,
    bool? hasSnapshot,
    bool? isRetained,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<FrigateEventItem?> fetchEventById(String eventId) async => null;

  @override
  Future<List<int>?> fetchEventThumbnail(String eventId) async => null;

  @override
  Future<List<int>?> fetchEventSnapshot(
    String eventId, {
    bool showBoundingBox = true,
  }) async =>
      null;

  @override
  Future<void> setEventRetain(String eventId, bool retain) async {}

  @override
  Future<void> deleteEvent(String eventId) async {}

  @override
  Future<List<FrigateReviewItem>> fetchReviews({
    String? camera,
    String? label,
    String? severity,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? reviewed,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> markReviewsViewed(
    List<String> reviewIds, {
    bool reviewed = true,
  }) async {}

  @override
  Future<List<FrigateRecordingDaySummary>> fetchRecordingSummary(
    String cameraName,
  ) async =>
      const [];

  @override
  Future<List<FrigateRecordingSegment>> fetchRecordingSegments(
    String cameraName, {
    required int afterEpochSeconds,
    required int beforeEpochSeconds,
  }) async =>
      const [];

  @override
  Future<String> fetchRawConfig() async => rawYaml;

  @override
  Future<Map<String, dynamic>> fetchParsedConfig() async => {
        'detect': {'enabled': true, 'fps': 5},
        'objects': {
          'track': ['person', 'car', 'dog'],
        },
        'record': {
          'enabled': true,
          'alerts': {
            'pre_capture': 10,
            'post_capture': 10,
            'retain': {'days': 14},
          },
          'detections': {
            'pre_capture': 10,
            'post_capture': 10,
            'retain': {'days': 14},
          },
        },
        'review': {
          'alerts': {
            'labels': ['dog'],
          },
          'detections': {
            'labels': ['dog', 'person', 'car'],
          },
        },
        'snapshots': {'enabled': true, 'bounding_box': true},
        'motion': {
          'threshold': 45,
          'contour_area': 30,
          'improve_contrast': true,
        },
      };

  @override
  Future<FrigateConfigSaveResult> saveRawConfig(
    String yamlContent, {
    required bool restart,
  }) async {
    rawYaml = yamlContent;
    if (restart) restartCalled = true;
    return const FrigateConfigSaveResult(
      success: true,
      message: 'Config saved cleanly',
    );
  }

  @override
  Future<FrigateConfigSaveResult> patchConfigStructured(
    Map<String, dynamic> configData, {
    bool requiresRestart = true,
  }) async {
    lastPatch = configData;
    return const FrigateConfigSaveResult(
      success: true,
      message: 'Patch applied',
    );
  }

  @override
  Future<void> restartFrigate() async {
    restartCalled = true;
  }

  @override
  Future<FrigateFfprobeResult> probeRtspStream(String rtspUrl) async =>
      const FrigateFfprobeResult(
        reachable: true,
        videoCodec: 'hevc',
        audioCodec: 'aac',
        width: 3200,
        height: 1800,
        fps: 15,
      );

  @override
  Future<FrigateCameraPtzInfo> fetchCameraPtzInfo(String cameraName) async =>
      FrigateCameraPtzInfo(
        cameraName: cameraName,
        features: const ['pt', 'pt-r'],
        presets: const ['preset_1', 'preset_2'],
      );

  @override
  Future<void> sendCameraPtzCommand({
    required String cameraName,
    required String command,
  }) async {}

  @override
  Future<List<int>> fetchAuthedBinaryUrl(String urlOrPath) async => const [];

  @override
  void close() {}
}

void main() {
  group('Phase 4 ONVIF parser, ffprobe, provisioning patch & YAML diff', () {
    test('parses ONVIF WS-Discovery ProbeMatches XML', () {
      const sampleXml = '''
      <SOAP-ENV:Envelope xmlns:SOAP-ENV="http://www.w3.org/2003/05/soap-envelope"
        xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery">
        <SOAP-ENV:Body>
          <d:ProbeMatches>
            <d:ProbeMatch>
              <d:Scopes>onvif://www.onvif.org/type/video_encoder onvif://www.onvif.org/hardware/IPC-C520WS onvif://www.onvif.org/manufacturer/TP-Link onvif://www.onvif.org/name/Tapo%20C520WS</d:Scopes>
              <d:XAddrs>http://192.168.1.121:2020/onvif/device_service</d:XAddrs>
            </d:ProbeMatch>
          </d:ProbeMatches>
        </SOAP-ENV:Body>
      </SOAP-ENV:Envelope>
      ''';

      final cam = parseOnvifProbeMatchXml(sampleXml);
      expect(cam, isNotNull);
      expect(cam!.ip, '192.168.1.121');
      expect(cam.onvifPort, 2020);
      expect(cam.manufacturer, 'TP-Link');
      expect(cam.hardware, 'IPC-C520WS');
      expect(cam.name, 'Tapo C520WS');
      expect(cam.suggestedCameraId, 'cam_121');
    });

    test('parses Frigate ffprobe JSON and builds go2rtc camera provision patch', () {
      final probe = FrigateFfprobeResult.fromApiResponse([
        {
          'return_code': 0,
          'stdout': {
            'streams': [
              {
                'codec_type': 'video',
                'codec_name': 'hevc',
                'width': 3200,
                'height': 1800,
                'avg_frame_rate': '15/1',
              },
              {
                'codec_type': 'audio',
                'codec_name': 'aac',
              },
            ],
          },
        },
      ]);
      expect(probe.reachable, isTrue);
      expect(probe.summaryText, 'HEVC · 3200×1800 · 15 fps · AAC');

      const draft = CameraProvisionDraft(
        cameraName: 'front_porch',
        mainRtspUrl: 'rtsp://admin:pw@192.168.1.121:554/stream1',
        subRtspUrl: 'rtsp://admin:pw@192.168.1.121:554/stream2',
        useGo2rtc: true,
        detectFps: 5,
        enableOnvifPtz: true,
        onvifHost: '192.168.1.121',
        onvifPort: 2020,
        onvifUser: 'admin',
      );
      final patch = draft.toFrigateConfigPatch();
      final streams = (patch['go2rtc'] as Map)['streams'] as Map;
      expect(streams['front_porch_main'], ['rtsp://admin:pw@192.168.1.121:554/stream1']);
      expect(streams['front_porch_sub'], ['rtsp://admin:pw@192.168.1.121:554/stream2']);

      final camCfg = (patch['cameras'] as Map)['front_porch'] as Map;
      final inputs = (camCfg['ffmpeg'] as Map)['inputs'] as List;
      expect(inputs.length, 2);
      expect((inputs[0] as Map)['path'], 'rtsp://127.0.0.1:8554/front_porch_sub');
      expect((inputs[1] as Map)['path'], 'rtsp://127.0.0.1:8554/front_porch_main');
      expect((camCfg['onvif'] as Map)['port'], 2020);
    });

    test('computes accurate line-by-line YAML diff', () {
      const before = 'detect:\n  fps: 2\nrecord:\n  enabled: true';
      const after = 'detect:\n  fps: 5\nrecord:\n  enabled: true\n  mode: all';
      final diff = computeConfigLineDiff(before, after);
      expect(
        diff.where((l) => l.kind == DiffLineKind.removed).map((l) => l.text),
        ['  fps: 2'],
      );
      expect(
        diff.where((l) => l.kind == DiffLineKind.added).map((l) => l.text),
        ['  fps: 5', '  mode: all'],
      );

      final ptz = FrigateCameraPtzInfo.fromJson('yard', {
        'name': 'yard',
        'features': ['pt', 'pt-r'],
        'presets': ['preset_1', 'preset_2'],
      });
      expect(ptz.isSupported, isTrue);
      expect(ptz.supportsPanTilt, isTrue);
      expect(ptz.supportsZoom, isFalse);
      expect(ptz.presets, ['preset_1', 'preset_2']);
    });
  });

  group('Phase 4 UI widgets', () {
    testWidgets('CamerasScreen scans LAN ONVIF and renders configured cameras', (tester) async {
      const profile = ServerProfile(
        id: 'srv_1',
        name: 'Home',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
      );
      SharedPreferences.setMockInitialValues({
        'aguet.server_profiles': jsonEncode([profile.toJson()]),
        'aguet.active_server_id': 'srv_1',
      });
      final prefs = await SharedPreferences.getInstance();
      final fakeClient = _Phase4FakeClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
            enableConnectivityListenerProvider.overrideWithValue(false),
            enableLiveWsProvider.overrideWithValue(false),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(prober: _Phase4MockProber()),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({required profile, required baseUrl, required credentialStore}) =>
                  fakeClient,
            ),
            onvifDiscoveryFnProvider.overrideWithValue(
              () async => const [
                DiscoveredOnvifCamera(
                  ip: '192.168.1.121',
                  xAddr: 'http://192.168.1.121:2020/onvif/device_service',
                  manufacturer: 'TP-Link',
                  hardware: 'C520WS',
                  onvifPort: 2020,
                ),
              ],
            ),
          ],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: CamerasScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Configured camera from Frigate is listed with H.265 metadata & native Switch controls
      expect(find.text('front_left'), findsOneWidget);
      expect(find.textContaining('H.265'), findsOneWidget);
      expect(find.byType(Switch), findsAtLeastNWidgets(3));

      // Tap LAN ONVIF Scan button
      await tester.tap(find.widgetWithText(FilledButton, '扫描局域网'));
      await tester.pumpAndSettle();

      expect(find.text('TP-Link C520WS'), findsOneWidget);
      expect(find.text('接入'), findsOneWidget);
    });

    testWidgets('ConfigStudioScreen loads visual form and previews YAML diff', (tester) async {
      const profile = ServerProfile(
        id: 'srv_1',
        name: 'Home',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
      );
      SharedPreferences.setMockInitialValues({
        'aguet.server_profiles': jsonEncode([profile.toJson()]),
        'aguet.active_server_id': 'srv_1',
      });
      final prefs = await SharedPreferences.getInstance();
      final fakeClient = _Phase4FakeClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
            enableConnectivityListenerProvider.overrideWithValue(false),
            enableLiveWsProvider.overrideWithValue(false),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(prober: _Phase4MockProber()),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({required profile, required baseUrl, required credentialStore}) =>
                  fakeClient,
            ),
          ],
          child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: ConfigStudioScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全局检测与追踪目标'), findsOneWidget);
      // Uses aligned Checkbox grids & 2-row sliders with zero FilterChip widgets
      expect(find.byType(FilterChip), findsNothing);
      expect(find.byType(Checkbox), findsAtLeastNWidgets(7));

      // Switch to Raw YAML tab and open Diff confirmation
      await tester.tap(find.text('原始 YAML'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'detect:\n  enabled: true\n  fps: 8\nrecord:\n  enabled: true\n',
      );
      await tester.tap(find.text('核对变更并保存'));
      await tester.pumpAndSettle();

      expect(find.text('确认配置变更差异'), findsOneWidget);
      expect(find.text('+   fps: 8'), findsOneWidget);
    });
  });
}
