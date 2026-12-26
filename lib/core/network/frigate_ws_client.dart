import 'dart:convert';

import 'package:flutter/foundation.dart';

export 'frigate_ws_client_web.dart'
    if (dart.library.io) 'frigate_ws_client_io.dart';

/// Parsed message received from Frigate's `/ws` multiplexed event stream.
@immutable
class FrigateWsMessage {
  const FrigateWsMessage({
    required this.topic,
    required this.payload,
  });

  final String topic;
  final String payload;

  static FrigateWsMessage? tryParse(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final topic = decoded['topic']?.toString();
      if (topic == null || topic.isEmpty) return null;
      final payloadRaw = decoded['payload'];
      final payload = payloadRaw is String
          ? payloadRaw
          : payloadRaw == null
              ? ''
              : jsonEncode(payloadRaw);
      return FrigateWsMessage(topic: topic, payload: payload);
    } catch (_) {
      return null;
    }
  }
}

abstract class FrigateWsSession {
  Stream<FrigateWsMessage> get messages;
  Stream<bool> get connectedStream;
  bool get isConnected;
  void start();
  bool publish(String topic, String payload);
  void dispose();
}
