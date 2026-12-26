import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../core/network/tls_tofu_io.dart';

/// Codecs advertised to go2rtc's `/live/mse/api/ws` handler so native `libmpv`
/// (with Android MediaCodec hardware decode) receives zero-transcode H.265/HEVC,
/// H.264, AAC, Opus, or FLAC fragmented MP4 tracks.
const String kNativeMseCodecs =
    'avc1.640029,avc1.64002A,avc1.640033,'
    'hvc1.1.6.L153.B0,hev1.1.6.L153.B0,'
    'mp4a.40.2,mp4a.40.5,flac,opus';

/// Bridges Frigate's authenticated go2rtc MSE WebSocket (`/live/mse/api/ws`)
/// to a local loopback HTTP fragmented-MP4 URL (`http://127.0.0.1:<port>/...`)
/// consumable directly by `media_kit` (`libmpv`).
///
/// Why this bridge exists:
/// 1. Frigate 0.18+ removed `/api/go2rtc/api/*` (returning HTTP 404 for
///    `stream.mp4`) while keeping `/live/mse/api/ws` as the official auth-gated
///    live streaming endpoint across Frigate 0.14–0.18+.
/// 2. WebSocket transport bypasses HTTP `proxy_buffering` in Frigate's nginx
///    and external WAN proxies (FRP / Caddy / Nginx), delivering low-latency
///    H.265 HD and H.264 Sub streams over a single HTTPS port.
/// 3. Uses Aguet's pinned TLS TOFU `HttpClient` and supports automatic JWT
///    refresh on 401 without weakening certificate checks.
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

  static const int _maxPreConnectBufferBytes = 4 * 1024 * 1024;

  HttpServer? _server;
  HttpClient? _wsHttpClient;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _wsSub;
  HttpResponse? _activeResponse;

  String? _localStreamUrl;
  late final String _pathToken;

  List<int>? _initSegment;
  final List<List<int>> _pendingFrames = <List<int>>[];
  int _pendingBytes = 0;

  bool _receivedBinaryFrame = false;
  bool _wsDone = false;
  bool _reportedError = false;
  bool _closed = false;

  String get localStreamUrl => _localStreamUrl ?? '';

  static String _randomToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<String> start() async {
    if (_closed) {
      throw StateError('Bridge already closed');
    }

    _pathToken = _randomToken();

    // 1. Bind ephemeral local loopback server for libmpv.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_closed) {
      await server.close(force: true);
      throw StateError('Bridge closed during server bind');
    }
    _server = server;
    _localStreamUrl =
        'http://127.0.0.1:${server.port}/$_pathToken/stream.mp4';
    server.listen(_handleHttpRequest, onError: (_) {});

    // 2. Connect authenticated TOFU WebSocket to Frigate `/live/mse/api/ws`.
    try {
      await _connectWebSocket();
    } catch (e) {
      await close();
      rethrow;
    }

    return _localStreamUrl!;
  }

  Future<void> _connectWebSocket() async {
    Future<WebSocket> openWithToken(String? token) async {
      final client = createTofuHttpClient(
        trustedSha256: trustedSha256,
        connectionTimeout: connectTimeout,
      );
      try {
        final headers = <String, dynamic>{};
        final trimmed = token?.trim();
        if (trimmed != null && trimmed.isNotEmpty) {
          headers[HttpHeaders.cookieHeader] = 'frigate_token=$trimmed';
          headers[HttpHeaders.authorizationHeader] = 'Bearer $trimmed';
        }
        final ws = await WebSocket.connect(
          wsUrl,
          headers: headers.isEmpty ? null : headers,
          customClient: client,
        ).timeout(connectTimeout);
        _wsHttpClient = client;
        return ws;
      } catch (_) {
        client.close(force: true);
        rethrow;
      }
    }

    WebSocket ws;
    try {
      ws = await openWithToken(jwtToken);
    } on WebSocketException {
      // If the stored JWT expired, trigger a FrigateApiClient re-login and
      // retry once only if we actually obtained a fresh token.
      final refresher = onRefreshJwtToken;
      if (refresher != null && !_closed) {
        final fresh = await refresher();
        if (!_closed &&
            fresh != null &&
            fresh.trim().isNotEmpty &&
            fresh.trim() != jwtToken?.trim()) {
          ws = await openWithToken(fresh);
        } else {
          rethrow;
        }
      } else {
        rethrow;
      }
    }

    if (_closed) {
      await ws.close();
      _wsHttpClient?.close(force: true);
      _wsHttpClient = null;
      return;
    }

    ws.pingInterval = const Duration(seconds: 15);
    _socket = ws;

    _wsSub = ws.listen(
      _onWsMessage,
      onError: (Object err) {
        _emitError('MSE WebSocket error: $err');
        _finishActiveResponse();
      },
      onDone: () {
        _wsDone = true;
        _finishActiveResponse();
        if (!_closed) {
          if (!_receivedBinaryFrame) {
            _emitError('MSE stream closed before receiving video');
          } else {
            onUnexpectedClose?.call();
          }
        }
      },
      cancelOnError: true,
    );

    // Kick off go2rtc MSE fMP4 streaming with native codec list.
    ws.add(jsonEncode({'type': 'mse', 'value': kNativeMseCodecs}));
  }

  void _onWsMessage(dynamic data) {
    if (_closed) return;

    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          final type = decoded['type']?.toString();
          final value = decoded['value']?.toString();
          if (type == 'error') {
            _emitError('go2rtc MSE: ${value ?? 'stream error'}');
            _finishActiveResponse();
          }
        }
      } catch (_) {
        // Ignore non-JSON informational text frames.
      }
      return;
    }

    if (data is List<int> && data.isNotEmpty) {
      _receivedBinaryFrame = true;

      // The very first binary frame from go2rtc MSE is the fMP4 init segment
      // (`ftyp` + `moov`). Retain it so the HTTP response always begins with
      // valid MP4 headers even if libmpv connects a few milliseconds later.
      _initSegment ??= data;

      final resp = _activeResponse;
      if (resp != null) {
        _writeToResponse(resp, data);
      } else {
        // Buffer briefly until libmpv opens the loopback GET request.
        if (!identical(data, _initSegment)) {
          _pendingFrames.add(data);
          _pendingBytes += data.length;
          while (_pendingBytes > _maxPreConnectBufferBytes &&
              _pendingFrames.isNotEmpty) {
            final dropped = _pendingFrames.removeAt(0);
            _pendingBytes -= dropped.length;
          }
        }
      }
    }
  }

  void _handleHttpRequest(HttpRequest request) {
    if (_closed || request.uri.path != '/$_pathToken/stream.mp4') {
      request.response
        ..statusCode = HttpStatus.notFound
        ..close();
      return;
    }

    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('Accept-Ranges', 'none');
    response.bufferOutput = false;

    if (request.method.toUpperCase() == 'HEAD') {
      response.close();
      return;
    }

    // Replace any previous consumer cleanly.
    final prev = _activeResponse;
    if (prev != null && !identical(prev, response)) {
      _activeResponse = null;
      try {
        prev.close();
      } catch (_) {}
    }

    _activeResponse = response;

    // Flush init segment + any pre-buffered keyframes immediately.
    final init = _initSegment;
    if (init != null) {
      _writeToResponse(response, init);
    }
    if (_pendingFrames.isNotEmpty) {
      for (final frame in _pendingFrames) {
        if (!identical(_activeResponse, response)) break;
        _writeToResponse(response, frame);
      }
      _pendingFrames.clear();
      _pendingBytes = 0;
    }

    if (_wsDone) {
      _finishActiveResponse();
      return;
    }

    response.done.then(
      (_) {
        if (identical(_activeResponse, response)) {
          _activeResponse = null;
        }
      },
      onError: (_) {
        if (identical(_activeResponse, response)) {
          _activeResponse = null;
        }
      },
    );
  }

  void _writeToResponse(HttpResponse response, List<int> chunk) {
    try {
      response.add(chunk);
    } catch (_) {
      if (identical(_activeResponse, response)) {
        _activeResponse = null;
      }
    }
  }

  void _finishActiveResponse() {
    final resp = _activeResponse;
    _activeResponse = null;
    if (resp != null) {
      try {
        resp.close();
      } catch (_) {}
    }
  }

  void _emitError(String message) {
    if (_reportedError || _closed) return;
    _reportedError = true;
    debugPrint('[Aguet MSE-WS] $wsUrl: $message');
    onError?.call(message);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;

    _pendingFrames.clear();
    _pendingBytes = 0;
    _initSegment = null;

    _finishActiveResponse();

    try {
      await _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;

    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;

    try {
      _wsHttpClient?.close(force: true);
    } catch (_) {}
    _wsHttpClient = null;

    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
  }
}
