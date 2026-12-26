import 'dart:async';

import 'frigate_ws_client.dart';

/// Web preview no-op WS session (browsers block self-signed WSS to LAN).
FrigateWsSession createFrigateWsSession({
  required String baseUrl,
  required String? trustedSha256,
  required Future<String?> Function() tokenProvider,
}) {
  return _WebNoopFrigateWsSession();
}

class _WebNoopFrigateWsSession implements FrigateWsSession {
  @override
  Stream<FrigateWsMessage> get messages => const Stream.empty();

  @override
  Stream<bool> get connectedStream => const Stream.empty();

  @override
  bool get isConnected => false;

  @override
  void start() {}

  @override
  bool publish(String topic, String payload) => false;

  @override
  void dispose() {}
}
