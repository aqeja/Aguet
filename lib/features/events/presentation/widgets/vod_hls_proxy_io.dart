import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../../core/network/tls_tofu_io.dart';

/// Local loopback HTTP proxy for Frigate's `nginx-vod-module` HLS endpoints
/// (`/vod/event/<id>` or `/vod/<cam>/start/<start>/end/<end>`).
///
/// Benefits over downloading `/clip.mp4`:
/// 1. Starts playback in tens of milliseconds without spawning Frigate's
///    `ffmpeg` concat process (which can deadlock on cameras with noisy PTS
///    logs in Frigate 0.18.4).
/// 2. Preserves strict TOFU TLS pinning and automatic 401 JWT refresh.
/// 3. Detects `502 Bad Gateway` track-count mismatches on mixed-audio historical
///    recordings (`index-v1-a1.m3u8`) and transparently falls back to Frigate's
///    video-only HLS variant (`index-v1.m3u8`).
class FrigateVodHlsProxy {
  FrigateVodHlsProxy({
    required this.vodBaseUrl,
    required this.trustedSha256,
    required this.jwtToken,
    this.onRefreshJwtToken,
    this.requestTimeout = const Duration(seconds: 12),
  });

  final String vodBaseUrl;
  final String? trustedSha256;
  final String? jwtToken;
  final Future<String?> Function()? onRefreshJwtToken;
  final Duration requestTimeout;

  HttpServer? _server;
  HttpClient? _upstreamClient;
  String? _activeToken;
  late final String _pathToken;
  late final String _normalizedBase;
  String? _directUpstreamUrl;
  String? _lastUpstreamError;
  int? _lastUpstreamStatusCode;

  /// Human-readable description of the most recent upstream failure observed
  /// while proxying media to `libmpv` (e.g. `Upstream HTTP 502: ...` or
  /// `Upstream request timed out`).
  String? get lastUpstreamError => _lastUpstreamError;

  /// HTTP status code of the most recent upstream error (`>= 400`), if any.
  int? get lastUpstreamStatusCode => _lastUpstreamStatusCode;

  /// One-shot prefetched playlist cache so the preflight check adds zero extra
  /// network transfer when `libmpv` opens the playlist.
  final Map<String, _CachedVodEntry> _prefetchCache = <String, _CachedVodEntry>{};
  bool _closed = false;

