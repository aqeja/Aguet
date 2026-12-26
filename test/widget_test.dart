import 'dart:async';
import 'dart:convert';

import 'package:aguet/app/app.dart';
import 'package:aguet/app/shell/adaptive_shell.dart';
import 'package:aguet/core/app_info/app_changelog.dart';
import 'package:aguet/core/app_info/app_updater.dart';
import 'package:aguet/core/app_info/app_version_info.dart';
import 'package:aguet/core/models/app_preferences.dart';
import 'package:aguet/core/models/connection_state.dart';
import 'package:aguet/core/models/frigate_config_models.dart';
import 'package:aguet/core/models/frigate_event_models.dart';
import 'package:aguet/core/models/frigate_models.dart';
import 'package:aguet/core/models/server_profile.dart';
import 'package:aguet/core/network/connection_controller.dart';
import 'package:aguet/core/network/frigate_api_client.dart';
import 'package:aguet/core/network/lan_wan_router.dart';
import 'package:aguet/core/storage/home_snapshot_cache.dart';
import 'package:aguet/core/storage/secure_credential_store.dart';
import 'package:aguet/core/system/app_lifecycle.dart';
import 'package:aguet/core/widgets/aguet_brand_icon.dart';
import 'package:aguet/features/events/application/events_controller.dart';
import 'package:aguet/features/live/presentation/fullscreen_camera_screen.dart';
import 'package:aguet/features/live/presentation/widgets/live_telemetry_strip.dart';
import 'package:aguet/features/live/streaming/adaptive_camera_player.dart';
import 'package:aguet/l10n/app_localizations.dart';
import 'package:aguet/features/settings/presentation/widgets/connection_status_pill.dart';
import 'package:aguet/features/system/application/system_pulse_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockEndpointProber implements EndpointProber {
  _MockEndpointProber({required this.cert});

  final TlsCertificateInfo cert;

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    if (trustedSha256 == cert.sha256Fingerprint) {
      return const ProbeOutcome(
        reachable: true,
        statusCode: 401,
        latencyMs: 12,
      );
    }
    return ProbeOutcome(
      reachable: false,
      untrustedCert: cert,
      error: 'Untrusted TLS certificate',
    );
  }
}

class _FakeFrigateClient implements FrigateClient {
  _FakeFrigateClient({this.snapshotOverride});

  final FrigateSystemSnapshot? snapshotOverride;
  final List<(String camera, FrigateCameraFeature feature, bool enabled)>
      toggles = [];

  @override
  Future<String> getVersion() async => snapshotOverride?.version ?? '0.17.2';

