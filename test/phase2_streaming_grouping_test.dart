import 'dart:convert';
import 'dart:io';

import 'package:aguet/core/models/camera_grouping.dart';
import 'package:aguet/core/models/connection_state.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/network/frigate_ws_client.dart';
import 'package:aguet/core/system/screen_wakelock.dart';
import 'package:aguet/features/live/streaming/media_kit_player_view.dart';
import 'package:aguet/features/live/streaming/mse_ws_bridge.dart';
import 'package:aguet/features/live/streaming/stream_strategy.dart';
import 'package:aguet/features/live/streaming/webrtc_player_view.dart';
import 'package:aguet/features/system/application/system_pulse_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Same-IP multi-channel camera tracing & grouping', () {
    test('traces through go2rtc loopback and Frigate env templates to real device IP', () {
      final go2rtcStreams = {
        'yard_wide': [
          'ffmpeg:rtsp://admin:{FRIGATE_RTSP_PASSWORD}@192.168.1.88:554/h264Preview_01_main#video=copy',
        ],
        'yard_zoom': [
          'rtsp://admin:{FRIGATE_RTSP_PASSWORD}@192.168.1.88:554/h264Preview_02_main',
        ],
      };

      final wideInfo = resolveCameraSourceInfo(
        cameraName: 'yard_wide',
        cameraConfig: {
          'ffmpeg': {
            'inputs': [
              {'path': 'rtsp://127.0.0.1:8554/yard_wide'},
            ],
          },
        },
        go2rtcStreams: go2rtcStreams,
      );

      final zoomInfo = resolveCameraSourceInfo(
        cameraName: 'yard_zoom',
        cameraConfig: {
          'ffmpeg': {
            'inputs': [
              {'path': 'rtsp://127.0.0.1:8554/yard_zoom'},
            ],
          },
        },
        go2rtcStreams: go2rtcStreams,
      );

      expect(wideInfo.sourceIp, '192.168.1.88');
      expect(wideInfo.go2rtcStreamName, 'yard_wide');
      expect(wideInfo.channelLabel, 'CH 1');

      expect(zoomInfo.sourceIp, '192.168.1.88');
      expect(zoomInfo.go2rtcStreamName, 'yard_zoom');
      expect(zoomInfo.channelLabel, 'CH 2');
    });

    test('distinguishes HD record stream from detect sub stream even when detect is listed first', () {
      final go2rtcStreams = {
        'front_left_sub': ['rtsp://admin:pw@192.168.1.90:554/stream2'],
        'front_left': ['rtsp://admin:pw@192.168.1.90:554/stream1'],
      };

      final info = resolveCameraSourceInfo(
        cameraName: 'front_left',
        cameraConfig: {
          'ffmpeg': {
            'inputs': [
              {
                'path': 'rtsp://127.0.0.1:8554/front_left_sub',
                'roles': ['detect'],
              },
              {
                'path': 'rtsp://127.0.0.1:8554/front_left',
                'roles': ['record'],
              },
            ],
          },
        },
        go2rtcStreams: go2rtcStreams,
      );

      expect(info.hdStreamName, 'front_left');
      expect(info.subStreamName, 'front_left_sub');
      expect(info.hdRtspUrl, 'rtsp://admin:pw@192.168.1.90:554/stream1');
      expect(info.subRtspUrl, 'rtsp://admin:pw@192.168.1.90:554/stream2');
    });

    test('merges same-IP cameras and supports per-group split override', () {
      const cameras = [
        FrigateCameraSummary(
          name: 'yard_wide',
          sourceIp: '192.168.1.88',
          channelLabel: 'CH 1',
        ),
        FrigateCameraSummary(
          name: 'yard_zoom',
          sourceIp: '192.168.1.88',
          channelLabel: 'CH 2',
        ),
        FrigateCameraSummary(
          name: 'garage',
          sourceIp: '192.168.1.91',
        ),
      ];

      expect(hasAnySameIpCameraGroup(cameras), isTrue);

      // Default merged
      final mergedCards = buildLiveCameraCards(
        cameras,
        const CameraLayoutPreferences(
          mergeSameIpCameras: true,
          selectedCameraByGroup: {'192.168.1.88': 'yard_zoom'},
        ),
      );
      expect(mergedCards.length, 2);
      expect(mergedCards.first.isMerged, isTrue);
      expect(mergedCards.first.activeCamera.name, 'yard_zoom');
      expect(mergedCards.first.channelChipLabel(cameras[0]), 'wide');
      expect(mergedCards.first.channelChipLabel(cameras[1]), 'zoom');
      expect(mergedCards.last.activeCamera.name, 'garage');

      // Per-IP override splits .88 into 2 separate cards
      final splitCards = buildLiveCameraCards(
        cameras,
        const CameraLayoutPreferences(
          mergeSameIpCameras: true,
          groupOverrides: {'192.168.1.88': false},
        ),
      );
      expect(splitCards.length, 3);
      expect(splitCards[0].isMerged, isFalse);
      expect(splitCards[0].canMergeWithSiblings, isTrue);
      expect(splitCards[1].isMerged, isFalse);
      expect(splitCards[2].canMergeWithSiblings, isFalse);
    });

    test('applies custom cameraOrder to standalone cards, merged groups, and newly added cameras', () {
      const cameras = [
        FrigateCameraSummary(name: 'front_left', sourceIp: '192.168.1.10'),
        FrigateCameraSummary(name: 'front_right', sourceIp: '192.168.1.11'),
        FrigateCameraSummary(name: 'indoor_1f', sourceIp: '192.168.1.50'),
        FrigateCameraSummary(name: 'indoor_2f', sourceIp: '192.168.1.50'),
        FrigateCameraSummary(name: 'indoor_3f', sourceIp: 'indoor-3f.lan'),
        FrigateCameraSummary(name: 'yard_new', sourceIp: '192.168.1.12'),
      ];

      final cards = buildLiveCameraCards(
        cameras,
        const CameraLayoutPreferences(
          mergeSameIpCameras: true,
          cameraOrder: [
            'indoor_3f',
            'indoor_2f',
            'indoor_1f',
            'front_right',
            'front_left',
          ],
        ),
      );

      expect(cards.length, 5);
      expect(cards[0].activeCamera.name, 'indoor_3f');
      expect(cards[1].isMerged, isTrue);
      expect(
        cards[1].cameras.map((c) => c.name).toList(),
        ['indoor_2f', 'indoor_1f'],
      );
      expect(cards[2].activeCamera.name, 'front_right');
      expect(cards[3].activeCamera.name, 'front_left');
      // Unordered camera appends at end preserving original server order
      expect(cards[4].activeCamera.name, 'yard_new');
    });

    test('ScreenWakelockController stays awake while any live/fullscreen token is held', () {
      final calls = <bool>[];
      final wakelock = ScreenWakelockController((enabled) async {
        calls.add(enabled);
      });

      expect(wakelock.isAwake, isFalse);
      wakelock.acquire('live_card:1');
      wakelock.acquire('live_card:2');
      wakelock.acquire('fullscreen_live:1');
      expect(wakelock.isAwake, isTrue);
      expect(wakelock.activeCount, 3);
      expect(calls, [true]);

      wakelock.release('live_card:1');
      wakelock.release('live_card:2');
      expect(wakelock.isAwake, isTrue);
      expect(calls, [true]);

      wakelock.release('fullscreen_live:1');
      expect(wakelock.isAwake, isFalse);
      expect(calls, [true, false]);
    });
  });

  group('Frigate /ws live message reducer', () {
    test('updates motion, detected object label, runtime state, and preserves sourceIp on stats', () {
      final initial = FrigateSystemSnapshot(
        version: '0.17.2',
        uptimeSeconds: 100,
        cameras: const [
          FrigateCameraSummary(
            name: 'front_door',
            detectEnabled: true,
            sourceIp: '192.168.1.88',
            go2rtcStreamName: 'front_door_hd',
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 15),
      );

      final withMotion = applyFrigateWsMessage(
        initial,
        const FrigateWsMessage(topic: 'front_door/motion', payload: 'ON'),
      );
      expect(withMotion.cameras.single.motionActive, isTrue);

      final withPerson = applyFrigateWsMessage(
        withMotion,
        FrigateWsMessage(
          topic: 'events',
          payload: jsonEncode({
            'type': 'new',
            'after': {'camera': 'front_door', 'label': 'person'},
          }),
        ),
      );
      expect(withPerson.cameras.single.activeObjectLabel, 'person');

      final ended = applyFrigateWsMessage(
        withPerson,
        FrigateWsMessage(
          topic: 'events',
          payload: jsonEncode({
            'type': 'end',
            'after': {'camera': 'front_door', 'label': 'person'},
          }),
        ),
      );
      expect(ended.cameras.single.activeObjectLabel, isNull);

      final detectOff = applyFrigateWsMessage(
        ended,
        const FrigateWsMessage(topic: 'front_door/detect/state', payload: 'OFF'),
      );
      expect(detectOff.cameras.single.detectEnabled, isFalse);

      final afterStats = applyFrigateWsMessage(
        detectOff,
        FrigateWsMessage(
          topic: 'stats',
          payload: jsonEncode({
            'cameras': {
              'front_door': {'camera_fps': 20.0, 'detection_enabled': false},
            },
            'detectors': {
              'ov': {'inference_speed': 7.5},
            },
          }),
        ),
      );
      expect(afterStats.cameras.single.cameraFps, 20.0);
      expect(afterStats.cameras.single.sourceIp, '192.168.1.88');
      expect(afterStats.cameras.single.go2rtcStreamName, 'front_door_hd');
      expect(afterStats.detectors.single.inferenceSpeedMs, 7.5);
    });
  });

  group('Adaptive streaming ladder', () {
    test('prefers WebRTC on LAN for H.264, RTSP for H.265, and MSE on WAN', () {
      final lanH264 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.lan,
        isWeb: false,
        hasRtspFallback: true,
        isHevc: false,
      );
      expect(lanH264, const [
        ActiveStreamTransport.webRtc,
        ActiveStreamTransport.rtsp,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      final lanH265 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.lan,
        isWeb: false,
        hasRtspFallback: true,
        isHevc: true,
      );
      expect(lanH265, const [
        ActiveStreamTransport.rtsp,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      final wanH264 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.wan,
        isWeb: false,
        hasRtspFallback: true,
        isHevc: false,
      );
      expect(wanH264, const [
        ActiveStreamTransport.mse,
        ActiveStreamTransport.webRtc,
        ActiveStreamTransport.snapshot,
      ]);

      final wanH265 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.wan,
        isWeb: false,
        hasRtspFallback: true,
        isHevc: true,
      );
      expect(wanH265, const [
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      final wanExplicitRtsp = buildStreamFallbackLadder(
        preferred: LiveStreamMode.rtsp,
        routeMode: ActiveRouteMode.wan,
        isWeb: false,
        hasRtspFallback: true,
        isHevc: true,
      );
      expect(wanExplicitRtsp, const [
        ActiveStreamTransport.rtsp,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      final webH265 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.lan,
        isWeb: true,
        hasRtspFallback: true,
        isHevc: true,
      );
      expect(webH265, const [
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      final webH264 = buildStreamFallbackLadder(
        preferred: LiveStreamMode.auto,
        routeMode: ActiveRouteMode.lan,
        isWeb: true,
        hasRtspFallback: true,
        isHevc: false,
      );
      expect(webH264, const [
        ActiveStreamTransport.webRtc,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ]);

      // Docker bridge ICE candidate rewrite injects reachable host IP
      const dockerSdp =
          'v=0\r\na=candidate:1 1 udp 2130706431 172.18.0.2 8555 typ host\r\n';
      final fixedSdp = injectServerHostIceCandidates(dockerSdp, '192.168.1.100');
      expect(
        fixedSdp,
        contains('a=candidate:1 1 udp 2130706431 192.168.1.100 8555 typ host'),
      );

      expect(
        buildGo2RtcWebRtcWsUrl('https://192.168.1.100:8971/', 'front_door'),
        'wss://192.168.1.100:8971/live/webrtc/api/ws?src=front_door',
      );
      expect(
        buildGo2RtcMseWsUrl('https://example.com:8971/', 'front_left_main'),
        'wss://example.com:8971/live/mse/api/ws?src=front_left_main',
      );
      expect(
        buildGo2RtcMseMp4Url('https://192.168.1.100:8971/', 'front_door'),
        'https://192.168.1.100:8971/api/go2rtc/api/stream.mp4?src=front_door',
      );
    });

    test('libmpv helper skips HTTP auth headers for RTSP and ignores benign HEVC startup logs', () {
      expect(
        buildMediaKitHttpHeaders(
          'rtsp://192.168.1.100:8554/front_left_main',
          'jwt-secret',
        ),
        isNull,
      );
      expect(
        buildMediaKitHttpHeaders(
          'https://192.168.1.100:8971/api/go2rtc/api/stream.mp4?src=front_left_main',
          'jwt-secret',
        ),
        {
          'Cookie': 'frigate_token=jwt-secret',
          'Authorization': 'Bearer jwt-secret',
        },
      );

      // Benign HEVC IDR startup / decoder fallback logs must NOT abort RTSP
      expect(
        isFatalMediaKitError('Could not find ref with POC 14'),
        isFalse,
      );
      expect(
        isFatalMediaKitError('non-existing PPS 0 referenced'),
        isFalse,
      );
      expect(
        isFatalMediaKitError('Error initializing hwdec mediacodec'),
        isFalse,
      );
      expect(
        isFatalMediaKitError('Error setting option profile=low-latency'),
        isFalse,
      );

      // Genuine transport/open errors must immediately advance fallback ladder
      expect(
        isFatalMediaKitError('Failed to open rtsp://192.168.1.100:8554/cam'),
        isTrue,
      );
      expect(
        isFatalMediaKitError('tcp: Connection refused'),
        isTrue,
      );
      expect(
        isFatalMediaKitError('Server returned 401 Unauthorized'),
        isTrue,
      );
    });

    test('Go2RtcMseWsBridge relays fMP4 frames over local HTTP and refreshes expired JWT', () async {
      final initBytes = utf8.encode('ftyp_moov_init_segment');
      final frameBytes = utf8.encode('moof_mdat_keyframe_payload');
      String? receivedMseRequest;
      var wsAttempts = 0;

      final mockFrigate = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => mockFrigate.close(force: true));

      mockFrigate.listen((HttpRequest req) async {
        wsAttempts++;
        final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        if (!cookie.contains('frigate_token=fresh-jwt')) {
          req.response
            ..statusCode = HttpStatus.unauthorized
            ..write('Unauthorized');
          await req.response.close();
          return;
        }
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((dynamic msg) {
          if (msg is String) {
            receivedMseRequest = msg;
            ws.add(jsonEncode({
              'type': 'mse',
              'value': 'video/mp4; codecs="hvc1.1.6.L153.B0,mp4a.40.2"',
            }));
            ws.add(initBytes);
            ws.add(frameBytes);
            ws.close();
          }
        });
      });

      final bridge = Go2RtcMseWsBridge(
        wsUrl: 'ws://127.0.0.1:${mockFrigate.port}/live/mse/api/ws?src=cam_hd',
        trustedSha256: null,
        jwtToken: 'expired-jwt',
        onRefreshJwtToken: () async => 'fresh-jwt',
      );
      addTearDown(bridge.close);

      final localUrl = await bridge.start();
      expect(localUrl, startsWith('http://127.0.0.1:'));
      expect(localUrl, endsWith('/stream.mp4'));
      expect(wsAttempts, 2);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final httpReq = await client.getUrl(Uri.parse(localUrl));
      final httpResp = await httpReq.close();
      expect(httpResp.statusCode, HttpStatus.ok);
      expect(httpResp.headers.value(HttpHeaders.contentTypeHeader), 'video/mp4');
      expect(httpResp.headers.value('Accept-Ranges'), 'none');

      final collected = <int>[];
      await for (final chunk in httpResp) {
        collected.addAll(chunk);
      }

      expect(receivedMseRequest, contains('"type":"mse"'));
      expect(receivedMseRequest, contains('hvc1.1.6.L153.B0'));
      expect(collected, [...initBytes, ...frameBytes]);
    });

    test('MediaKitFirstFrameGate blocks premature black-surface ready until real playback advances', () {
      final gate = MediaKitFirstFrameGate();

      // Header parsed / SetSurfaceSize emits 1920x1080 while buffering -> NOT ready!
      expect(gate.onVideoDimensions(1920, 1080), isFalse);
      expect(gate.onBufferingChanged(true), isFalse);
      expect(gate.isReady, isFalse);
      expect(gate.canArmSafetyFallback, isFalse);

      // Initial live PTS jump (e.g. 42s) while still buffering -> NOT ready!
      expect(gate.onPositionChanged(const Duration(seconds: 42)), isFalse);
      expect(gate.isReady, isFalse);

      // Buffering clears, first tiny tick -> still waiting for real frame progression
      expect(gate.onBufferingChanged(false), isFalse);
      expect(gate.canArmSafetyFallback, isTrue);
      expect(
        gate.onPositionChanged(const Duration(seconds: 42, milliseconds: 40)),
        isFalse,
      );
      expect(gate.isReady, isFalse);

      // Position genuinely advances past baseline -> NOW ready (real pixels on screen)
      expect(
        gate.onPositionChanged(const Duration(seconds: 42, milliseconds: 100)),
        isTrue,
      );
      expect(gate.isReady, isTrue);

      // Reset for stream/quality switch + verify low-FPS safety fallback works
      gate.reset();
      expect(gate.isReady, isFalse);
      expect(gate.onSafetyTimeout(), isFalse); // cannot trigger before dimensions
      gate.onVideoDimensions(1280, 720);
      gate.onBufferingChanged(false);
      expect(gate.onSafetyTimeout(), isTrue);
      expect(gate.isReady, isTrue);
    });
  });
}
