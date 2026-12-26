import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_preferences.dart';
import '../models/server_profile.dart';
import 'camera_frame_disk_cache.dart';
import 'home_snapshot_cache.dart';
import 'secure_credential_store.dart';

@immutable
class ServerProfilesState {
  const ServerProfilesState({
    this.profiles = const [],
    this.activeProfileId,
  });

  final List<ServerProfile> profiles;
  final String? activeProfileId;

  ServerProfile? get activeProfile {
    if (profiles.isEmpty) return null;
    if (activeProfileId == null) return profiles.first;
    for (final p in profiles) {
      if (p.id == activeProfileId) return p;
    }
    return profiles.first;
  }

  ServerProfilesState copyWith({
    List<ServerProfile>? profiles,
    String? activeProfileId,
    bool clearActiveProfileId = false,
  }) {
    return ServerProfilesState(
      profiles: profiles ?? this.profiles,
      activeProfileId: clearActiveProfileId
          ? null
          : (activeProfileId ?? this.activeProfileId),
    );
  }
}

final serverProfilesProvider =
    NotifierProvider<ServerProfilesNotifier, ServerProfilesState>(
  ServerProfilesNotifier.new,
);

class ServerProfilesNotifier extends Notifier<ServerProfilesState> {
  static const _profilesKey = 'aguet.server_profiles';
  static const _activeIdKey = 'aguet.active_server_id';

  @override
  ServerProfilesState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_profilesKey);
    final activeId = prefs.getString(_activeIdKey);

    if (raw == null || raw.isEmpty) {
      return const ServerProfilesState();
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const ServerProfilesState();
      final profiles = decoded
          .whereType<Map>()
          .map(
            (e) => ServerProfile.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .toList();
      return ServerProfilesState(
        profiles: profiles,
        activeProfileId: activeId ?? (profiles.isNotEmpty ? profiles.first.id : null),
      );
    } catch (_) {
      return const ServerProfilesState();
    }
  }

  Future<void> upsertProfile(
    ServerProfile profile, {
    String? password,
    bool setActive = false,
  }) async {
    final list = [...state.profiles];
    final idx = list.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      list[idx] = profile;
    } else {
      list.add(profile);
    }

    if (password != null && password.isNotEmpty) {
      await ref
          .read(credentialStoreProvider)
          .writePassword(profile.id, password);
    }

    final nextActiveId =
        setActive || state.activeProfileId == null ? profile.id : state.activeProfileId;

    state = state.copyWith(
      profiles: list,
      activeProfileId: nextActiveId,
    );
    await _persist();
  }

  Future<void> setActiveProfile(String profileId) async {
    if (!state.profiles.any((p) => p.id == profileId)) return;
    state = state.copyWith(activeProfileId: profileId);
    await _persist();
  }

  Future<void> trustCertificate(String profileId, String sha256Fingerprint) async {
    final list = [...state.profiles];
    final idx = list.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;

    list[idx] = list[idx].copyWith(trustedCertSha256: sha256Fingerprint);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> clearTrustedCertificate(String profileId) async {
    final list = [...state.profiles];
    final idx = list.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;

    list[idx] = list[idx].copyWith(clearTrustedCert: true);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> deleteProfile(String profileId) async {
    final list = state.profiles.where((p) => p.id != profileId).toList();
    await ref.read(credentialStoreProvider).clearProfileSecrets(profileId);
    await ref.read(homeSnapshotCacheStoreProvider).clear(profileId);
    await deleteCameraFramesForProfile(profileId);
    ref.read(homeSnapshotCacheRevisionProvider.notifier).state++;

    final nextActive = state.activeProfileId == profileId
        ? (list.isNotEmpty ? list.first.id : null)
        : state.activeProfileId;

    state = ServerProfilesState(
      profiles: list,
      activeProfileId: nextActive,
    );
    await _persist();
  }

  Future<void> _persist() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final encoded = jsonEncode(state.profiles.map((p) => p.toJson()).toList());
    await prefs.setString(_profilesKey, encoded);
    if (state.activeProfileId != null) {
      await prefs.setString(_activeIdKey, state.activeProfileId!);
    } else {
      await prefs.remove(_activeIdKey);
    }
  }
}
