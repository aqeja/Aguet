import 'dart:convert';
import 'dart:io';

import 'package:aguet/core/models/app_preferences.dart';
import 'package:aguet/core/models/frigate_config_models.dart';
import 'package:aguet/core/models/frigate_event_models.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/models/notification_channel.dart';
import 'package:aguet/core/models/server_profile.dart';
import 'package:aguet/core/network/connection_controller.dart';
import 'package:aguet/core/network/frigate_api_client.dart';
import 'package:aguet/core/network/lan_wan_router.dart';
import 'package:aguet/core/storage/secure_credential_store.dart';
import 'package:aguet/features/events/application/events_controller.dart';
import 'package:aguet/features/events/presentation/events_screen.dart';
import 'package:aguet/features/events/presentation/recording_timeline_view.dart';
import 'package:aguet/features/events/presentation/widgets/clip_video_player.dart';
import 'package:aguet/features/events/presentation/widgets/event_object_badge.dart';
import 'package:aguet/features/events/presentation/widgets/vod_hls_proxy.dart';
import 'package:aguet/features/live/streaming/adaptive_camera_player.dart';
import 'package:aguet/features/settings/presentation/notification_channels_screen.dart';
import 'package:aguet/features/system/application/system_pulse_controller.dart';
import 'package:aguet/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Phase3MockProber implements EndpointProber {
  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    return const ProbeOutcome(reachable: true, statusCode: 401, latencyMs: 8);
  }
}

class _PassthroughHttpOverrides extends HttpOverrides {}

class _Phase3FakeClient implements FrigateClient {
  final List<FrigateEventItem> events = [
    const FrigateEventItem(
      id: 'evt_person_1',
      camera: 'front_left',
      label: 'person',
      startTime: 1765770000,
      endTime: 1765770022,
      topScore: 0.91,
      hasClip: true,
      hasSnapshot: true,
      zones: ['driveway'],
    ),
  ];

  final List<FrigateReviewItem> reviews = [
    const FrigateReviewItem(
      id: 'rev_alert_1',
      camera: 'front_left',
      startTime: 1765770000,
      endTime: 1765770025,
      severity: 'alert',
      hasBeenReviewed: false,
      objects: ['person'],
      detections: ['evt_person_1'],
    ),
  ];

  @override
  Future<String> getVersion() async => '0.17.2';

