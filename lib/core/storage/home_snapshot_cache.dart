import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_preferences.dart';
import '../models/connection_state.dart';
import '../models/frigate_models.dart';

@immutable
class CachedHomeSnapshot {
  const CachedHomeSnapshot({
    required this.profileId,
    required this.version,
    required this.cameras,
    required this.cachedAt,
    this.lastRouteMode,
  });

  final String profileId;
  final String version;
  final List<FrigateCameraSummary> cameras;
  final DateTime cachedAt;
  final ActiveRouteMode? lastRouteMode;

  bool get hasCameras => cameras.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'profileId': profileId,
        'version': version,
        'cachedAt': cachedAt.toUtc().toIso8601String(),
        if (lastRouteMode != null) 'lastRouteMode': lastRouteMode!.name,
        'cameras': cameras.map(_cameraToCacheJson).toList(),
      };

  factory CachedHomeSnapshot.fromJson(Map<String, dynamic> json) {
    final rawCameras = json['cameras'];
    final cameras = <FrigateCameraSummary>[];
    if (rawCameras is List) {
      for (final item in rawCameras) {
        if (item is Map) {
          final map = item.map((k, v) => MapEntry(k.toString(), v));
          final name = map['name']?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          cameras.add(_cameraFromCacheJson(map, name));
        }
      }
    }

    final rawRoute = json['lastRouteMode']?.toString();
    ActiveRouteMode? routeMode;
    if (rawRoute == ActiveRouteMode.lan.name) {
      routeMode = ActiveRouteMode.lan;
    } else if (rawRoute == ActiveRouteMode.wan.name) {
      routeMode = ActiveRouteMode.wan;
    }

    return CachedHomeSnapshot(
      profileId: json['profileId']?.toString() ?? '',
      version: json['version']?.toString() ?? '',
      cameras: cameras,
      cachedAt: DateTime.tryParse(json['cachedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastRouteMode: routeMode,
    );
  }

  /// Stores ONLY non-sensitive structural camera metadata (explicitly excludes
  /// any RTSP URLs or credentials).
  static Map<String, dynamic> _cameraToCacheJson(FrigateCameraSummary cam) => {
        'name': cam.name,
        'enabled': cam.enabled,
        'detectEnabled': cam.detectEnabled,
        'recordEnabled': cam.recordEnabled,
        'snapshotsEnabled': cam.snapshotsEnabled,
        'motionEnabled': cam.motionEnabled,
        if (cam.width != null) 'width': cam.width,
        if (cam.height != null) 'height': cam.height,
        if (cam.sourceIp != null) 'sourceIp': cam.sourceIp,
        if (cam.go2rtcStreamName != null)
          'go2rtcStreamName': cam.go2rtcStreamName,
        if (cam.hdStreamName != null) 'hdStreamName': cam.hdStreamName,
        if (cam.subStreamName != null) 'subStreamName': cam.subStreamName,
        if (cam.channelLabel != null) 'channelLabel': cam.channelLabel,
        'hdIsHevc': cam.hdIsHevc,
        'subIsHevc': cam.subIsHevc,
      };

  static FrigateCameraSummary _cameraFromCacheJson(
    Map<String, dynamic> map,
    String name,
  ) {
    return FrigateCameraSummary(
      name: name,
      enabled: (map['enabled'] as bool?) ?? true,
      detectEnabled: (map['detectEnabled'] as bool?) ?? false,
      recordEnabled: (map['recordEnabled'] as bool?) ?? false,
      snapshotsEnabled: (map['snapshotsEnabled'] as bool?) ?? false,
      motionEnabled: (map['motionEnabled'] as bool?) ?? true,
      width: map['width'] is num ? (map['width'] as num).toInt() : null,
      height: map['height'] is num ? (map['height'] as num).toInt() : null,
      sourceIp: map['sourceIp']?.toString(),
      go2rtcStreamName: map['go2rtcStreamName']?.toString(),
      hdStreamName: map['hdStreamName']?.toString(),
      subStreamName: map['subStreamName']?.toString(),
      channelLabel: map['channelLabel']?.toString(),
      hdIsHevc: (map['hdIsHevc'] as bool?) ?? false,
      subIsHevc: (map['subIsHevc'] as bool?) ?? false,
    );
  }
}

/// Lightweight SharedPreferences-backed store of last-known camera topology per
/// server profile so cold starts render the exact camera grid on frame 0.
class HomeSnapshotCacheStore {
  const HomeSnapshotCacheStore(this._prefs);

  static const _keyPrefix = 'aguet.home_cache.v1.';
  final SharedPreferences _prefs;

  String _keyFor(String profileId) => '$_keyPrefix$profileId';

  CachedHomeSnapshot? read(String profileId) {
    if (profileId.isEmpty) return null;
    final raw = _prefs.getString(_keyFor(profileId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return CachedHomeSnapshot.fromJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> write({
    required String profileId,
    required FrigateSystemSnapshot snapshot,
    ActiveRouteMode? routeMode,
  }) async {
    if (profileId.isEmpty) return;
    final entry = CachedHomeSnapshot(
      profileId: profileId,
      version: snapshot.version,
      cameras: snapshot.cameras,
      cachedAt: DateTime.now(),
      lastRouteMode: routeMode == ActiveRouteMode.lan ||
              routeMode == ActiveRouteMode.wan
          ? routeMode
          : null,
    );
    await _prefs.setString(_keyFor(profileId), jsonEncode(entry.toJson()));
  }

  Future<void> clear(String profileId) async {
    if (profileId.isEmpty) return;
    await _prefs.remove(_keyFor(profileId));
  }
}

final homeSnapshotCacheStoreProvider = Provider<HomeSnapshotCacheStore>(
  (ref) => HomeSnapshotCacheStore(ref.watch(sharedPreferencesProvider)),
);

/// Monotonic tick incremented whenever a cached home topology is updated.
final homeSnapshotCacheRevisionProvider = StateProvider<int>((ref) => 0);

/// Synchronously exposes the last-known cached home topology for [profileId]
/// so `LiveScreen` paints frame 0 with zero loading flash on cold start.
final cachedHomeSnapshotProvider =
    Provider.family<CachedHomeSnapshot?, String?>((ref, profileId) {
  if (profileId == null || profileId.isEmpty) return null;
  ref.watch(homeSnapshotCacheRevisionProvider);
  return ref.watch(homeSnapshotCacheStoreProvider).read(profileId);
});
