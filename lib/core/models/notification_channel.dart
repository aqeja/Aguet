import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

enum NotificationChannelType {
  feishuBot,
  genericWebhook,
}

/// Configuration for an external notification push channel (Feishu Bot /
/// Generic Webhook). Signing secrets are stored separately in Keystore-backed
/// `CredentialStore` and never serialized into plain SharedPreferences.
@immutable
class NotificationChannelConfig {
  const NotificationChannelConfig({
    required this.id,
    required this.name,
    required this.type,
    required this.webhookUrl,
    this.enabled = true,
    this.cameraFilters = const [],
    this.labelFilters = const [],
    this.deepLinkTemplate = 'aguet://event/{event_id}',
    this.hasSigningSecret = false,
  });

  final String id;
  final String name;
  final NotificationChannelType type;
  final String webhookUrl;
  final bool enabled;
  final List<String> cameraFilters;
  final List<String> labelFilters;
  final String deepLinkTemplate;
  final bool hasSigningSecret;

  String resolveDeepLink(String eventId) {
    return deepLinkTemplate.replaceAll(
      '{event_id}',
      Uri.encodeComponent(eventId),
    );
  }

  NotificationChannelConfig copyWith({
    String? name,
    NotificationChannelType? type,
    String? webhookUrl,
    bool? enabled,
    List<String>? cameraFilters,
    List<String>? labelFilters,
    String? deepLinkTemplate,
    bool? hasSigningSecret,
  }) {
    return NotificationChannelConfig(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      webhookUrl: webhookUrl ?? this.webhookUrl,
      enabled: enabled ?? this.enabled,
      cameraFilters: cameraFilters ?? this.cameraFilters,
      labelFilters: labelFilters ?? this.labelFilters,
      deepLinkTemplate: deepLinkTemplate ?? this.deepLinkTemplate,
      hasSigningSecret: hasSigningSecret ?? this.hasSigningSecret,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'webhookUrl': webhookUrl,
        'enabled': enabled,
        'cameraFilters': cameraFilters,
        'labelFilters': labelFilters,
        'deepLinkTemplate': deepLinkTemplate,
        'hasSigningSecret': hasSigningSecret,
      };

  factory NotificationChannelConfig.fromJson(Map<String, dynamic> json) {
    final typeName = json['type']?.toString() ?? 'feishuBot';
    final type = NotificationChannelType.values.firstWhere(
      (v) => v.name == typeName,
      orElse: () => NotificationChannelType.feishuBot,
    );
    return NotificationChannelConfig(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      type: type,
      webhookUrl: json['webhookUrl']?.toString() ?? '',
      enabled: json['enabled'] != false,
      cameraFilters: (json['cameraFilters'] is List)
          ? (json['cameraFilters'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
      labelFilters: (json['labelFilters'] is List)
          ? (json['labelFilters'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
      deepLinkTemplate:
          json['deepLinkTemplate']?.toString() ?? 'aguet://event/{event_id}',
      hasSigningSecret: json['hasSigningSecret'] == true,
    );
  }
}

/// Computes Feishu Custom Bot webhook HMAC-SHA256 signature:
/// `base64(HMAC-SHA256(key = "$timestamp\n$secret", msg = ""))`
String computeFeishuWebhookSign({
  required int timestampSeconds,
  required String secret,
}) {
  final key = utf8.encode('$timestampSeconds\n$secret');
  final hmac = Hmac(sha256, key);
  final digest = hmac.convert(const <int>[]);
  return base64Encode(digest.bytes);
}

/// Builds a real Feishu Interactive Card test payload carrying an
/// `aguet://event/<id>` deep link.
Map<String, dynamic> buildNotificationTestPayload({
  required NotificationChannelConfig channel,
  String? signingSecret,
  String sampleEventId = 'demo-event-001',
  int? timestampSeconds,
}) {
  final ts = timestampSeconds ??
      (DateTime.now().millisecondsSinceEpoch ~/ 1000);
  final deepLink = channel.resolveDeepLink(sampleEventId);

  if (channel.type == NotificationChannelType.feishuBot) {
    final payload = <String, dynamic>{
      'msg_type': 'interactive',
      'card': {
        'config': {'wide_screen_mode': true},
        'header': {
          'template': 'blue',
          'title': {
            'tag': 'plain_text',
            'content': 'Aguet · Frigate 告警通道测试',
          },
        },
        'elements': [
          {
            'tag': 'markdown',
            'content': '**通道**：${channel.name}\n'
                '**状态**：Webhook 连通正常\n'
                '**Deep Link**：`$deepLink`',
          },
          {
            'tag': 'action',
            'actions': [
              {
                'tag': 'button',
                'type': 'primary',
                'text': {'tag': 'plain_text', 'content': '在 Aguet 中查看事件'},
                'url': deepLink,
              },
            ],
          },
        ],
      },
    };
    if (signingSecret != null && signingSecret.trim().isNotEmpty) {
      payload['timestamp'] = ts.toString();
      payload['sign'] = computeFeishuWebhookSign(
        timestampSeconds: ts,
        secret: signingSecret.trim(),
      );
    }
    return payload;
  }

  return {
    'source': 'aguet',
    'event': 'test_notification',
    'channel': channel.name,
    'timestamp': ts,
    'deep_link': deepLink,
    'filters': {
      'cameras': channel.cameraFilters,
      'labels': channel.labelFilters,
    },
  };
}

/// Exports a clean, secret-redacted JSON snippet for external server-side
/// Frigate-to-Feishu/Webhook notification bridges.
String exportBridgeConfigJson(NotificationChannelConfig channel) {
  final map = {
    'channel_name': channel.name,
    'type': channel.type.name,
    'webhook_url': channel.webhookUrl,
    'signing_secret': channel.hasSigningSecret ? '<STORED_IN_AGUET_KEYSTORE>' : '',
    'cameras': channel.cameraFilters,
    'labels': channel.labelFilters,
    'deep_link_template': channel.deepLinkTemplate,
  };
  return const JsonEncoder.withIndent('  ').convert(map);
}
