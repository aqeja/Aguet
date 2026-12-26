import 'dart:async';
import 'dart:io';

import '../../../core/network/tls_tofu_io.dart';
import 'webrtc_signaling.dart';

Future<Go2RtcSignalingSocket> openGo2RtcSignalingSocket({
  required String wsUrl,
  required String? trustedSha256,
  required String? jwtToken,
}) async {
  final httpClient = createTofuHttpClient(
    trustedSha256: trustedSha256,
    connectionTimeout: const Duration(seconds: 6),
  );

  try {
    final socket = await WebSocket.connect(
      wsUrl,
      headers: jwtToken != null && jwtToken.isNotEmpty
          ? {HttpHeaders.cookieHeader: 'frigate_token=$jwtToken'}
          : null,
      customClient: httpClient,
    ).timeout(const Duration(seconds: 6));

    return _IoGo2RtcSignalingSocket(socket, httpClient);
  } catch (_) {
    httpClient.close(force: true);
    rethrow;
  }
}

class _IoGo2RtcSignalingSocket implements Go2RtcSignalingSocket {
  _IoGo2RtcSignalingSocket(this._socket, this._httpClient) {
    _socket.listen(
      (dynamic data) {
        if (data is String && !_msgCtrl.isClosed) {
          _msgCtrl.add(data);
        }
      },
      onError: (Object err) {
        if (!_errCtrl.isClosed) _errCtrl.add(err);
      },
      onDone: () {
        if (!_doneCompleter.isCompleted) _doneCompleter.complete();
      },
      cancelOnError: true,
    );
  }

  final WebSocket _socket;
  final HttpClient _httpClient;
  final _msgCtrl = StreamController<String>.broadcast();
  final _errCtrl = StreamController<Object>.broadcast();
  final _doneCompleter = Completer<void>();

  @override
  Stream<String> get messages => _msgCtrl.stream;

  @override
  Stream<Object> get errors => _errCtrl.stream;

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  void send(String message) {
    try {
      _socket.add(message);
    } catch (_) {}
  }

  @override
  void close() {
    try {
      _socket.close();
    } catch (_) {}
    try {
      _httpClient.close(force: true);
    } catch (_) {}
    _msgCtrl.close();
    _errCtrl.close();
    if (!_doneCompleter.isCompleted) _doneCompleter.complete();
  }
}
