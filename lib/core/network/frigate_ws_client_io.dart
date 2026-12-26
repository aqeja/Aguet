import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/server_profile.dart';
import 'frigate_ws_client.dart';
import 'tls_tofu_io.dart';

FrigateWsSession createFrigateWsSession({
  required String baseUrl,
  required String? trustedSha256,
  required Future<String?> Function() tokenProvider,
}) {
  return _IoFrigateWsSession(
    baseUrl: baseUrl,
    trustedSha256: trustedSha256,
    tokenProvider: tokenProvider,
  );
}

class _IoFrigateWsSession implements FrigateWsSession {
  _IoFrigateWsSession({
    required this.baseUrl,
    required this.trustedSha256,
    required this.tokenProvider,
  });

  final String baseUrl;
  final String? trustedSha256;
  final Future<String?> Function() tokenProvider;

  final _messagesController = StreamController<FrigateWsMessage>.broadcast();
  final _connectedController = StreamController<bool>.broadcast();

  WebSocket? _socket;
  HttpClient? _httpClient;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _connected = false;
  int _backoffSeconds = 2;

  @override
  Stream<FrigateWsMessage> get messages => _messagesController.stream;

  @override
  Stream<bool> get connectedStream => _connectedController.stream;

  @override
  bool get isConnected => _connected;

  @override
  void start() {
    if (_disposed) return;
    _connect();
  }

  @override
  bool publish(String topic, String payload) {
    final socket = _socket;
    if (!_connected || socket == null || _disposed) return false;
    try {
      socket.add(jsonEncode({'topic': topic, 'payload': payload}));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _closeSocketOnly();

    try {
      final uri = Uri.parse(ServerProfile.normalizeBaseUrl(baseUrl));
      final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
      final normalizedPath = uri.path.endsWith('/')
          ? uri.path.substring(0, uri.path.length - 1)
          : uri.path;
      final wsUri = uri.replace(
        scheme: wsScheme,
        path: '$normalizedPath/ws',
      );

      final token = await tokenProvider();
      if (_disposed) return;

      _httpClient = createTofuHttpClient(
        trustedSha256: trustedSha256,
        connectionTimeout: const Duration(seconds: 8),
      );

      final socket = await WebSocket.connect(
        wsUri.toString(),
        headers: token != null && token.isNotEmpty
            ? {HttpHeaders.cookieHeader: 'frigate_token=$token'}
            : null,
        customClient: _httpClient,
      ).timeout(const Duration(seconds: 8));

      if (_disposed) {
        await socket.close();
        return;
      }

      _socket = socket;
      _backoffSeconds = 2;
      _setConnected(true);

      socket.listen(
        (dynamic data) {
          final parsed = FrigateWsMessage.tryParse(data);
          if (parsed != null && !_messagesController.isClosed) {
            _messagesController.add(parsed);
          }
        },
        onError: (_) => _scheduleReconnect(),
        onDone: _scheduleReconnect,
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    if (!_connectedController.isClosed) {
      _connectedController.add(value);
    }
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _setConnected(false);
    _closeSocketOnly();

    _reconnectTimer?.cancel();
    final delay = _backoffSeconds;
    _backoffSeconds = (_backoffSeconds * 2).clamp(2, 16);
    _reconnectTimer = Timer(Duration(seconds: delay), _connect);
  }

  void _closeSocketOnly() {
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
    try {
      _httpClient?.close(force: true);
    } catch (_) {}
    _httpClient = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _closeSocketOnly();
    _messagesController.close();
    _connectedController.close();
  }
}