  @override
  Future<FrigateSystemSnapshot> fetchSystemSnapshot() async {
    return FrigateSystemSnapshot(
      version: '0.17.2',
      uptimeSeconds: 3600,
      cameras: const [FrigateCameraSummary(name: 'front_left', cameraFps: 15)],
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

  bool enforceTimeWindow = false;
  final List<({num? after, num? before, int limit})> eventQueries = [];
  final List<({num? after, num? before, int limit})> reviewQueries = [];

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
  }) async {
    eventQueries.add((
      after: afterEpochSeconds,
      before: beforeEpochSeconds,
      limit: limit,
    ));
    if (!enforceTimeWindow) return events;
    // Simulate Frigate inclusive/exclusive timestamp paging (ordered newest first)
    final filtered = events.where((e) {
      if (afterEpochSeconds != null && e.startTime < afterEpochSeconds) {
        return false;
      }
      if (beforeEpochSeconds != null && e.startTime > beforeEpochSeconds) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
    return filtered.take(limit).toList();
  }

  @override
  Future<FrigateEventItem?> fetchEventById(String eventId) async {
    for (final e in events) {
      if (e.id == eventId) return e;
    }
    return null;
  }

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
  Future<void> deleteEvent(String eventId) async {
    events.removeWhere((e) => e.id == eventId);
  }

  @override
  Future<List<FrigateReviewItem>> fetchReviews({
    String? camera,
    String? label,
    String? severity,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? reviewed,
    int limit = 50,
  }) async {
    reviewQueries.add((
      after: afterEpochSeconds,
      before: beforeEpochSeconds,
      limit: limit,
    ));
    if (!enforceTimeWindow) return reviews;
    final filtered = reviews.where((r) {
      if (afterEpochSeconds != null && r.startTime < afterEpochSeconds) {
        return false;
      }
      if (beforeEpochSeconds != null && r.startTime > beforeEpochSeconds) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
    return filtered.take(limit).toList();
  }

  @override
  Future<void> markReviewsViewed(
    List<String> reviewIds, {
    bool reviewed = true,
  }) async {}

  @override
  Future<List<FrigateRecordingDaySummary>> fetchRecordingSummary(
    String cameraName,
  ) async {
    return const [
      FrigateRecordingDaySummary(
        day: '2026-12-15',
        events: 3,
        hours: [
          FrigateRecordingHourSummary(
            hour: 14,
            durationSeconds: 3600,
            motion: 120,
            objects: 2,
            events: 1,
          ),
        ],
      ),
    ];
  }

  @override
  Future<List<FrigateRecordingSegment>> fetchRecordingSegments(
    String cameraName, {
    required int afterEpochSeconds,
    required int beforeEpochSeconds,
  }) async =>
      [
        FrigateRecordingSegment(
          id: 'seg_1',
          startTime: afterEpochSeconds.toDouble(),
          endTime: (afterEpochSeconds + 120).toDouble(),
          duration: 120,
          motion: 10,
          objects: 1,
        ),
      ];

  @override
  Future<String> fetchRawConfig() async => '';

  @override
  Future<Map<String, dynamic>> fetchParsedConfig() async => const {};

  @override
  Future<FrigateConfigSaveResult> saveRawConfig(
    String yamlContent, {
    required bool restart,
  }) async =>
      const FrigateConfigSaveResult(success: true, message: 'OK');

  @override
  Future<FrigateConfigSaveResult> patchConfigStructured(
    Map<String, dynamic> configData, {
    bool requiresRestart = true,
  }) async =>
      const FrigateConfigSaveResult(success: true, message: 'OK');

  @override
  Future<void> restartFrigate() async {}

  @override
  Future<FrigateFfprobeResult> probeRtspStream(String rtspUrl) async =>
      const FrigateFfprobeResult(reachable: true, videoCodec: 'hevc');

  @override
  Future<FrigateCameraPtzInfo> fetchCameraPtzInfo(String cameraName) async =>
      FrigateCameraPtzInfo(cameraName: cameraName);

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
  group('Phase 3 models & URL builders', () {
    test('parses Frigate events, review items, and recording summaries', () {
      final event = FrigateEventItem.fromJson({
        'id': '1765770000.123-abc',
        'camera': 'front_left',
        'label': 'person',
        'sub_label': ['delivery', 0.88],
        'top_score': 0.93,
        'start_time': 1765770000.0,
        'end_time': 1765770018.5,
        'has_clip': true,
        'has_snapshot': true,
        'retain_indefinitely': true,
        'zones': ['front_gate'],
      });
      expect(event.id, '1765770000.123-abc');
      expect(event.subLabel, 'delivery');
      expect(event.topScore, 0.93);
      expect(event.duration?.inSeconds, 18);
      expect(event.zones, ['front_gate']);

      final review = FrigateReviewItem.fromJson({
        'id': 'rev_1',
        'camera': 'front_left',
        'severity': 'alert',
        'start_time': 1765770000,
        'has_been_reviewed': false,
        'data': {
          'objects': ['person', 'car'],
          'detections': ['1765770000.123-abc'],
          'zones': ['driveway'],
        },
      });
      expect(review.isAlert, isTrue);
      expect(review.primaryEventId, '1765770000.123-abc');
      expect(review.objects, ['person', 'car']);

      final summary = FrigateRecordingDaySummary.fromJson({
        'day': '2026-12-15',
        'events': 5,
        'hours': [
          {'hour': '09', 'duration': 3600, 'motion': 42, 'objects': 2, 'events': 1},
          {'hour': '18', 'duration': 1800, 'motion': 10, 'objects': 0, 'events': 0},
        ],
      });
      expect(summary.totalDurationSeconds, 5400);
      expect(summary.hourAt(9)?.objects, 2);

      expect(
        buildEventVodBaseUrl('https://192.168.1.100:8971/', 'evt_1'),
        'https://192.168.1.100:8971/vod/event/evt_1',
      );
      expect(
        buildRecordingVodBaseUrl(
          baseUrl: 'https://192.168.1.100:8971/',
          cameraName: 'front_left',
          startEpochSeconds: 1000,
          endEpochSeconds: 1300,
        ),
        'https://192.168.1.100:8971/vod/front_left/start/1000/end/1300',
      );
      final compressedUrl = buildPaddedEventCompressedClipUrl(
        'https://example.com:8971/',
        FrigateEventItem(
          id: 'evt_1',
          camera: 'front_right',
          label: 'car',
          startTime: 2000.4,
          endTime: 2050.0,
          hasClip: true,
        ),
        now: DateTime.fromMillisecondsSinceEpoch(3000 * 1000),
      );
      expect(compressedUrl, contains('/api/aguet/clip?'));
      expect(compressedUrl, contains('camera=front_right'));
      expect(compressedUrl, contains('start=1990'));
      expect(compressedUrl, contains('end=2010'));
      expect(compressedUrl, contains('max_duration=20'));
      expect(compressedUrl, contains('height=1080'));
      final remuxUrl = buildPaddedEventRemuxClipUrl(
        'https://192.168.1.50:8971/',
        FrigateEventItem(
          id: 'evt_1',
          camera: 'front_right',
          label: 'car',
          startTime: 2000.4,
          endTime: 2050.0,
          hasClip: true,
        ),
        now: DateTime.fromMillisecondsSinceEpoch(3000 * 1000),
      );
      expect(remuxUrl, contains('/api/aguet/clip?'));
      expect(remuxUrl, contains('mode=remux'));
      expect(remuxUrl, contains('start=1990'));
      expect(remuxUrl, contains('end=2010'));
      expect(remuxUrl, contains('max_duration=20'));
      expect(
        buildEventClipUrl('https://192.168.1.100:8971/', 'evt_1'),
        'https://192.168.1.100:8971/api/events/evt_1/clip.mp4',
      );
      expect(
        buildRecordingClipUrl(
          baseUrl: 'https://192.168.1.100:8971/',
          cameraName: 'front_left',
          startEpochSeconds: 1000,
          endEpochSeconds: 1300,
        ),
        'https://192.168.1.100:8971/api/front_left/start/1000/end/1300/clip.mp4',
      );
      final longEvent = FrigateEventItem(
        id: 'evt_long',
        camera: 'front_left',
        label: 'person',
        startTime: 2000.4,
        endTime: 2150.2,
        hasClip: true,
      );
      final ongoingEvent = FrigateEventItem(
        id: 'evt_ongoing',
        camera: 'front_left',
        label: 'person',
        startTime: 2000.4,
        hasClip: true,
      );
      // Always strictly [startTime - 10s, startTime + 10s] (20s total) even for
      // multi-minute or ongoing events
      expect(
        buildPaddedEventClipUrl(
          'https://192.168.1.100:8971/',
          longEvent,
          now: DateTime.fromMillisecondsSinceEpoch(3000 * 1000),
        ),
        'https://192.168.1.100:8971/api/front_left/start/1990/end/2010/clip.mp4',
      );
      expect(
        buildPaddedEventClipUrl(
          'https://192.168.1.100:8971/',
          ongoingEvent,
          now: DateTime.fromMillisecondsSinceEpoch(3000 * 1000),
        ),
        'https://192.168.1.100:8971/api/front_left/start/1990/end/2010/clip.mp4',
      );
      // Clamped to `now` when triggered less than 10s ago
      expect(
        buildPaddedEventClipUrl(
          'https://192.168.1.100:8971/',
          ongoingEvent,
          now: DateTime.fromMillisecondsSinceEpoch(2003 * 1000),
        ),
        'https://192.168.1.100:8971/api/front_left/start/1990/end/2003/clip.mp4',
      );
    });

    test('serializes notification channel & builds signed Feishu interactive card', () {
      const channel = NotificationChannelConfig(
        id: 'ch_1',
        name: 'Home Security Feishu',
        type: NotificationChannelType.feishuBot,
        webhookUrl: 'https://open.feishu.cn/open-apis/bot/v2/hook/demo',
        cameraFilters: ['front_left'],
        labelFilters: ['person'],
        hasSigningSecret: true,
      );

      final roundTrip = NotificationChannelConfig.fromJson(channel.toJson());
      expect(roundTrip.name, 'Home Security Feishu');
      expect(roundTrip.type, NotificationChannelType.feishuBot);
      expect(roundTrip.resolveDeepLink('evt_42'), 'aguet://event/evt_42');

      final payload = buildNotificationTestPayload(
        channel: channel,
        signingSecret: 'test-secret',
        sampleEventId: 'evt_42',
        timestampSeconds: 1765770000,
      );
      expect(payload['msg_type'], 'interactive');
      expect(payload['timestamp'], '1765770000');
      expect(payload['sign'], isNotEmpty);
      expect(jsonEncode(payload), contains('aguet://event/evt_42'));
      expect(exportBridgeConfigJson(channel), contains('<STORED_IN_AGUET_KEYSTORE>'));
    });

    test('assigns distinct icons and colors for person, dog, car, and package', () {
      final person = resolveEventObjectVisual('person', Brightness.light);
      final dog = resolveEventObjectVisual('dog', Brightness.light);
      final car = resolveEventObjectVisual('car', Brightness.light);
      final pkg = resolveEventObjectVisual('package', Brightness.light);

      expect(person.icon, isNot(dog.icon));
      expect(person.background, isNot(dog.background));
      expect(dog.background, isNot(car.background));
      expect(car.background, isNot(pkg.background));

      expect(localizeFrigateLabel('person', const Locale('zh')), '人物');
      expect(localizeFrigateLabel('dog', const Locale('zh')), '狗');
      expect(localizeFrigateLabel('car', const Locale('zh')), '汽车');
      expect(localizeFrigateLabel('package', const Locale('zh')), '包裹');
      expect(localizeFrigateLabel('person', const Locale('en')), 'Person');
      expect(localizeFrigateLabel('dog', const Locale('en')), 'Dog');

      // Multi-select object filter query formatting
      final f1 = const EventsFilterState().toggleLabel('person').toggleLabel('car');
      expect(f1.labelsQueryParam, 'car,person');
      expect(f1.toggleLabel('car').labelsQueryParam, 'person');
    });

    test(
      'FrigateVodHlsProxy refreshes expired JWT and falls back to video-only playlist on 502 audio mismatch',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        final initBytes = utf8.encode('video_only_init_mp4');
        final segBytes = utf8.encode('video_only_seg1_m4s');
        var refreshCount = 0;

        server.listen((HttpRequest req) async {
          final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
          if (!cookie.contains('frigate_token=valid-jwt')) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..write('Unauthorized');
            await req.response.close();
            return;
          }

          final path = req.uri.path;
          if (path.endsWith('/master.m3u8')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
              ..write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3000000\nindex-v1-a1.m3u8\n');
          } else if (path.endsWith('/index-v1-a1.m3u8')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
              ..write('#EXTM3U\n#EXT-X-MAP:URI="init-v1-a1-x3.mp4"\n#EXTINF:10.0,\nseg-1-v1-a1-x3.m4s\n#EXT-X-ENDLIST\n');
          } else if (path.endsWith('/seg-1-v1-a1-x3.m4s')) {
            // Simulate nginx-vod track count mismatch 502 on mixed audio clips
            req.response
              ..statusCode = HttpStatus.badGateway
              ..write('track count mismatch');
          } else if (path.endsWith('/index-v1.m3u8')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
              ..write('#EXTM3U\n#EXT-X-MAP:URI="init-v1-x3.mp4"\n#EXTINF:10.0,\nseg-1-v1-x3.m4s\n#EXT-X-ENDLIST\n');
          } else if (path.endsWith('/init-v1-x3.mp4')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('video', 'mp4')
              ..add(initBytes);
          } else if (path.endsWith('/seg-1-v1-x3.m4s')) {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('video', 'iso.segment')
              ..add(segBytes);
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
        });

        final proxy = FrigateVodHlsProxy(
          vodBaseUrl: 'http://127.0.0.1:${server.port}/vod/event/evt_1',
          trustedSha256: null,
          jwtToken: 'stale-jwt',
          onRefreshJwtToken: () async {
            refreshCount++;
            return 'valid-jwt';
          },
        );
        addTearDown(proxy.close);

        final playlistUrl = await proxy.start();
        expect(refreshCount, 1);
        expect(playlistUrl, endsWith('/index-v1.m3u8'));

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        // 1. Fetch resolved playlist
        final plResp = await (await client.getUrl(Uri.parse(playlistUrl))).close();
        expect(plResp.statusCode, HttpStatus.ok);
        final plBody = await utf8.decoder.bind(plResp).join();
        expect(plBody, contains('seg-1-v1-x3.m4s'));

        // 2. Fetch init segment via loopback proxy
        final baseUri = playlistUrl.substring(0, playlistUrl.lastIndexOf('/'));
        final initResp = await (await client.getUrl(Uri.parse('$baseUri/init-v1-x3.mp4'))).close();
        expect(initResp.statusCode, HttpStatus.ok);
        final gotInit = await initResp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        expect(gotInit, initBytes);

        // 3. Fetch first segment via loopback proxy (streamed directly, not full-downloaded during preflight)
        final segResp = await (await client.getUrl(Uri.parse('$baseUri/seg-1-v1-x3.m4s'))).close();
        expect(segResp.statusCode, HttpStatus.ok);
        final gotSeg = await segResp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        expect(gotSeg, segBytes);
      }, _PassthroughHttpOverrides()),
    );

    test(
      'FrigateVodHlsProxy startDirectStream proxies 1080p compressed clip with HEAD probe',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        final payload = utf8.encode('compressed_1080p_fmp4_stream');
        var sawHead = false;
        server.listen((HttpRequest req) async {
          if (req.method == 'HEAD') {
            sawHead = true;
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('video', 'mp4');
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType('video', 'mp4')
              ..add(payload);
          }
          await req.response.close();
        });

        final upstream =
            'http://127.0.0.1:${server.port}/api/aguet/clip?camera=front_right&max_duration=10&height=1080';
        final proxy = FrigateVodHlsProxy(
          vodBaseUrl: upstream,
          trustedSha256: null,
          jwtToken: 'valid-jwt',
        );
        addTearDown(proxy.close);

        final localUrl = await proxy.startDirectStream(upstream);
        expect(sawHead, isTrue);
        expect(localUrl, endsWith('/clip.mp4'));

        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final resp = await (await client.getUrl(Uri.parse(localUrl))).close();
        expect(resp.statusCode, HttpStatus.ok);
        final got = await resp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        expect(got, payload);
      }, _PassthroughHttpOverrides()),
    );
  });

