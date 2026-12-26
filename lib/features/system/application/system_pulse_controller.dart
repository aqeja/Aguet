import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_config_models.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/network/frigate_ws_client.dart';
import '../../../core/storage/home_snapshot_cache.dart';
import '../../../core/storage/secure_credential_store.dart';
import '../../../core/system/app_lifecycle.dart';

/// Overridable to `false` in widget tests to avoid opening live WS sockets.
final enableLiveWsProvider = Provider<bool>((ref) => true);

final frigateWsConnectedProvider = StateProvider<bool>((ref) => false);

final systemPulseProvider =
    AsyncNotifierProvider<SystemPulseNotifier, FrigateSystemSnapshot?>(
  SystemPulseNotifier.new,
);

class SystemPulseNotifier extends AsyncNotifier<FrigateSystemSnapshot?> {
  FrigateWsSession? _wsSession;
  StreamSubscription<FrigateWsMessage>? _msgSub;
  StreamSubscription<bool>? _connSub;

  @override
  Future<FrigateSystemSnapshot?> build() async {
    ref.onDispose(_disposeWs);

    final connection = ref.watch(connectionControllerProvider);
    if (!connection.isConnected ||
        connection.activeBaseUrl == null ||
        connection.profile == null) {
      _disposeWs();
      return null;
    }

    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) {
      _disposeWs();
      return null;
    }

    final snapshot = await client.fetchSystemSnapshot();

    unawaited(_persistHomeCache(
      profileId: connection.profile!.id,
      snapshot: snapshot,
      routeMode: connection.routeMode,
    ));

    if (ref.read(enableLiveWsProvider) && ref.read(appForegroundProvider)) {
      _startWs(
        baseUrl: connection.activeBaseUrl!,
        trustedSha256: connection.profile!.trustedCertSha256,
        profileId: connection.profile!.id,
      );
    }

    // Suspend background WebSocket traffic while app is backgrounded/locked and
    // reconnect cleanly when the user returns to the foreground.
    ref.listen<bool>(appForegroundProvider, (prev, isForeground) {
      if (!isForeground) {
        _disposeWs();
        ref.read(frigateWsConnectedProvider.notifier).state = false;
      } else if (prev == false) {
        final conn = ref.read(connectionControllerProvider);
        if (conn.isConnected &&
            conn.activeBaseUrl != null &&
            conn.profile != null &&
            ref.read(enableLiveWsProvider)) {
          _startWs(
            baseUrl: conn.activeBaseUrl!,
            trustedSha256: conn.profile!.trustedCertSha256,
            profileId: conn.profile!.id,
          );
          unawaited(refresh());
        }
      }
    });

    return snapshot;
  }

  Future<void> _persistHomeCache({
    required String profileId,
    required FrigateSystemSnapshot snapshot,
    required ActiveRouteMode routeMode,
  }) async {
    try {
      await ref.read(homeSnapshotCacheStoreProvider).write(
            profileId: profileId,
            snapshot: snapshot,
            routeMode: routeMode,
          );
      ref.read(homeSnapshotCacheRevisionProvider.notifier).state++;
    } catch (_) {
      // Best-effort cache write; never fail live snapshot flow.
    }
  }

  void _startWs({
    required String baseUrl,
    required String? trustedSha256,
    required String profileId,
  }) {
    _disposeWs();
    final session = createFrigateWsSession(
      baseUrl: baseUrl,
      trustedSha256: trustedSha256,
      tokenProvider: () =>
          ref.read(credentialStoreProvider).readJwtToken(profileId),
    );
    _wsSession = session;
    _connSub = session.connectedStream.listen((connected) {
      ref.read(frigateWsConnectedProvider.notifier).state = connected;
    });
    _msgSub = session.messages.listen(_handleWsMessage);
    session.start();
  }

  void _disposeWs() {
    _msgSub?.cancel();
    _msgSub = null;
    _connSub?.cancel();
    _connSub = null;
    _wsSession?.dispose();
    _wsSession = null;
  }

  void _handleWsMessage(FrigateWsMessage msg) {
    final current = state.valueOrNull;
    if (current == null) return;

    final updated = applyFrigateWsMessage(current, msg);
    if (!identical(updated, current)) {
      state = AsyncData(updated);
    }
  }

  Future<void> refresh() async {
    final connection = ref.read(connectionControllerProvider);
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) {
      await ref.read(connectionControllerProvider.notifier).reconnect();
      return;
    }
    state = const AsyncLoading<FrigateSystemSnapshot?>().copyWithPrevious(state);
    final next = await AsyncValue.guard(() => client.fetchSystemSnapshot());
    state = next;
    final fresh = next.valueOrNull;
    final profileId = connection.profile?.id;
    if (fresh != null && profileId != null) {
      unawaited(_persistHomeCache(
        profileId: profileId,
        snapshot: fresh,
        routeMode: connection.routeMode,
      ));
    }
  }

  /// Optimistically toggles a camera runtime switch and rolls back on error.
  Future<bool> toggleCameraFeature({
    required String cameraName,
    required FrigateCameraFeature feature,
    required bool enabled,
  }) async {
    final previous = state.valueOrNull;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (previous == null || client == null) return false;

    final optimistic = previous.copyWith(
      cameras: [
        for (final cam in previous.cameras)
          if (cam.name == cameraName) cam.withFeature(feature, enabled) else cam,
      ],
    );
    state = AsyncData(optimistic);

    try {
      await client.setCameraFeature(
        cameraName: cameraName,
        feature: feature,
        enabled: enabled,
      );
      return true;
    } catch (_) {
      state = AsyncData(previous);
      return false;
    }
  }

  /// Sends a Frigate ONVIF PTZ command (`MOVE_UP`, `MOVE_LEFT`, `STOP`,
  /// `preset_<name>`, etc.), preferring the already-open live `/ws` socket on
  /// Android for zero-latency press-and-hold responsiveness.
  Future<void> sendPtzCommand({
    required String cameraName,
    required String command,
  }) async {
    final sentViaLiveWs =
        _wsSession?.publish('$cameraName/ptz', command) ?? false;
    if (sentViaLiveWs) return;

    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;
    await client.sendCameraPtzCommand(
      cameraName: cameraName,
      command: command,
    );
  }
}