  @override
  Future<FrigateSystemSnapshot> fetchSystemSnapshot() async {
    if (snapshotOverride != null) return snapshotOverride!;
    return FrigateSystemSnapshot(
      version: '0.17.2',
      uptimeSeconds: 7200,
      systemCpuPercent: 12.0,
      systemMemPercent: 34.5,
      detectors: const [
        FrigateDetectorStat(name: 'coral', inferenceSpeedMs: 8.1),
      ],
      storage: const [
        FrigateStorageStat(
          mount: '/media/frigate/recordings',
          totalMb: 102400,
          usedMb: 20480,
          freeMb: 81920,
        ),
      ],
      cameras: const [
        FrigateCameraSummary(
          name: 'front_door',
          detectEnabled: true,
          recordEnabled: true,
          snapshotsEnabled: false,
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
  }) async {
    toggles.add((cameraName, feature, enabled));
  }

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
  Future<String> fetchRawConfig() async => 'detect:\n  enabled: true\n';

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
      const FrigateFfprobeResult(reachable: true, videoCodec: 'h264');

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

Future<ProviderScope> _createTestApp({
  Map<String, Object> initialPrefs = const {},
  List<Override> extraOverrides = const [],
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final prefs = await SharedPreferences.getInstance();
  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
      enableConnectivityListenerProvider.overrideWithValue(false),
      enableAmbientAnimationsProvider.overrideWithValue(false),
      enableLiveWsProvider.overrideWithValue(false),
      enableNativeStreamEnginesProvider.overrideWithValue(false),
      enableAutoUpdateCheckProvider.overrideWithValue(false),
      ...extraOverrides,
    ],
    child: const AguetApp(),
  );
}

void main() {
  testWidgets('Phone viewport renders NavigationBar and switches tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      await _createTestApp(
        initialPrefs: {'aguet.language': 'en'},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Live View'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings & System'), findsOneWidget);
    expect(find.byType(ConnectionStatusPill), findsNothing);
  });

  testWidgets('Tablet viewport renders NavigationRail and updates language', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      await _createTestApp(
        initialPrefs: {'aguet.language': 'en'},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Aguet'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    // Open language dropdown and switch from English to Simplified Chinese
    await tester.tap(find.byType(DropdownButtonFormField<AppLanguagePreference>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文').last);
    await tester.pumpAndSettle();
    expect(find.text('设置与系统'), findsOneWidget);

    // Switch to Japanese via dropdown to verify additional open-source locales
    await tester.tap(find.byType(DropdownButtonFormField<AppLanguagePreference>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語').last);
    await tester.pumpAndSettle();
    expect(find.text('設定とシステム'), findsOneWidget);

    // Switch back to Simplified Chinese and test Dark theme mode
    await tester.tap(find.byType(DropdownButtonFormField<AppLanguagePreference>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
  });

  testWidgets(
    'TOFU cert verification flow connects over LAN and toggles camera detect',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeCert = TlsCertificateInfo(
        host: '192.168.1.100',
        port: 8971,
        subject: 'O=FRIGATE DEFAULT CERT, CN=*',
        issuer: 'O=FRIGATE DEFAULT CERT, CN=*',
        sha256Fingerprint: 'DE:AD:BE:EF:01:02:03:04',
        validFrom: DateTime.utc(2026, 12, 15),
        validUntil: DateTime.utc(2027, 12, 15),
      );
      final fakeClient = _FakeFrigateClient();
      const profile = ServerProfile(
        id: 'srv_home',
        name: 'Home NVR',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
      );

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {
            'aguet.language': 'en',
            'aguet.server_profiles': jsonEncode([profile.toJson()]),
            'aguet.active_server_id': profile.id,
          },
          extraOverrides: [
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _MockEndpointProber(cert: fakeCert),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  fakeClient,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Auto-prompted TOFU certificate verification dialog
      expect(find.text('Verify Self-Signed Certificate'), findsOneWidget);
      expect(find.text('DE:AD:BE:EF:01:02:03:04'), findsOneWidget);

      await tester.tap(find.text('Trust & Continue'));
      await tester.pumpAndSettle();

      // Connected over LAN, showing pure-icon telemetry strip & clean camera card
      expect(find.byType(LiveTelemetryStrip), findsOneWidget);
      expect(find.byIcon(Icons.lan_outlined), findsOneWidget);
      expect(find.text('12ms'), findsOneWidget);
      expect(find.text('1/1'), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
      expect(find.text('8ms'), findsOneWidget);

      // By default, card overlay controls are hidden (opacity 0.0)
      final overlayFinder = find.descendant(
        of: find.byType(GridView).evaluate().isNotEmpty
            ? find.byType(GridView)
            : find.byType(CustomScrollView),
        matching: find.byType(AnimatedOpacity),
      );
      expect(tester.widget<AnimatedOpacity>(overlayFinder).opacity, 0.0);

      // Tap the video card to reveal overlay controls (does NOT open fullscreen)
      await tester.tap(find.byIcon(Icons.videocam_outlined));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(overlayFinder).opacity, 1.0);
      expect(find.text('front_door'), findsOneWidget);

      // Verify Fullscreen and Menu buttons have identical 32x32 geometry
      final fsSize = tester.getSize(
        find.byKey(const ValueKey('fullscreen_btn_front_door')),
      );
      final menuSize = tester.getSize(
        find.byKey(const ValueKey('menu_btn_front_door')),
      );
      expect(fsSize, const Size(32, 32));
      expect(menuSize, const Size(32, 32));

      // Open camera controls sheet on front_door card and toggle Detect switch
      await tester.tap(find.byKey(const ValueKey('menu_btn_front_door')));
      await tester.pumpAndSettle();
      expect(find.byType(Switch), findsAtLeastNWidgets(3));
      await tester.tap(find.text('AI Detection'));
      await tester.pumpAndSettle();

      expect(fakeClient.toggles, [
        ('front_door', FrigateCameraFeature.detect, false),
      ]);

      // Close controls bottom sheet before toggling card overlay
      Navigator.of(tester.element(find.text('AI Detection'))).pop();
      await tester.pumpAndSettle();

      // Tap card again to hide controls back to clean pure-video state
      await tester.tap(find.byIcon(Icons.videocam_outlined));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(overlayFinder).opacity, 0.0);
    },
  );

  testWidgets(
    'ServerProfilesScreen hides FAB when empty, prefills password on edit, and supports inline test connection',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeCert = TlsCertificateInfo(
        host: '192.168.1.100',
        port: 8971,
        subject: 'O=FRIGATE DEFAULT CERT, CN=*',
        issuer: 'O=FRIGATE DEFAULT CERT, CN=*',
        sha256Fingerprint: '11:22:33:44',
        validFrom: DateTime.utc(2026, 12, 15),
        validUntil: DateTime.utc(2027, 12, 15),
      );
      final store = InMemoryCredentialStore();

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {'aguet.language': 'en'},
          extraOverrides: [
            credentialStoreProvider.overrideWithValue(store),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(prober: _MockEndpointProber(cert: fakeCert)),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Tapping "Add Frigate Server" on Live opens the form directly in 1 tap
      await tester.tap(find.text('Add Frigate Server'));
      await tester.pumpAndSettle();

      expect(find.text('Add Server Profile'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Profile Name'),
        'Home NVR',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'LAN URL'),
        'https://192.168.1.100:8971',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'secret123',
      );

      // Scroll to Test Connection button and tap it
      await tester.ensureVisible(find.text('Test Connection'));
      await tester.tap(find.text('Test Connection'));
      await tester.pumpAndSettle();

      // TOFU dialog appears inline during connection test
      expect(find.text('Verify Self-Signed Certificate'), findsOneWidget);
      await tester.tap(find.text('Trust & Continue'));
      await tester.pumpAndSettle();

      // Success banner appears with route, latency, and Frigate version
      expect(
        find.textContaining('Connected · LAN (12ms) · Frigate 0.17.2'),
        findsOneWidget,
      );

      // Save profile
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // Open Server Profiles via the connected LAN network pill in telemetry strip
      await tester.tap(find.byKey(const ValueKey('telemetry_network_pill')));
      await tester.pumpAndSettle();

      // Now FAB appears because at least one profile exists
      expect(find.byType(FloatingActionButton), findsOneWidget);

      // Open Edit and verify existing password is prefilled (masked with *)
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      final passwordField = tester.widget<TextField>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Password'),
          matching: find.byType(TextField),
        ),
      );
      expect(passwordField.controller?.text, 'secret123');
      expect(passwordField.obscureText, isTrue);
      expect(passwordField.obscuringCharacter, '*');
    },
  );

  testWidgets(
    'WAN route defaults camera card to Gaussian-blurred standby until Play is tapped',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const profile = ServerProfile(
        id: 'srv_wan',
        name: 'Remote NVR',
        lanUrl: 'https://192.168.1.100:8971',
        wanUrl: 'https://frigate.example.com',
        username: 'admin',
        trustedCertSha256: 'WAN_OK',
        routePreference: RoutePreference.forceWan,
      );

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {
            'aguet.language': 'en',
            'aguet.server_profiles': jsonEncode([profile.toJson()]),
            'aguet.active_server_id': profile.id,
          },
          extraOverrides: [
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _MockEndpointProber(
                  cert: TlsCertificateInfo(
                    host: 'frigate.example.com',
                    port: 443,
                    subject: 'CN=frigate.example.com',
                    issuer: 'Let\'s Encrypt',
                    sha256Fingerprint: 'WAN_OK',
                    validFrom: DateTime.utc(2026, 1, 1),
                    validUntil: DateTime.utc(2027, 1, 1),
                  ),
                ),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Confirm cert if prompted in mock prober -> connects over WAN
      if (find.text('Trust & Continue').evaluate().isNotEmpty) {
        await tester.tap(find.text('Trust & Continue'));
        await tester.pumpAndSettle();
      }

      expect(find.byIcon(Icons.public_rounded), findsOneWidget);
      expect(find.text('12ms'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('wan_blur_front_door')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wan_play_btn_front_door')),
        findsOneWidget,
      );

      // Tap Play button -> blur & Play overlay disappear, live preview activates
      await tester.tap(find.byKey(const ValueKey('wan_play_btn_front_door')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('wan_blur_front_door')), findsNothing);
      expect(
        find.byKey(const ValueKey('wan_play_btn_front_door')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Android system back closes editor modal first, pops secondary route second, and guards root exit with double-back',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var exitCalls = 0;
      const profile = ServerProfile(
        id: 'srv_home',
        name: 'Home NVR',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
        trustedCertSha256: 'AA:BB',
      );

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {
            'aguet.language': 'en',
            'aguet.server_profiles': jsonEncode([profile.toJson()]),
            'aguet.active_server_id': profile.id,
          },
          extraOverrides: [
            exitAppActionProvider.overrideWithValue(() async {
              exitCalls++;
            }),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _MockEndpointProber(
                  cert: TlsCertificateInfo(
                    host: '192.168.1.100',
                    port: 8971,
                    subject: 'CN=Frigate',
                    issuer: 'CN=Frigate',
                    sha256Fingerprint: 'AA:BB',
                    validFrom: DateTime.utc(2026, 1, 1),
                    validUntil: DateTime.utc(2027, 1, 1),
                  ),
                ),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Navigate: Settings -> Server Profiles -> Edit modal sheet
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final serversTile = find.text('Server Profiles & LAN/WAN Routing');
      await tester.scrollUntilVisible(
        serversTile,
        240,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(serversTile);
      await tester.pumpAndSettle();
      await tester.tap(serversTile);
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Server Profile'), findsOneWidget);

      // 1st system back: closes ONLY the bottom sheet, staying on Server Profiles
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Edit Server Profile'), findsNothing);
      expect(find.text('Server Profiles'), findsOneWidget);
      expect(exitCalls, 0);

      // 2nd system back: pops secondary page back to Settings tab
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Settings & System'), findsOneWidget);
      expect(exitCalls, 0);

      // 3rd system back on root tab: shows double-back exit SnackBar, does NOT exit
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Press back again to exit Aguet'), findsOneWidget);
      expect(exitCalls, 0);

      // 4th system back within 2s: exits app
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exitCalls, 1);
    },
  );

  testWidgets(
    'FullscreenCameraScreen keeps bottom dock uniform 40dp and moves transport/switches into settings panel',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const profile = ServerProfile(
        id: 'srv_fs',
        name: 'Home NVR',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
        trustedCertSha256: 'AA:BB',
      );

      SharedPreferences.setMockInitialValues({
        'aguet.language': 'en',
        'aguet.server_profiles': jsonEncode([profile.toJson()]),
        'aguet.active_server_id': profile.id,
      });
      final prefs = await SharedPreferences.getInstance();

      final snapshot = FrigateSystemSnapshot(
        version: '0.18.4',
        uptimeSeconds: 1200,
        cameras: const [
          FrigateCameraSummary(
            name: 'front_left',
            detectEnabled: true,
            recordEnabled: true,
            snapshotsEnabled: true,
            cameraFps: 15,
            hdStreamName: 'front_left_main',
            subStreamName: 'front_left_sub',
          ),
        ],
        fetchedAt: DateTime.utc(2026, 12, 20),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            enableConnectivityListenerProvider.overrideWithValue(false),
            enableLiveWsProvider.overrideWithValue(false),
            enableNativeStreamEnginesProvider.overrideWithValue(false),
            credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _MockEndpointProber(
                  cert: TlsCertificateInfo(
                    host: '192.168.1.100',
                    port: 8971,
                    subject: 'CN=Frigate',
                    issuer: 'CN=Frigate',
                    sha256Fingerprint: 'AA:BB',
                    validFrom: DateTime.utc(2026, 1, 1),
                    validUntil: DateTime.utc(2027, 1, 1),
                  ),
                ),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(snapshotOverride: snapshot),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: const [AppLocalizations.delegate],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const FullscreenCameraScreen(initialCameraName: 'front_left'),
          ),
        ),
      );

      // Pump enough frames for initial state & profile snapshot
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Top bar has uniform 40x40 back & settings buttons
      final backSize = tester.getSize(find.byKey(const ValueKey('hud_back_btn')));
      final settingsSize =
          tester.getSize(find.byKey(const ValueKey('hud_settings_btn')));
      expect(backSize, const Size(40, 40));
      expect(settingsSize, const Size(40, 40));

      // Bottom dock has uniform 40dp height controls (quality + audio + rotate)
      // and NO raw transport SegmentedButton or camera switches cluttering the overlay.
      final qualitySize =
          tester.getSize(find.byKey(const ValueKey('hud_quality_btn')));
      final audioSize =
          tester.getSize(find.byKey(const ValueKey('hud_audio_btn')));
      final rotateSize =
          tester.getSize(find.byKey(const ValueKey('hud_rotate_btn')));
      expect(qualitySize.height, 40);
      expect(audioSize, const Size(40, 40));
      expect(rotateSize, const Size(40, 40));
      expect(find.text('AI Detection'), findsNothing);
      expect(find.text('WebRTC'), findsNothing);

      // Tapping settings opens the side drawer with Transport Mode & Camera Switches
      await tester.tap(find.byKey(const ValueKey('hud_settings_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Stream & Camera Settings'), findsOneWidget);
      expect(find.text('Transport Mode'), findsOneWidget);
      expect(find.text('WebRTC'), findsOneWidget);
      expect(find.text('Camera Switches'), findsOneWidget);
      expect(find.text('AI Detection'), findsOneWidget);

      // Dismiss settings dialog cleanly before teardown
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'Cold start with cached topology paints SWR camera cards and syncing strip immediately without onboarding spinner',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final probeCompleter = Completer<ProbeOutcome>();
      const profile = ServerProfile(
        id: 'srv_cached',
        name: 'Home Frigate',
        lanUrl: 'https://192.168.1.100:8971',
        wanUrl: 'https://frigate.example.com',
        username: 'admin',
        trustedCertSha256: 'AA:BB',
      );
      final cachedEntry = CachedHomeSnapshot(
        profileId: profile.id,
        version: '0.17.2',
        cachedAt: DateTime.utc(2026, 12, 23),
        lastRouteMode: ActiveRouteMode.lan,
        cameras: const [
          FrigateCameraSummary(
            name: 'front_door',
            sourceIp: '192.168.1.88',
          ),
          FrigateCameraSummary(
            name: 'living_room',
            sourceIp: '192.168.1.89',
          ),
        ],
      );

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {
            'aguet.language': 'en',
            'aguet.theme_mode': 'dark',
            'aguet.server_profiles': jsonEncode([profile.toJson()]),
            'aguet.active_server_id': profile.id,
            'aguet.home_cache.v1.${profile.id}': jsonEncode(cachedEntry.toJson()),
          },
          extraOverrides: [
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _PendingProber(probeCompleter.future),
                transportReader: const FixedNetworkTransportReader(
                  NetworkTransportKind.cellularOnly,
                ),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(),
            ),
          ],
        ),
      );
      await tester.pump();

      // Frame 0: shows unified syncing strip + cached camera cards, NEVER
      // the full-screen CircularProgressIndicator or onboarding copy or duplicate AppBar pill.
      expect(
        find.byKey(const ValueKey('telemetry_syncing_strip')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cached_card_front_door')), findsOneWidget);
      expect(find.byKey(const ValueKey('cached_card_living_room')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(ConnectionStatusPill), findsNothing);
      expect(find.textContaining('Add your Frigate server profile'), findsNothing);

      // Complete probe as offline -> degrades gracefully to inline offline strip + cached cards
      probeCompleter.complete(
        const ProbeOutcome(reachable: false, error: 'Timed out'),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('telemetry_offline_strip')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('telemetry_retry_btn')), findsOneWidget);
      expect(find.byKey(const ValueKey('cached_card_front_door')), findsOneWidget);
    },
  );

  testWidgets(
    'First-time server connection without cache renders responsive skeleton cards across phone and tablet',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final probeCompleter = Completer<ProbeOutcome>();
      const profile = ServerProfile(
        id: 'srv_fresh',
        name: 'Fresh Frigate',
        lanUrl: 'https://192.168.1.100:8971',
        username: 'admin',
        trustedCertSha256: 'AA:BB',
      );

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {
            'aguet.language': 'en',
            'aguet.server_profiles': jsonEncode([profile.toJson()]),
            'aguet.active_server_id': profile.id,
          },
          extraOverrides: [
            lanWanRouterProvider.overrideWithValue(
              LanWanRouter(
                prober: _PendingProber(probeCompleter.future),
                transportReader: const FixedNetworkTransportReader(
                  NetworkTransportKind.cellularOnly,
                ),
              ),
            ),
            frigateClientFactoryProvider.overrideWithValue(
              ({
                required ServerProfile profile,
                required String baseUrl,
                required CredentialStore credentialStore,
              }) =>
                  _FakeFrigateClient(),
            ),
          ],
        ),
      );
      await tester.pump();

      // Tablet list mode (2 columns) renders 4 layout-matched skeleton cards
      // and syncing telemetry strip — zero full-screen spinner or onboarding copy.
      expect(
        find.byKey(const ValueKey('telemetry_syncing_strip')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('camera_skeleton_0')), findsOneWidget);
      expect(find.byKey(const ValueKey('camera_skeleton_3')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('Add your Frigate server profile'), findsNothing);

      // Resolve connection -> seamlessly swaps into live telemetry + camera card
      probeCompleter.complete(
        const ProbeOutcome(reachable: true, statusCode: 200, latencyMs: 9),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('camera_skeleton_0')), findsNothing);
      expect(find.text('1/1'), findsOneWidget);
      expect(find.text('9ms'), findsOneWidget);
    },
  );

  testWidgets(
    'Live header uses AguetBrandIcon and Settings opens Changelog with version info',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        await _createTestApp(
          initialPrefs: {'aguet.language': 'zh'},
        ),
      );
      await tester.pumpAndSettle();

      // Top-left app bar and onboarding hero use Aguet's custom brand icon
      expect(find.byType(AguetBrandIcon), findsAtLeastNWidgets(2));

      // Navigate to Settings -> About card shows version badge and Changelog entry
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('更新日志'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text(kFallbackAppVersion.fullLabel), findsOneWidget);
      expect(find.text('检查更新'), findsOneWidget);
      expect(find.text('启动时自动检查更新'), findsOneWidget);
      expect(find.text('更新日志'), findsOneWidget);

      await tester.tap(find.text('启动时自动检查更新'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('更新日志'));
      await tester.pumpAndSettle();

      expect(find.text('最新'), findsOneWidget);
      expect(find.text('v${kAppChangelogEntries[0].version}'), findsOneWidget);
      expect(find.text('v${kAppChangelogEntries[1].version}'), findsOneWidget);
    },
  );

  test('parseAppUpdateRelease and isRemoteVersionNewer support static JSON and GitHub Releases', () {
    final staticRel = parseAppUpdateRelease({
      'version': '0.4.37',
      'buildNumber': 42,
      'releaseDate': '2026-12-27',
      'apkSizeBytes': 22000000,
      'downloadUrl': 'https://example.com/aguet-arm64-release.apk',
      'lanDownloadUrl': 'http://192.168.1.2:8080/p/x/aguet-arm64-release.apk',
      'changelogZh': ['修复问题 A'],
    });
    expect(staticRel, isNotNull);
    expect(staticRel!.fullLabel, 'v0.4.37+42');
    expect(staticRel.lanDownloadUrl, isNotNull);

    const cur = AppVersionInfo(version: '0.4.36', buildNumber: '41');
    expect(isRemoteVersionNewer(cur, staticRel), isTrue);
    expect(
      isRemoteVersionNewer(
        const AppVersionInfo(version: '0.4.37', buildNumber: '42'),
        staticRel,
      ),
      isFalse,
    );
    expect(
      isRemoteVersionNewer(
        const AppVersionInfo(version: '0.4.37', buildNumber: '41'),
        staticRel,
      ),
      isTrue,
    );

    final ghRel = parseAppUpdateRelease({
      'tag_name': 'v0.5.0',
      'published_at': '2026-12-28T10:00:00Z',
      'body': '- Added user roles\n- Fixed audio',
      'assets': [
        {
          'name': 'aguet-arm64-release.apk',
          'size': 21000000,
          'browser_download_url': 'https://github.com/example/aguet/releases/download/v0.5.0/aguet-arm64-release.apk',
        },
      ],
    });
    expect(ghRel, isNotNull);
    expect(ghRel!.version, '0.5.0');
    expect(ghRel.notesFor(false), ['Added user roles', 'Fixed audio']);
    expect(isRemoteVersionNewer(cur, ghRel), isTrue);
  });

  test('AppLocalizations resolves all 7 supported global locales cleanly', () {
    const expectedTitles = <(Locale, String)>[
      (Locale('en'), 'Settings & System'),
      (Locale('zh'), '设置与系统'),
      (Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), '設定與系統'),
      (Locale('ja'), '設定とシステム'),
      (Locale('de'), 'Einstellungen & System'),
      (Locale('fr'), 'Paramètres et système'),
      (Locale('es'), 'Ajustes y sistema'),
    ];
    for (final (locale, expected) in expectedTitles) {
      expect(AppLocalizations.delegate.isSupported(locale), isTrue);
      final l10n = AppLocalizations(locale);
      expect(l10n.settingsTitle, isNotEmpty);
      expect(l10n.liveSyncingCameras(4), contains('4'));
      expect(l10n.updateDownloadingLabel(55), contains('55%'));
      if (locale.languageCode != 'en') {
        expect(l10n.settingsTitle, isNot('Settings & System'));
      } else {
        expect(l10n.settingsTitle, expected);
      }
    }
  });

  test('App lifecycle rules pause clip & live players on tab switch, occlusion, and background', () {
    expect(resolveAppForegroundFromLifecycle(AppLifecycleState.resumed), isTrue);
    expect(resolveAppForegroundFromLifecycle(AppLifecycleState.paused), isFalse);
    expect(resolveAppForegroundFromLifecycle(AppLifecycleState.hidden), isFalse);
    expect(resolveAppForegroundFromLifecycle(AppLifecycleState.detached), isFalse);
    expect(resolveAppForegroundFromLifecycle(AppLifecycleState.inactive), isNull);

    // Clip player stays active when visible on Events tab in foreground
    expect(
      shouldClipPlayerStayActive(
        isAppForeground: true,
        isBranchActive: true,
        isShellOccluded: false,
        isOwnFullscreen: false,
        isRouteCurrent: true,
      ),
      isTrue,
    );
    // Switching away from Events tab immediately pauses clip playback
    expect(
      shouldClipPlayerStayActive(
        isAppForeground: true,
        isBranchActive: false,
        isShellOccluded: false,
        isOwnFullscreen: false,
        isRouteCurrent: true,
      ),
      isFalse,
    );
    // Opening an unrelated fullscreen route (e.g. Live player) pauses clip
    expect(
      shouldClipPlayerStayActive(
        isAppForeground: true,
        isBranchActive: true,
        isShellOccluded: true,
        isOwnFullscreen: false,
        isRouteCurrent: true,
      ),
      isFalse,
    );
    // Opening the clip's own fullscreen keeps it playing while foregrounded
    expect(
      shouldClipPlayerStayActive(
        isAppForeground: true,
        isBranchActive: true,
        isShellOccluded: true,
        isOwnFullscreen: true,
        isRouteCurrent: true,
      ),
      isTrue,
    );
    // Backgrounding/locking pauses even own fullscreen playback
    expect(
      shouldClipPlayerStayActive(
        isAppForeground: false,
        isBranchActive: true,
        isShellOccluded: true,
        isOwnFullscreen: true,
        isRouteCurrent: true,
      ),
      isFalse,
    );
    // Live grid card pauses polling/decoders when occluded, off-tab, or backgrounded
    expect(
      shouldLiveCameraCardBeActive(
        isAppForeground: true,
        isLiveTabActive: true,
        isShellOccluded: false,
        isRouteCurrent: true,
      ),
      isTrue,
    );
    expect(
      shouldLiveCameraCardBeActive(
        isAppForeground: true,
        isLiveTabActive: false,
        isShellOccluded: false,
        isRouteCurrent: true,
      ),
      isFalse,
    );
    expect(
      shouldLiveCameraCardBeActive(
        isAppForeground: true,
        isLiveTabActive: true,
        isShellOccluded: true,
        isRouteCurrent: true,
      ),
      isFalse,
    );
    expect(
      shouldLiveCameraCardBeActive(
        isAppForeground: false,
        isLiveTabActive: true,
        isShellOccluded: false,
        isRouteCurrent: true,
      ),
      isFalse,
    );
  });

  test('clipProxySupportProvider caches 404 vanilla Frigate vs 200 optional clip-proxy per server', () {
    expect(resolveClipProxyCapabilityFromStatus(200), isTrue);
    expect(resolveClipProxyCapabilityFromStatus(206), isTrue);
    expect(resolveClipProxyCapabilityFromStatus(404), isFalse);
    expect(resolveClipProxyCapabilityFromStatus(405), isFalse);
    expect(resolveClipProxyCapabilityFromStatus(501), isFalse);
    // Transient 5xx/401/network errors should not permanently disable probing
    expect(resolveClipProxyCapabilityFromStatus(502), isNull);
    expect(resolveClipProxyCapabilityFromStatus(401), isNull);
    expect(resolveClipProxyCapabilityFromStatus(null), isNull);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(clipProxySupportProvider.notifier);
    expect(
      readClipProxySupport(
        container.read(clipProxySupportProvider),
        'https://frigate.example.com/',
      ),
      isNull,
    );

    recordClipProxyProbeResult(
      notifier,
      baseUrl: 'https://frigate.example.com/',
      statusCode: 404,
    );
    expect(
      readClipProxySupport(
        container.read(clipProxySupportProvider),
        'https://frigate.example.com',
      ),
      isFalse,
    );

    recordClipProxyProbeResult(
      notifier,
      baseUrl: 'https://accel.example.com:8971',
      statusCode: 200,
    );
    expect(
      readClipProxySupport(
        container.read(clipProxySupportProvider),
        'https://accel.example.com:8971/',
      ),
      isTrue,
    );
  });
}

class _PendingProber implements EndpointProber {
  _PendingProber(this._future);

  final Future<ProbeOutcome> _future;

  @override
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  }) =>
      _future;
}