  static String _randomToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Resolves a playable HLS playlist URL on `127.0.0.1` and starts the proxy.
  /// Throws if Frigate VOD has no recordings for this clip (e.g. HTTP 404).
  Future<String> start() async {
    if (_closed) {
      throw StateError('VOD proxy already closed');
    }

    _activeToken = jwtToken?.trim();
    _pathToken = _randomToken();
    _normalizedBase = vodBaseUrl.endsWith('/')
        ? vodBaseUrl.substring(0, vodBaseUrl.length - 1)
        : vodBaseUrl;

    _upstreamClient = createTofuHttpClient(
      trustedSha256: trustedSha256,
      connectionTimeout: requestTimeout,
    );

    try {
      final resolvedPlaylist = await _resolvePlayablePlaylist();
      if (_closed) {
        throw StateError('VOD proxy closed during preflight');
      }

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_closed) {
        await server.close(force: true);
        throw StateError('VOD proxy closed during bind');
      }
      _server = server;
      server.listen(_handleRequest, onError: (_) {});

      return 'http://127.0.0.1:${server.port}/$_pathToken/$resolvedPlaylist';
    } catch (_) {
      await close();
      rethrow;
    }
  }

  /// Starts a local TOFU-authenticated streaming proxy for a single progressive
  /// or chunked-fMP4 endpoint (such as `/api/aguet/clip?...&height=1080`).
  /// Probes availability via `HEAD` first so HTTP 404 falls back in <50ms.
  Future<String> startDirectStream(String upstreamUrl) async {
    if (_closed) {
      throw StateError('VOD proxy already closed');
    }

    _activeToken = jwtToken?.trim();
    _pathToken = _randomToken();
    _directUpstreamUrl = upstreamUrl;
    _normalizedBase = upstreamUrl;

    _upstreamClient = createTofuHttpClient(
      trustedSha256: trustedSha256,
      connectionTimeout: requestTimeout,
    );

    try {
      final probe = await _openUpstreamUri(
        Uri.parse(upstreamUrl),
        method: 'HEAD',
      );
      await probe.drain<void>();
      if (probe.statusCode != HttpStatus.ok &&
          probe.statusCode != HttpStatus.partialContent) {
        _lastUpstreamStatusCode = probe.statusCode;
        _lastUpstreamError = 'Upstream HTTP ${probe.statusCode}';
        throw HttpException(
          'Compressed clip endpoint returned HTTP ${probe.statusCode}',
        );
      }

      if (_closed) {
        throw StateError('VOD proxy closed during probe');
      }

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_closed) {
        await server.close(force: true);
        throw StateError('VOD proxy closed during bind');
      }
      _server = server;
      server.listen(_handleRequest, onError: (_) {});

      return 'http://127.0.0.1:${server.port}/$_pathToken/clip.mp4';
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<String> _resolvePlayablePlaylist() async {
    // 1. Fetch master.m3u8
    final masterResp = await _fetchBytes('master.m3u8');
    if (masterResp.statusCode != HttpStatus.ok) {
      throw HttpException(
        'VOD master.m3u8 returned HTTP ${masterResp.statusCode}',
      );
    }
    final masterText = utf8.decode(masterResp.bytes, allowMalformed: true);
    final childPlaylist = _extractFirstPlaylistUri(masterText);
    if (childPlaylist == null) {
      // Already a media playlist
      _prefetchCache['master.m3u8'] = _CachedVodEntry(
        bytes: masterResp.bytes,
        contentType: masterResp.contentType,
      );
      return 'master.m3u8';
    }

    // 2. Fetch child media playlist (e.g. index-v1-a1.m3u8 or index-v1.m3u8)
    final childResp = await _fetchBytes(childPlaylist);
    if (childResp.statusCode != HttpStatus.ok) {
      throw HttpException(
        'VOD $childPlaylist returned HTTP ${childResp.statusCode}',
      );
    }
    final childText = utf8.decode(childResp.bytes, allowMalformed: true);
    final firstSeg = _extractFirstSegmentUri(childText);
    if (firstSeg == null) {
      throw const HttpException('VOD playlist contains no media segments');
    }

    // 3. Lightweight 1KB Range probe on the first segment: catches nginx-vod
    //    502 audio track-count mismatches in ~6–35ms WITHOUT downloading a
    //    multi-megabyte 3K segment before playback begins.
    final probeStatus = await _probeSegmentRange(firstSeg);
    if (probeStatus == HttpStatus.ok ||
        probeStatus == HttpStatus.partialContent) {
      _prefetchCache[childPlaylist] = _CachedVodEntry(
        bytes: childResp.bytes,
        contentType: childResp.contentType,
      );
      return childPlaylist;
    }

    // 4. If an audio+video variant (e.g. `index-v1-a1.m3u8`) failed with 502
    //    (mixed audio/no-audio camera segments), fall back to `index-v1.m3u8`.
    final videoOnlyPlaylist = _deriveVideoOnlyPlaylist(childPlaylist);
    if (videoOnlyPlaylist != null && videoOnlyPlaylist != childPlaylist) {
      debugPrint(
        '[Aguet VOD] $childPlaylist segment returned HTTP $probeStatus; '
        'falling back to video-only $videoOnlyPlaylist',
      );
      final vResp = await _fetchBytes(videoOnlyPlaylist);
      if (vResp.statusCode == HttpStatus.ok) {
        final vText = utf8.decode(vResp.bytes, allowMalformed: true);
        final vFirstSeg = _extractFirstSegmentUri(vText);
        if (vFirstSeg != null) {
          final vStatus = await _probeSegmentRange(vFirstSeg);
          if (vStatus == HttpStatus.ok ||
              vStatus == HttpStatus.partialContent) {
            _prefetchCache[videoOnlyPlaylist] = _CachedVodEntry(
              bytes: vResp.bytes,
              contentType: vResp.contentType,
            );
            return videoOnlyPlaylist;
          }
        }
      }
    }

    throw HttpException(
      'VOD segment $firstSeg returned HTTP $probeStatus',
    );
  }

  static String? _extractFirstPlaylistUri(String m3u8) {
    for (final raw in const LineSplitter().convert(m3u8)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.contains('.m3u8')) return line;
    }
    return null;
  }

  static String? _extractFirstSegmentUri(String m3u8) {
    for (final raw in const LineSplitter().convert(m3u8)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      return line;
    }
    return null;
  }

  static String? _deriveVideoOnlyPlaylist(String playlistUri) {
    // Converts `index-v1-a1.m3u8` (preserving optional query string) to `index-v1.m3u8`.
    final match = RegExp(r'^(index-v\d+)-a\d+(\.m3u8.*)$').firstMatch(playlistUri);
    if (match == null) return null;
    return '${match.group(1)}${match.group(2)}';
  }

  Uri _buildUpstreamUri(String relativePath) {
    if (_directUpstreamUrl != null) {
      return Uri.parse(_directUpstreamUrl!);
    }
    final cleaned = relativePath.startsWith('/')
        ? relativePath.substring(1)
        : relativePath;
    return Uri.parse('$_normalizedBase/$cleaned');
  }

  Future<HttpClientResponse> _openUpstreamUri(
    Uri uri, {
    String method = 'GET',
    String? rangeHeader,
  }) async {
    Future<HttpClientResponse> sendOnce(String? token) async {
      final client = _upstreamClient;
      if (client == null || _closed) {
        throw StateError('VOD proxy closed');
      }
      final req = await client.openUrl(method, uri).timeout(requestTimeout);
      if (token != null && token.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, 'frigate_token=$token');
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (rangeHeader != null && rangeHeader.isNotEmpty) {
        req.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }
      return req.close().timeout(requestTimeout);
    }

    var resp = await sendOnce(_activeToken);
    if (resp.statusCode == HttpStatus.unauthorized &&
        onRefreshJwtToken != null &&
        !_closed) {
      await resp.drain<void>();
      final fresh = (await onRefreshJwtToken!())?.trim();
      if (fresh != null && fresh.isNotEmpty && fresh != _activeToken) {
        _activeToken = fresh;
        resp = await sendOnce(_activeToken);
      }
    }
    return resp;
  }

  Future<HttpClientResponse> _openUpstream(
    String relativePath, {
    String method = 'GET',
    String? rangeHeader,
  }) {
    return _openUpstreamUri(
      _buildUpstreamUri(relativePath),
      method: method,
      rangeHeader: rangeHeader,
    );
  }

  Future<int> _probeSegmentRange(String relativePath) async {
    final resp = await _openUpstream(
      relativePath,
      rangeHeader: 'bytes=0-1023',
    );
    await resp.drain<void>();
    return resp.statusCode;
  }

  Future<_FetchedVodBytes> _fetchBytes(String relativePath) async {
    final resp = await _openUpstream(relativePath);
    final chunks = <int>[];
    await for (final chunk in resp.timeout(requestTimeout)) {
      chunks.addAll(chunk);
    }
    final ct = resp.headers.value(HttpHeaders.contentTypeHeader) ??
        'application/octet-stream';
    return _FetchedVodBytes(
      statusCode: resp.statusCode,
      contentType: ct,
      bytes: chunks,
    );
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final prefix = '/$_pathToken/';
    final rawPath = request.uri.path;
    if (_closed || !rawPath.startsWith(prefix)) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..close();
      return;
    }

    final relNoQuery = rawPath.substring(prefix.length);
    final relativePath = request.uri.hasQuery
        ? '$relNoQuery?${request.uri.query}'
        : relNoQuery;

    final response = request.response;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);

    // Serve prefetched entry directly from RAM if no Range sub-slice requested.
    final cached =
        (rangeHeader == null || rangeHeader.isEmpty)
            ? _prefetchCache[relativePath]
            : null;
    if (cached != null) {
      // Keep tiny m3u8 playlists reusable; release multi-MB segment after serving.
      if (!relativePath.contains('.m3u8')) {
        _prefetchCache.remove(relativePath);
      }
      response.statusCode = HttpStatus.ok;
      response.headers.set(HttpHeaders.contentTypeHeader, cached.contentType);
      response.headers.set(HttpHeaders.contentLengthHeader, cached.bytes.length);
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (request.method.toUpperCase() != 'HEAD') {
        response.add(cached.bytes);
      }
      await response.close();
      return;
    }

    try {
      final upstream = await _openUpstream(
        relativePath,
        method: request.method,
        rangeHeader: rangeHeader,
      );
      if (_closed) {
        await upstream.drain<void>();
        await response.close();
        return;
      }

      response.statusCode = upstream.statusCode;
      final ct = upstream.headers.value(HttpHeaders.contentTypeHeader);
      if (ct != null) {
        response.headers.set(HttpHeaders.contentTypeHeader, ct);
      }
      final cl = upstream.headers.value(HttpHeaders.contentLengthHeader);
      if (cl != null) {
        response.headers.set(HttpHeaders.contentLengthHeader, cl);
      }
      final cr = upstream.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null) {
        response.headers.set(HttpHeaders.contentRangeHeader, cr);
      }
      final ar = upstream.headers.value(HttpHeaders.acceptRangesHeader);
      if (ar != null) {
        response.headers.set(HttpHeaders.acceptRangesHeader, ar);
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      response.bufferOutput = false;

      if (upstream.statusCode >= 400) {
        _lastUpstreamStatusCode = upstream.statusCode;
        if (request.method.toUpperCase() == 'HEAD') {
          _lastUpstreamError = 'Upstream HTTP ${upstream.statusCode}';
          await upstream.drain<void>();
        } else {
          final isTextBody = ct != null &&
              (ct.toLowerCase().contains('text/') ||
                  ct.toLowerCase().contains('json'));
          final declaredLen = int.tryParse(cl ?? '');
          if (isTextBody && (declaredLen == null || declaredLen <= 2048)) {
            final errBytes = <int>[];
            await for (final chunk in upstream.timeout(requestTimeout)) {
              if (errBytes.length < 2048) {
                errBytes.addAll(chunk);
              }
            }
            final detail = utf8
                .decode(errBytes, allowMalformed: true)
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
            _lastUpstreamError = detail.isNotEmpty
                ? 'Upstream HTTP ${upstream.statusCode}: '
                    '${detail.length > 160 ? '${detail.substring(0, 160)}…' : detail}'
                : 'Upstream HTTP ${upstream.statusCode}';
            response.add(errBytes);
          } else {
            _lastUpstreamError = 'Upstream HTTP ${upstream.statusCode}';
            await response.addStream(upstream);
          }
        }
      } else if (request.method.toUpperCase() == 'HEAD') {
        await upstream.drain<void>();
      } else {
        await response.addStream(upstream);
      }
      await response.close();
    } on TimeoutException {
      if (!_closed) {
        _lastUpstreamStatusCode = HttpStatus.gatewayTimeout;
        _lastUpstreamError =
            'Upstream request timed out (${requestTimeout.inSeconds}s)';
      }
      try {
        response.statusCode = HttpStatus.gatewayTimeout;
        await response.close();
      } catch (_) {}
    } on SocketException catch (e) {
      if (!_closed) {
        _lastUpstreamStatusCode = HttpStatus.badGateway;
        _lastUpstreamError = 'Upstream network error: ${e.message}';
      }
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    } on TlsException catch (e) {
      if (!_closed) {
        _lastUpstreamStatusCode = HttpStatus.badGateway;
        _lastUpstreamError = 'Upstream TLS error: ${e.message}';
      }
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    } catch (e) {
      if (!_closed) {
        _lastUpstreamStatusCode = HttpStatus.badGateway;
        _lastUpstreamError = 'Upstream proxy error: $e';
      }
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _prefetchCache.clear();
    try {
      _upstreamClient?.close(force: true);
    } catch (_) {}
    _upstreamClient = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
  }
}

class _CachedVodEntry {
  const _CachedVodEntry({required this.bytes, required this.contentType});
  final List<int> bytes;
  final String contentType;
}

class _FetchedVodBytes {
  const _FetchedVodBytes({
    required this.statusCode,
    required this.contentType,
    required this.bytes,
  });
  final int statusCode;
  final String contentType;
  final List<int> bytes;
}