/// Fetches ONVIF PTZ capabilities & preset names for a camera.
final cameraPtzInfoProvider =
    FutureProvider.autoDispose.family<FrigateCameraPtzInfo, String>(
  (ref, cameraName) async {
    final connection = ref.watch(connectionControllerProvider);
    if (!connection.isConnected || cameraName.isEmpty) {
      return FrigateCameraPtzInfo(cameraName: cameraName);
    }
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) {
      return FrigateCameraPtzInfo(cameraName: cameraName);
    }
    return client.fetchCameraPtzInfo(cameraName);
  },
);

/// Pure reducer applying a Frigate `/ws` message onto [FrigateSystemSnapshot].
FrigateSystemSnapshot applyFrigateWsMessage(
  FrigateSystemSnapshot current,
  FrigateWsMessage msg,
) {
  final topic = msg.topic;
  final payload = msg.payload.trim();

  // 1. Live stats broadcast (`topic == "stats"`)
  if (topic == 'stats') {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        final statsMap = decoded.map((k, v) => MapEntry(k.toString(), v));
        final fresh = FrigateSystemSnapshot.fromApi(
          statsJson: statsMap,
          fallbackVersion: current.version,
        );
        final prevByName = {for (final c in current.cameras) c.name: c};
        final mergedCameras = [
          for (final c in fresh.cameras)
            prevByName.containsKey(c.name)
                ? prevByName[c.name]!.copyWith(
                    detectEnabled: c.detectEnabled,
                    cameraFps: c.cameraFps,
                    processFps: c.processFps,
                    detectionFps: c.detectionFps,
                    skippedFps: c.skippedFps,
                  )
                : c,
        ];
        return fresh.copyWith(
          cameras: mergedCameras.isEmpty ? current.cameras : mergedCameras,
        );
      }
    } catch (_) {}
    return current;
  }

  // 2. Object detection events (`topic == "events"`)
  if (topic == 'events') {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        final type = decoded['type']?.toString();
        final after = decoded['after'];
        if (after is Map) {
          final cameraName = after['camera']?.toString();
          final label = after['label']?.toString();
          if (cameraName != null && cameraName.isNotEmpty) {
            final isEnd = type == 'end';
            return current.copyWith(
              cameras: [
                for (final cam in current.cameras)
                  if (cam.name == cameraName)
                    cam.copyWith(
                      activeObjectLabel: isEnd ? null : label,
                      clearActiveObjectLabel: isEnd,
                    )
                  else
                    cam,
              ],
            );
          }
        }
      }
    } catch (_) {}
    return current;
  }

  // 3. Per-camera runtime states (`<camera>/<feature>/state` or `<camera>/motion`)
  final parts = topic.split('/');
  if (parts.length == 2 && parts[1] == 'motion') {
    final camName = parts[0];
    final active = payload.toUpperCase() == 'ON';
    return current.copyWith(
      cameras: [
        for (final cam in current.cameras)
          if (cam.name == camName) cam.copyWith(motionActive: active) else cam,
      ],
    );
  }

  if (parts.length == 3 && parts[2] == 'state') {
    final camName = parts[0];
    final featureName = parts[1];
    final isOn = payload.toUpperCase() == 'ON';
    final feature = switch (featureName) {
      'detect' => FrigateCameraFeature.detect,
      'recordings' => FrigateCameraFeature.recordings,
      'snapshots' => FrigateCameraFeature.snapshots,
      'motion' => FrigateCameraFeature.motion,
      'enabled' => FrigateCameraFeature.enabled,
      _ => null,
    };
    if (feature != null) {
      return current.copyWith(
        cameras: [
          for (final cam in current.cameras)
            if (cam.name == camName) cam.withFeature(feature, isOn) else cam,
        ],
      );
    }
  }

  return current;
}
