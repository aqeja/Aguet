import 'package:flutter/foundation.dart';

/// Web stub — Flutter Web uses [WebMseVideoView] instead of a dart:io loopback
/// WebSocket-to-HTTP fMP4 bridge.
class Go2RtcMseWsBridge {
  Go2RtcMseWsBridge({
    required this.wsUrl,
    required this.trustedSha256,
    required this.jwtToken,
    this.onRefreshJwtToken,
    this.onError,
    this.onUnexpectedClose,
    this.connectTimeout = const Duration(seconds: 12),
  });

  final String wsUrl;
  final String? trustedSha256;
  final String? jwtToken;
  final Future<String?> Function()? onRefreshJwtToken;
  final ValueChanged<String>? onError;
  final VoidCallback? onUnexpectedClose;
  final Duration connectTimeout;

  String get localStreamUrl =>
      throw UnsupportedError('Go2RtcMseWsBridge is only supported on native');

  Future<String> start() async {
    throw UnsupportedError('Go2RtcMseWsBridge is only supported on native');
  }

  Future<void> close() async {}
}