  group('Phase 3 UI widgets', () {
    testWidgets('EventsScreen renders events, switches to Review and Timeline', (tester) async {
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
      final fakeClient = _Phase3FakeClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
            enableConnectivityListenerProvider.overrideWithValue(false),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(prober: _Phase3MockProber()),
            ),
            enableLiveWsProvider.overrideWithValue(false),
            enableNativeStreamEnginesProvider.overrideWithValue(false),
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
            home: EventsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Event list displays localized Chinese label for person event
      expect(find.text('人物'), findsWidgets);
      expect(find.text('front_left'), findsWidgets);
      expect(find.text('审核'), findsNothing);

      // Switch to Recording Timeline tab
      await tester.tap(find.text('录像'));
      await tester.pumpAndSettle();
      expect(find.text('2026-12-15'), findsOneWidget);
    });

    test('Events & Reviews paginate beyond 60 items within 24h window', () async {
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
      final fakeClient = _Phase3FakeClient()..enforceTimeWindow = true;
      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;

      // Populate 130 events spread across the last 24 hours (newest first)
      fakeClient.events
        ..clear()
        ..addAll([
          for (var i = 0; i < 130; i++)
            FrigateEventItem(
              id: 'evt_$i',
              camera: 'front_left',
              label: 'person',
              startTime: nowSec - (i * 300.0) - 10.0,
              topScore: 0.9,
              hasClip: true,
            ),
        ]);

      // Populate 85 review items as well
      fakeClient.reviews
        ..clear()
        ..addAll([
          for (var i = 0; i < 85; i++)
            FrigateReviewItem(
              id: 'rev_$i',
              camera: 'front_left',
              startTime: nowSec - (i * 400.0) - 10.0,
              severity: 'alert',
              objects: const ['person'],
              detections: ['evt_$i'],
            ),
        ]);

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          enableConnectivityListenerProvider.overrideWithValue(false),
          lanWanRouterProvider.overrideWithValue(
            LanWanRouter(prober: _Phase3MockProber()),
          ),
          enableLiveWsProvider.overrideWithValue(false),
          enableNativeStreamEnginesProvider.overrideWithValue(false),
          frigateClientFactoryProvider.overrideWithValue(
            ({required profile, required baseUrl, required credentialStore}) =>
                fakeClient,
          ),
        ],
      );
      addTearDown(container.dispose);

      // Keep providers alive and wait for initial microtask connection to finish
      container.listen(connectionControllerProvider, (_, _) {});
      container.listen(frigateEventsProvider, (_, _) {});
      container.listen(frigateReviewsProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(container.read(connectionControllerProvider).isConnected, isTrue);

      // Page 1 of Events (60 items, hasMore = true)
      final page1 = await container.read(frigateEventsProvider.future);
      expect(page1.items.length, 60);
      expect(page1.hasMore, isTrue);
      expect(page1.items.first.id, 'evt_0');
      expect(page1.items.last.id, 'evt_59');

      // Page 2 (handles inclusive boundary overlap on evt_59 without duplicates)
      await container.read(frigateEventsProvider.notifier).loadMore();
      final page2 = container.read(frigateEventsProvider).requireValue;
      expect(page2.items.length, 119); // 60 + 59 new (1 overlap deduped)
      expect(page2.hasMore, isTrue);
      expect(page2.items.map((e) => e.id).toSet().length, 119);

      // Page 3 (remaining 11 items -> hasMore = false)
      await container.read(frigateEventsProvider.notifier).loadMore();
      final page3 = container.read(frigateEventsProvider).requireValue;
      expect(page3.items.length, 130);
      expect(page3.hasMore, isFalse);
      expect(page3.items.last.id, 'evt_129');
      // All pages anchored to the exact same `after` lower bound
      expect(fakeClient.eventQueries.length, 3);
      expect(fakeClient.eventQueries[1].after, fakeClient.eventQueries[0].after);
      expect(fakeClient.eventQueries[2].after, fakeClient.eventQueries[0].after);
      expect(fakeClient.eventQueries[1].before, isNotNull);
      expect(
        fakeClient.eventQueries[2].before!,
        lessThan(fakeClient.eventQueries[1].before!),
      );

      // Reviews pagination + explicit after=0 for EventTimeRangePreset.all
      container.read(eventsFilterProvider.notifier).state =
          const EventsFilterState(timeRange: EventTimeRangePreset.all);
      final revPage1 = await container.read(frigateReviewsProvider.future);
      expect(revPage1.items.length, 60);
      expect(revPage1.hasMore, isTrue);
      expect(fakeClient.reviewQueries.last.after, 0);

      await container.read(frigateReviewsProvider.notifier).loadMore();
      final revPage2 = container.read(frigateReviewsProvider).requireValue;
      expect(revPage2.items.length, 85);
      expect(revPage2.hasMore, isFalse);
    });

