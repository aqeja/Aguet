import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/connection_state.dart';
import '../models/server_profile.dart';
import '../storage/secure_credential_store.dart';
import '../storage/server_profile_store.dart';
import 'frigate_api_client.dart';
import 'lan_wan_router.dart';
import 'tls_tofu.dart';

typedef FrigateClientFactory = FrigateClient Function({
  required ServerProfile profile,
  required String baseUrl,
  required CredentialStore credentialStore,
});

final lanWanRouterProvider = Provider<LanWanRouter>(
  (ref) => LanWanRouter(
    transportReader: ref.watch(enableConnectivityListenerProvider)
        ? null
        : const FixedNetworkTransportReader(NetworkTransportKind.unknown),
  ),
);

final frigateClientFactoryProvider = Provider<FrigateClientFactory>(
  (ref) => ({
    required ServerProfile profile,
    required String baseUrl,
    required CredentialStore credentialStore,
  }) =>
      FrigateApiClient(
        profile: profile,
        baseUrl: baseUrl,
        credentialStore: credentialStore,
      ),
);

/// Can be overridden to `false` in headless widget tests to avoid platform
/// channel calls from `connectivity_plus`.
final enableConnectivityListenerProvider = Provider<bool>((ref) => true);

final connectionControllerProvider =
    NotifierProvider<ConnectionController, ActiveConnectionState>(
  ConnectionController.new,
);

class ConnectionController extends Notifier<ActiveConnectionState> {
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  FrigateClient? _client;
  int _connectEpoch = 0;

  FrigateClient? get activeClient => _client;

  @override
  ActiveConnectionState build() {
    ref.onDispose(() {
      _connectivitySub?.cancel();
      _client?.close();
    });

    if (ref.read(enableConnectivityListenerProvider)) {
      _listenConnectivity();
    }

    final profilesState = ref.watch(serverProfilesProvider);
    final activeProfile = profilesState.activeProfile;

    if (activeProfile == null) {
      _client?.close();
      _client = null;
      return const ActiveConnectionState(
        routeMode: ActiveRouteMode.unconfigured,
        authStatus: AuthStatus.idle,
      );
    }

    // Trigger async probe & auth whenever active profile changes.
    Future.microtask(() => connect(activeProfile));

    return ActiveConnectionState(
      profile: activeProfile,
      routeMode: ActiveRouteMode.probing,
      authStatus: AuthStatus.authenticating,
    );
  }

  void _listenConnectivity() {
    _connectivitySub?.cancel();
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((_) {
        final profile = state.profile;
        if (profile != null) {
          connect(profile);
        }
      });
    } catch (_) {
      // Ignore on unsupported platforms or tests.
    }
  }

  Future<void> reconnect() async {
    final profile = ref.read(serverProfilesProvider).activeProfile;
    if (profile == null) return;
    await connect(profile);
  }

  /// Called when the app returns from background (`AppLifecycleState.resumed`).
  /// Reconnects immediately if offline/errored, or quietly re-probes LAN/WAN
  /// and switches only when the active route actually changed (e.g. arriving
  /// home on Wi-Fi after being on 5G WAN).
  Future<void> onAppResumed() async {
    final profile = state.profile ?? ref.read(serverProfilesProvider).activeProfile;
    if (profile == null) return;

    if (!state.isConnected) {
      await connect(profile);
      return;
    }

    final router = ref.read(lanWanRouterProvider);
    final resolution = await router.resolve(profile);
    if (state.profile?.id != profile.id) return;

    final routeChanged = resolution.mode != state.routeMode ||
        (resolution.baseUrl != null &&
            resolution.baseUrl != state.activeBaseUrl);
    if (routeChanged) {
      await connect(profile);
    }
  }

  Future<void> connect(ServerProfile profile) async {
    final epoch = ++_connectEpoch;
    _client?.close();
    _client = null;

    state = ActiveConnectionState(
      profile: profile,
      routeMode: ActiveRouteMode.probing,
      authStatus: AuthStatus.authenticating,
    );

    final router = ref.read(lanWanRouterProvider);
    final resolution = await router.resolve(profile);
    if (epoch != _connectEpoch) return;

    if (resolution.untrustedCert != null) {
      state = ActiveConnectionState(
        profile: profile,
        routeMode: resolution.mode,
        authStatus: AuthStatus.untrustedCert,
        activeBaseUrl: resolution.baseUrl,
        probeLatencyMs: resolution.latencyMs,
        pendingCert: resolution.untrustedCert,
        matchedSsid: resolution.matchedSsid,
        errorMessage: resolution.errorMessage,
      );
      return;
    }

    if (resolution.mode == ActiveRouteMode.offline ||
        resolution.baseUrl == null) {
      state = ActiveConnectionState(
        profile: profile,
        routeMode: ActiveRouteMode.offline,
        authStatus: AuthStatus.error,
        probeLatencyMs: resolution.latencyMs,
        errorMessage: resolution.errorMessage,
      );
      return;
    }

    final factory = ref.read(frigateClientFactoryProvider);
    final client = factory(
      profile: profile,
      baseUrl: resolution.baseUrl!,
      credentialStore: ref.read(credentialStoreProvider),
    );
    _client = client;

    try {
      final version = await client.getVersion();
      if (epoch != _connectEpoch) return;

      state = ActiveConnectionState(
        profile: profile,
        routeMode: resolution.mode,
        authStatus: AuthStatus.authenticated,
        activeBaseUrl: resolution.baseUrl,
        probeLatencyMs: resolution.latencyMs,
        frigateVersion: version,
        matchedSsid: resolution.matchedSsid,
      );
    } on UntrustedCertificateException catch (e) {
      if (epoch != _connectEpoch) return;
      state = ActiveConnectionState(
        profile: profile,
        routeMode: resolution.mode,
        authStatus: AuthStatus.untrustedCert,
        activeBaseUrl: resolution.baseUrl,
        probeLatencyMs: resolution.latencyMs,
        pendingCert: e.certificate,
        matchedSsid: resolution.matchedSsid,
      );
    } on FrigateAuthException catch (e) {
      if (epoch != _connectEpoch) return;
      state = ActiveConnectionState(
        profile: profile,
        routeMode: resolution.mode,
        authStatus: AuthStatus.unauthenticated,
        activeBaseUrl: resolution.baseUrl,
        probeLatencyMs: resolution.latencyMs,
        matchedSsid: resolution.matchedSsid,
        errorMessage: e.message,
      );
    } catch (e) {
      if (epoch != _connectEpoch) return;
      state = ActiveConnectionState(
        profile: profile,
        routeMode: resolution.mode,
        authStatus: AuthStatus.error,
        activeBaseUrl: resolution.baseUrl,
        probeLatencyMs: resolution.latencyMs,
        matchedSsid: resolution.matchedSsid,
        errorMessage: e.toString(),
      );
    }
  }

  /// User explicitly approved the SHA-256 fingerprint from the TOFU dialog.
  Future<void> trustPendingCertificate() async {
    final profile = state.profile;
    final cert = state.pendingCert;
    if (profile == null || cert == null) return;

    await ref
        .read(serverProfilesProvider.notifier)
        .trustCertificate(profile.id, cert.sha256Fingerprint);
  }
}
