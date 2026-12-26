import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_preferences.dart';
import '../models/notification_channel.dart';
import '../storage/secure_credential_store.dart';

const _kChannelsPrefsKey = 'aguet.notification_channels.v1';

String _secretStorageKey(String channelId) => 'notify_secret_$channelId';

final notificationChannelsProvider = StateNotifierProvider<
    NotificationChannelsNotifier, List<NotificationChannelConfig>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final credStore = ref.watch(credentialStoreProvider);
  return NotificationChannelsNotifier(prefs, credStore);
});

class NotificationChannelsNotifier
    extends StateNotifier<List<NotificationChannelConfig>> {
  NotificationChannelsNotifier(this._prefs, this._credStore)
      : super(_load(_prefs));

  final SharedPreferences _prefs;
  final CredentialStore _credStore;

  static List<NotificationChannelConfig> _load(SharedPreferences prefs) {
    final raw = prefs.getString(_kChannelsPrefsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(
              (m) => NotificationChannelConfig.fromJson(
                m.map((k, v) => MapEntry(k.toString(), v)),
              ),
            )
            .where((c) => c.id.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _persist(List<NotificationChannelConfig> next) async {
    state = next;
    await _prefs.setString(
      _kChannelsPrefsKey,
      jsonEncode(next.map((c) => c.toJson()).toList()),
    );
  }

  Future<void> saveChannel(
    NotificationChannelConfig channel, {
    String? signingSecret,
  }) async {
    var updated = channel;
    if (signingSecret != null) {
      final trimmed = signingSecret.trim();
      if (trimmed.isNotEmpty) {
        await _credStore.writePassword(_secretStorageKey(channel.id), trimmed);
        updated = channel.copyWith(hasSigningSecret: true);
      } else {
        await _credStore.clearProfileSecrets(_secretStorageKey(channel.id));
        updated = channel.copyWith(hasSigningSecret: false);
      }
    }

    final exists = state.any((c) => c.id == updated.id);
    final next = exists
        ? [for (final c in state) if (c.id == updated.id) updated else c]
        : [...state, updated];
    await _persist(next);
  }

  Future<void> toggleEnabled(String id, bool enabled) async {
    final next = [
      for (final c in state)
        if (c.id == id) c.copyWith(enabled: enabled) else c,
    ];
    await _persist(next);
  }

  Future<void> deleteChannel(String id) async {
    await _credStore.clearProfileSecrets(_secretStorageKey(id));
    await _persist(state.where((c) => c.id != id).toList());
  }

  Future<String?> readSigningSecret(String id) {
    return _credStore.readPassword(_secretStorageKey(id));
  }

  /// Sends a live test push card / JSON payload to the configured Webhook.
  Future<String?> sendTestPush(
    NotificationChannelConfig channel, {
    String? overrideSecret,
  }) async {
    final secret =
        overrideSecret ?? await readSigningSecret(channel.id);
    final payload = buildNotificationTestPayload(
      channel: channel,
      signingSecret: secret,
    );

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (_) => true,
      ),
    );
    try {
      final resp = await dio.post<dynamic>(
        channel.webhookUrl.trim(),
        data: payload,
        options: Options(contentType: Headers.jsonContentType),
      );
      if (resp.statusCode != null &&
          resp.statusCode! >= 200 &&
          resp.statusCode! < 300) {
        // Feishu returns HTTP 200 with JSON `{ "code": 0 }` or `{ "StatusCode": 0 }`
        if (resp.data is Map) {
          final map = resp.data as Map;
          final code = map['code'] ?? map['StatusCode'];
          if (code != null && code != 0) {
            return map['msg']?.toString() ?? 'Webhook error code $code';
          }
        }
        return null;
      }
      return 'HTTP ${resp.statusCode}';
    } catch (e) {
      return e.toString();
    } finally {
      dio.close(force: true);
    }
  }
}