    testWidgets('NotificationChannelsScreen adds a Feishu channel', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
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
            home: NotificationChannelsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('添加通知渠道'), findsOneWidget);
      await tester.tap(find.text('添加通知渠道'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), '家里飞书群');
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'https://open.feishu.cn/open-apis/bot/v2/hook/demo',
      );
      await tester.ensureVisible(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('家里飞书群'), findsOneWidget);
      expect(find.text('发送测试卡片'), findsOneWidget);
    });

    test('resolveClipHasAudioTrack distinguishes audio, video-only, and pending', () {
      expect(
        resolveClipHasAudioTrack(
          Tracks(
            video: [VideoTrack.auto(), VideoTrack.no()],
            audio: [AudioTrack.auto(), AudioTrack.no()],
          ),
        ),
        isNull,
      );
      expect(
        resolveClipHasAudioTrack(
          Tracks(
            video: [
              VideoTrack.auto(),
              VideoTrack.no(),
              const VideoTrack('1', null, null),
            ],
            audio: [AudioTrack.auto(), AudioTrack.no()],
          ),
        ),
        isFalse,
      );
      expect(
        resolveClipHasAudioTrack(
          Tracks(
            video: [
              VideoTrack.auto(),
              VideoTrack.no(),
              const VideoTrack('1', null, null),
            ],
            audio: [
              AudioTrack.auto(),
              AudioTrack.no(),
              const AudioTrack('1', null, null),
            ],
          ),
        ),
        isTrue,
      );
    });

    test('resolveFrigateTimezoneName maps UTC offsets using POSIX Etc/GMT sign', () {
      expect(resolveFrigateTimezoneName(const Duration(hours: 8)), 'Etc/GMT-8');
      expect(resolveFrigateTimezoneName(const Duration(hours: -5)), 'Etc/GMT+5');
      expect(resolveFrigateTimezoneName(Duration.zero), 'UTC');
      expect(
        resolveFrigateTimezoneName(const Duration(hours: 5, minutes: 30)),
        isNull,
      );
    });

    test('computeTimelineRangeBounds spans trailing 24h without future blank hours', () {
      final now = DateTime(2026, 12, 26, 7, 45);
      final rolling = computeTimelineRangeBounds(
        isRolling24h: true,
        dayStartLocal: DateTime(2026, 12, 26),
        nowLocal: now,
      );
      final expectedEnd = now.millisecondsSinceEpoch ~/ 1000;
      expect(rolling.$2, expectedEnd);
      expect(rolling.$1, expectedEnd - 24 * 3600);

      // Historical day spans full 24h calendar day
      final hist = computeTimelineRangeBounds(
        isRolling24h: false,
        dayStartLocal: DateTime(2026, 12, 20),
        nowLocal: now,
      );
      expect(hist.$2 - hist.$1, 24 * 3600);

      // Selecting today as a calendar day still clamps end to `now`
      final today = computeTimelineRangeBounds(
        isRolling24h: false,
        dayStartLocal: DateTime(2026, 12, 26),
        nowLocal: now,
      );
      expect(today.$2, expectedEnd);
    });

    test('shouldDefaultToCompressedClip enables 1080p only for short clips on WAN', () {
      // Multi-minute timeline windows (preferStandardClip: false) never default
      // to single-file transcode on WAN or LAN.
      expect(
        shouldDefaultToCompressedClip(
          isWeb: false,
          isLan: false,
          preferStandardClip: false,
          hasCompressedUrl: true,
          hasRemuxUrl: false,
        ),
        isFalse,
      );
      // Short 20s event clips on WAN default to 1080p VAAPI faststart MP4.
      expect(
        shouldDefaultToCompressedClip(
          isWeb: false,
          isLan: false,
          preferStandardClip: true,
          hasCompressedUrl: true,
          hasRemuxUrl: true,
        ),
        isTrue,
      );
      // Short 20s event clips on LAN prefer lossless remux when available.
      expect(
        shouldDefaultToCompressedClip(
          isWeb: false,
          isLan: true,
          preferStandardClip: true,
          hasCompressedUrl: true,
          hasRemuxUrl: true,
        ),
        isFalse,
      );
    });

    test('formatClipPlaybackError replaces 127.0.0.1 loopback URLs with clear errors', () {
      expect(
        formatClipPlaybackError(
          'Failed to open http://127.0.0.1:43045/abc123/clip.mp4.',
          upstreamError: 'Upstream HTTP 502: Transcode failed: ffmpeg timed out',
        ),
        'Upstream HTTP 502: Transcode failed: ffmpeg timed out',
      );
      final sanitized = formatClipPlaybackError(
        'Failed to open http://127.0.0.1:43045/abc123/clip.mp4.',
      );
      expect(sanitized, isNot(contains('127.0.0.1')));
      expect(sanitized, isNot(contains('43045')));
      expect(sanitized, contains('server stream'));
    });
  });
}
