import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/frigate_config_models.dart';
import '../models/frigate_event_models.dart';
import '../models/frigate_models.dart';
import '../models/server_profile.dart';
import '../storage/secure_credential_store.dart';
import 'frigate_io_adapter.dart';
import 'tls_tofu.dart';

/// Converts a local UTC [offset] to an IANA `Etc/GMT` timezone string accepted
/// by Frigate's `/api/<camera>/recordings/summary?timezone=...` endpoint
/// (POSIX sign convention: UTC+8 => `Etc/GMT-8`, UTC-5 => `Etc/GMT+5`).
String? resolveFrigateTimezoneName([Duration? offset]) {
  final d = offset ?? DateTime.now().timeZoneOffset;
  if (d.inMinutes % 60 != 0) return null;
  final hours = d.inHours;
  if (hours == 0) return 'UTC';
  if (hours > 0 && hours <= 14) return 'Etc/GMT-$hours';
  if (hours < 0 && hours >= -12) return 'Etc/GMT+${-hours}';
  return null;
}

class FrigateAuthException implements Exception {
  const FrigateAuthException(this.message);
  final String message;

  @override
  String toString() => 'FrigateAuthException: $message';
}

class FrigateApiException implements Exception {
  const FrigateApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => 'FrigateApiException($statusCode): $message';
}

abstract class FrigateClient {
  Future<String> getVersion();
  Future<FrigateSystemSnapshot> fetchSystemSnapshot();
  Future<List<int>?> fetchCameraSnapshot(
    String cameraName, {
    int height = 720,
    String? go2rtcStreamName,
    bool preferHdFrame = false,
  });

  /// Exchanges a WebRTC SDP offer with Frigate's HTTP WHEP proxy
  /// (`POST /api/go2rtc/webrtc?src=<streamName>`) and returns the SDP answer.
  Future<String> exchangeWebRtcOffer({
    required String streamName,
    required String offerSdp,
  });

  Future<void> setCameraFeature({
    required String cameraName,
    required FrigateCameraFeature feature,
    required bool enabled,
  });

  // Phase 3: Events, Review & Recording Timeline APIs
  Future<List<FrigateEventItem>> fetchEvents({
    String? camera,
    String? label,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? hasClip,
    bool? hasSnapshot,
    bool? isRetained,
    int limit = 50,
  });

  Future<FrigateEventItem?> fetchEventById(String eventId);

  Future<List<int>?> fetchEventThumbnail(String eventId);

  Future<List<int>?> fetchEventSnapshot(
    String eventId, {
    bool showBoundingBox = true,
  });

  Future<void> setEventRetain(String eventId, bool retain);

  Future<void> deleteEvent(String eventId);

  Future<List<FrigateReviewItem>> fetchReviews({
    String? camera,
    String? label,
    String? severity,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? reviewed,
    int limit = 50,
  });

  Future<void> markReviewsViewed(
    List<String> reviewIds, {
    bool reviewed = true,
  });

  Future<List<FrigateRecordingDaySummary>> fetchRecordingSummary(
    String cameraName,
  );

  Future<List<FrigateRecordingSegment>> fetchRecordingSegments(
    String cameraName, {
    required int afterEpochSeconds,
    required int beforeEpochSeconds,
  });

  // Phase 4: Config Studio & LAN Camera Provisioning APIs
  Future<String> fetchRawConfig();

  Future<Map<String, dynamic>> fetchParsedConfig();

  Future<FrigateConfigSaveResult> saveRawConfig(
    String yamlContent, {
    required bool restart,
  });

  Future<FrigateConfigSaveResult> patchConfigStructured(
    Map<String, dynamic> configData, {
    bool requiresRestart = true,
  });

  Future<void> restartFrigate();

  Future<FrigateFfprobeResult> probeRtspStream(String rtspUrl);

  Future<FrigateCameraPtzInfo> fetchCameraPtzInfo(String cameraName);

  Future<void> sendCameraPtzCommand({
    required String cameraName,
    required String command,
  });

  /// Downloads an authenticated binary asset (such as an event or recording
  /// `clip.mp4`) using the pinned TLS TOFU client with automatic 401 re-login.
  Future<List<int>> fetchAuthedBinaryUrl(String urlOrPath);

  void close();
}

/// HTTP/WebSocket client for modern Frigate NVR (0.14–0.17+):
/// - Pinned TLS TOFU certificate validation (native)
/// - Port 8971 `/api/login` JWT cookie & Bearer header auth with 401 re-login
/// - Camera runtime toggles via HTTP API with `/ws` topic fallback
class FrigateApiClient implements FrigateClient {
  FrigateApiClient({
    required this.profile,
    required this.baseUrl,
    required this.credentialStore,
    Dio? dio,
  }) : _capture = PendingCertificateCapture() {
    _dio = dio ??
        Dio(
          BaseOptions(
            baseUrl: ServerProfile.normalizeBaseUrl(baseUrl),
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 12),
            sendTimeout: const Duration(seconds: 8),
            validateStatus: (status) => status != null && status < 500,
          ),
        );

    if (dio == null) {
      configureTofuDioAdapter(
        dio: _dio,
        trustedSha256: profile.trustedCertSha256,
        capture: _capture,
      );
    }
  }

  final ServerProfile profile;
  final String baseUrl;
  final CredentialStore credentialStore;
  final PendingCertificateCapture _capture;
  late final Dio _dio;

  String? _cachedJwt;
  Future<String>? _inFlightLogin;

  Future<String?> _getToken() async {
    _cachedJwt ??= await credentialStore.readJwtToken(profile.id);
    return _cachedJwt;
  }

  Future<Map<String, dynamic>> _authHeaders() async {
    final token = await _getToken();
    if (token == null || token.isEmpty) return const {};
    return {
      'cookie': 'frigate_token=$token',
      'authorization': 'Bearer $token',
    };
  }

  /// Authenticates against `POST /api/login` and stores the `frigate_token` JWT.
  /// Concurrent 401 refreshes share a single in-flight login request.
  Future<String> login() {
    return _inFlightLogin ??= _performLogin().whenComplete(() {
      _inFlightLogin = null;
    });
  }

  Future<String> _performLogin() async {
    final username = profile.username.trim();
    final password = await credentialStore.readPassword(profile.id);
    if (username.isEmpty || password == null || password.isEmpty) {
      throw const FrigateAuthException(
        'Missing username or password for Frigate login.',
      );
    }

    _capture.clear();
    try {
      final response = await _dio.post<dynamic>(
        '/api/login',
        data: {'user': username, 'password': password},
        options: Options(contentType: Headers.jsonContentType),
      );

      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const FrigateAuthException('Invalid username or password.');
      }

      if (response.statusCode == null ||
          response.statusCode! < 200 ||
          response.statusCode! >= 300) {
        throw FrigateApiException(
          'Login failed with HTTP ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }

      final token = extractFrigateToken(response.headers, response.data);
      if (token == null || token.isEmpty) {
        throw const FrigateAuthException(
          'Login succeeded but no frigate_token cookie was returned.',
        );
      }

      _cachedJwt = token;
      await credentialStore.writeJwtToken(profile.id, token);
      return token;
    } on DioException catch (e) {
      _rethrowTofuIfCaptured(e);
      throw FrigateApiException(e.message ?? 'Network error during login');
    }
  }

  Future<Response<T>> _authedRequest<T>(
    Future<Response<T>> Function(Map<String, dynamic> headers) execute, {
    bool allowRelogin = true,
  }) async {
    _capture.clear();
    try {
      final headers = await _authHeaders();
      final response = await execute(headers);

      if (response.statusCode == 401 && allowRelogin) {
        await login();
        final refreshedHeaders = await _authHeaders();
        final retry = await execute(refreshedHeaders);
        if (retry.statusCode == 401) {
          throw const FrigateAuthException('Session rejected after re-login.');
        }
        return retry;
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const FrigateAuthException('Authentication required.');
      }

      return response;
    } on DioException catch (e) {
      _rethrowTofuIfCaptured(e);
      throw FrigateApiException(e.message ?? 'Network request failed');
    }
  }

  void _rethrowTofuIfCaptured(DioException error) {
    final cert = _capture.certificate;
    if (cert != null) {
      _capture.clear();
      throw UntrustedCertificateException(cert);
    }
    if (error.error is UntrustedCertificateException) {
      throw error.error! as UntrustedCertificateException;
    }
  }

  @override
  Future<String> getVersion() async {
    final response = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/version',
        options: Options(headers: headers, responseType: ResponseType.plain),
      ),
    );
    if (response.statusCode != 200) {
      throw FrigateApiException(
        'Failed to read /api/version',
        statusCode: response.statusCode,
      );
    }
    return response.data.toString().trim().replaceAll('"', '');
  }

  @override
  Future<FrigateSystemSnapshot> fetchSystemSnapshot() async {
    // Run /api/stats, /api/config, and /api/go2rtc/streams concurrently to cut
    // cold-start latency from 3 sequential roundtrips down to 1.
    final statsFuture = _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/stats',
        options: Options(headers: headers),
      ),
    );

    final configFuture = () async {
      try {
        final cfgResp = await _authedRequest<dynamic>(
          (headers) => _dio.get<dynamic>(
            '/api/config',
            options: Options(headers: headers),
          ),
        );
        if (cfgResp.statusCode == 200 && cfgResp.data is Map) {
          return (cfgResp.data as Map).map(
            (k, v) => MapEntry(k.toString(), v),
          );
        }
      } catch (_) {
        // Non-fatal: stats alone still renders detectors, storage & camera FPS.
      }
      return null;
    }();

    final go2rtcFuture = () async {
      try {
        final gResp = await _authedRequest<dynamic>(
          (headers) => _dio.get<dynamic>(
            '/api/go2rtc/streams',
            options: Options(headers: headers),
          ),
        );
        if (gResp.statusCode == 200 && gResp.data is Map) {
          return (gResp.data as Map).map(
            (k, v) => MapEntry(k.toString(), v),
          );
        }
      } catch (_) {
        // Non-fatal: codec detection falls back to H.264 default.
      }
      return null;
    }();

    final statsResp = await statsFuture;
    final configJson = await configFuture;
    final go2rtcStatusJson = await go2rtcFuture;

    if (statsResp.statusCode != 200 || statsResp.data is! Map) {
      throw FrigateApiException(
        'Failed to load /api/stats',
        statusCode: statsResp.statusCode,
      );
    }

    final statsMap = (statsResp.data as Map).map(
      (k, v) => MapEntry(k.toString(), v),
    );

    String? fallbackVersion;
    if (statsMap['service'] == null) {
      try {
        fallbackVersion = await getVersion();
      } catch (_) {}
    }

    return FrigateSystemSnapshot.fromApi(
      statsJson: statsMap,
      configJson: configJson,
      go2rtcStreamsStatusJson: go2rtcStatusJson,
      fallbackVersion: fallbackVersion,
    );
  }

  @override
  Future<List<int>?> fetchCameraSnapshot(
    String cameraName, {
    int height = 720,
    String? go2rtcStreamName,
    bool preferHdFrame = false,
  }) async {
    // On local Web preview, grab a crisp full-resolution frame directly from
    // Frigate's go2rtc RTSP restream via our local dev server `/__hd_frame`
    // (essential for H.265/HEVC main streams that browsers cannot WebRTC-decode).
    if (kIsWeb &&
        preferHdFrame &&
        go2rtcStreamName != null &&
        go2rtcStreamName.trim().isNotEmpty) {
      final host = Uri.tryParse(ServerProfile.normalizeBaseUrl(baseUrl))?.host;
      if (host != null && host.isNotEmpty) {
        final rawDio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 8),
            validateStatus: (_) => true,
          ),
        );
        try {
          final origin = Uri.base.origin;
          final url =
              '$origin/__hd_frame?host=${Uri.encodeQueryComponent(host)}&src=${Uri.encodeQueryComponent(go2rtcStreamName.trim())}';
          final hdResp = await rawDio.get<List<int>>(
            url,
            options: Options(responseType: ResponseType.bytes),
          );
          if (hdResp.statusCode == 200 &&
              hdResp.data != null &&
              hdResp.data!.length > 2048) {
            return hdResp.data;
          }
        } catch (_) {
          // Fall back to Frigate latest.jpg below.
        } finally {
          rawDio.close(force: true);
        }
      }
    }

    final encodedCam = Uri.encodeComponent(cameraName);
    final resp = await _authedRequest<List<int>>(
      (headers) => _dio.get<List<int>>(
        '/api/$encodedCam/latest.jpg',
        queryParameters: {'h': height, 'quality': 92},
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
        ),
      ),
    );
    if (resp.statusCode == 200 && resp.data != null && resp.data!.isNotEmpty) {
      return resp.data;
    }
    return null;
  }

  @override
  Future<String> exchangeWebRtcOffer({
    required String streamName,
    required String offerSdp,
  }) async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.post<dynamic>(
        '/api/go2rtc/webrtc',
        queryParameters: {'src': streamName},
        data: offerSdp,
        options: Options(
          headers: {
            ...headers,
            'content-type': 'application/sdp',
          },
          responseType: ResponseType.plain,
        ),
      ),
    );

    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw FrigateApiException(
        'WebRTC offer rejected (HTTP ${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }

    final raw = resp.data?.toString().trim() ?? '';
    if (raw.isEmpty) {
      throw const FrigateApiException('Empty SDP answer from go2rtc');
    }
    return raw;
  }

  @override
  Future<void> setCameraFeature({
    required String cameraName,
    required FrigateCameraFeature feature,
    required bool enabled,
  }) async {
    final stateValue = enabled ? 'ON' : 'OFF';
    final encodedCam = Uri.encodeComponent(cameraName);

    // Strategy 1: Modern Frigate HTTP PUT /api/camera/<name>/set/<feature>
    final putResp = await _authedRequest<dynamic>(
      (headers) => _dio.put<dynamic>(
        '/api/camera/$encodedCam/set/${feature.apiName}',
        data: {'value': stateValue},
        options: Options(
          headers: headers,
          contentType: Headers.jsonContentType,
        ),
      ),
    );
    if (putResp.statusCode != null &&
        putResp.statusCode! >= 200 &&
        putResp.statusCode! < 300) {
      return;
    }

    // Strategy 2: Legacy/alternate POST /api/<name>/<feature>/set/<ON|OFF>
    final postResp = await _authedRequest<dynamic>(
      (headers) => _dio.post<dynamic>(
        '/api/$encodedCam/${feature.apiName}/set/$stateValue',
        options: Options(headers: headers),
      ),
    );
    if (postResp.statusCode != null &&
        postResp.statusCode! >= 200 &&
        postResp.statusCode! < 300) {
      return;
    }

    // Strategy 3: Frigate WebSocket /ws topic publish (used by official UI)
    final token = await _getToken();
    await publishFrigateWsToggle(
      baseUrl: baseUrl,
      trustedSha256: profile.trustedCertSha256,
      token: token,
      topic: '$cameraName/${feature.apiName}/set',
      payload: stateValue,
    );
  }

  @override
  Future<List<FrigateEventItem>> fetchEvents({
    String? camera,
    String? label,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? hasClip,
    bool? hasSnapshot,
    bool? isRetained,
    int limit = 50,
  }) async {
    final query = <String, dynamic>{
      'limit': limit,
      'include_thumbnails': 0,
    };
    if (camera != null && camera.isNotEmpty) query['cameras'] = camera;
    if (label != null && label.isNotEmpty) query['labels'] = label;
    if (afterEpochSeconds != null) query['after'] = afterEpochSeconds;
    if (beforeEpochSeconds != null) query['before'] = beforeEpochSeconds;
    if (hasClip == true) query['has_clip'] = 1;
    if (hasSnapshot == true) query['has_snapshot'] = 1;
    if (isRetained == true) query['is_retained'] = 1;

    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/events',
        queryParameters: query,
        options: Options(headers: headers),
      ),
    );

    if (resp.statusCode != 200) {
      throw FrigateApiException(
        'Failed to fetch /api/events',
        statusCode: resp.statusCode,
      );
    }

    if (resp.data is! List) return const [];
    return (resp.data as List)
        .whereType<Map>()
        .map(
          (m) => FrigateEventItem.fromJson(
            m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  @override
  Future<FrigateEventItem?> fetchEventById(String eventId) async {
    final encoded = Uri.encodeComponent(eventId);
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/events/$encoded',
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode == 404) return null;
    if (resp.statusCode != 200 || resp.data is! Map) {
      throw FrigateApiException(
        'Failed to fetch event $eventId',
        statusCode: resp.statusCode,
      );
    }
    return FrigateEventItem.fromJson(
      (resp.data as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
  }

  @override
  Future<List<int>?> fetchEventThumbnail(String eventId) async {
    final encoded = Uri.encodeComponent(eventId);
    final resp = await _authedRequest<List<int>>(
      (headers) => _dio.get<List<int>>(
        '/api/events/$encoded/thumbnail.jpg',
        options: Options(headers: headers, responseType: ResponseType.bytes),
      ),
    );
    if (resp.statusCode == 200 && resp.data != null && resp.data!.isNotEmpty) {
      return resp.data;
    }
    return null;
  }

  @override
  Future<List<int>?> fetchEventSnapshot(
    String eventId, {
    bool showBoundingBox = true,
  }) async {
    final encoded = Uri.encodeComponent(eventId);
    final resp = await _authedRequest<List<int>>(
      (headers) => _dio.get<List<int>>(
        '/api/events/$encoded/snapshot.jpg',
        queryParameters: {
          'bbox': showBoundingBox ? 1 : 0,
          'timestamp': 1,
        },
        options: Options(headers: headers, responseType: ResponseType.bytes),
      ),
    );
    if (resp.statusCode == 200 && resp.data != null && resp.data!.isNotEmpty) {
      return resp.data;
    }
    return fetchEventThumbnail(eventId);
  }

  @override
  Future<void> setEventRetain(String eventId, bool retain) async {
    final encoded = Uri.encodeComponent(eventId);
    final resp = await _authedRequest<dynamic>(
      (headers) => retain
          ? _dio.post<dynamic>(
              '/api/events/$encoded/retain',
              options: Options(headers: headers),
            )
          : _dio.delete<dynamic>(
              '/api/events/$encoded/retain',
              options: Options(headers: headers),
            ),
    );
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw FrigateApiException(
        'Failed to update event retain status',
        statusCode: resp.statusCode,
      );
    }
  }

  @override
  Future<void> deleteEvent(String eventId) async {
    final encoded = Uri.encodeComponent(eventId);
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.delete<dynamic>(
        '/api/events/$encoded',
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw FrigateApiException(
        'Failed to delete event $eventId',
        statusCode: resp.statusCode,
      );
    }
  }

  @override
  Future<List<FrigateReviewItem>> fetchReviews({
    String? camera,
    String? label,
    String? severity,
    num? afterEpochSeconds,
    num? beforeEpochSeconds,
    bool? reviewed,
    int limit = 50,
  }) async {
    final query = <String, dynamic>{'limit': limit};
    if (camera != null && camera.isNotEmpty) query['cameras'] = camera;
    if (label != null && label.isNotEmpty) query['labels'] = label;
    if (severity != null && severity.isNotEmpty) query['severity'] = severity;
    if (afterEpochSeconds != null) query['after'] = afterEpochSeconds;
    if (beforeEpochSeconds != null) query['before'] = beforeEpochSeconds;
    if (reviewed != null) query['reviewed'] = reviewed ? 1 : 0;

    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/review',
        queryParameters: query,
        options: Options(headers: headers),
      ),
    );

    if (resp.statusCode == 404) {
      // Older Frigate (<0.14) without Review API
      return const [];
    }
    if (resp.statusCode != 200) {
      throw FrigateApiException(
        'Failed to fetch /api/review',
        statusCode: resp.statusCode,
      );
    }
    if (resp.data is! List) return const [];
    return (resp.data as List)
        .whereType<Map>()
        .map(
          (m) => FrigateReviewItem.fromJson(
            m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((r) => r.id.isNotEmpty)
        .toList();
  }

  @override
  Future<void> markReviewsViewed(
    List<String> reviewIds, {
    bool reviewed = true,
  }) async {
    if (reviewIds.isEmpty) return;
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.post<dynamic>(
        '/api/reviews/viewed',
        data: {'ids': reviewIds, 'reviewed': reviewed},
        options: Options(
          headers: headers,
          contentType: Headers.jsonContentType,
        ),
      ),
    );
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw FrigateApiException(
        'Failed to update review state',
        statusCode: resp.statusCode,
      );
    }
  }

  @override
  Future<List<FrigateRecordingDaySummary>> fetchRecordingSummary(
    String cameraName,
  ) async {
    final encodedCam = Uri.encodeComponent(cameraName);
    final tz = resolveFrigateTimezoneName();
    final query = <String, dynamic>{
      'timezone': ?tz,
    };

    // Frigate 0.16+ uses plural `/recordings/summary`; fall back to legacy
    // singular `/recording/summary` on older Frigate servers if 404.
    var resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/$encodedCam/recordings/summary',
        queryParameters: query.isEmpty ? null : query,
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode == 404) {
      resp = await _authedRequest<dynamic>(
        (headers) => _dio.get<dynamic>(
          '/api/$encodedCam/recording/summary',
          queryParameters: query.isEmpty ? null : query,
          options: Options(headers: headers),
        ),
      );
    }
    if (resp.statusCode != 200) {
      throw FrigateApiException(
        'Failed to fetch recording summary for $cameraName',
        statusCode: resp.statusCode,
      );
    }
    if (resp.data is! List) return const [];
    return (resp.data as List)
        .whereType<Map>()
        .map(
          (m) => FrigateRecordingDaySummary.fromJson(
            m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((d) => d.day.isNotEmpty)
        .toList();
  }

  @override
  Future<List<FrigateRecordingSegment>> fetchRecordingSegments(
    String cameraName, {
    required int afterEpochSeconds,
    required int beforeEpochSeconds,
  }) async {
    final encodedCam = Uri.encodeComponent(cameraName);
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/$encodedCam/recordings',
        queryParameters: {
          'after': afterEpochSeconds,
          'before': beforeEpochSeconds,
        },
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode != 200) {
      throw FrigateApiException(
        'Failed to fetch recordings for $cameraName',
        statusCode: resp.statusCode,
      );
    }
    if (resp.data is! List) return const [];
    return (resp.data as List)
        .whereType<Map>()
        .map(
          (m) => FrigateRecordingSegment.fromJson(
            m.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  @override
  Future<String> fetchRawConfig() async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/config/raw',
        options: Options(headers: headers, responseType: ResponseType.plain),
      ),
    );
    if (resp.statusCode != 200) {
      throw FrigateApiException(
        'Failed to load /api/config/raw (admin role required)',
        statusCode: resp.statusCode,
      );
    }
    return resp.data?.toString() ?? '';
  }

  @override
  Future<Map<String, dynamic>> fetchParsedConfig() async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/config',
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode != 200 || resp.data is! Map) {
      throw FrigateApiException(
        'Failed to load /api/config',
        statusCode: resp.statusCode,
      );
    }
    return (resp.data as Map).map((k, v) => MapEntry(k.toString(), v));
  }

  @override
  Future<FrigateConfigSaveResult> saveRawConfig(
    String yamlContent, {
    required bool restart,
  }) async {
    final option = restart ? 'restart' : 'saveonly';
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.post<dynamic>(
        '/api/config/save',
        queryParameters: {'save_option': option},
        data: yamlContent,
        options: Options(
          headers: {
            ...headers,
            'content-type': 'text/plain; charset=utf-8',
          },
        ),
      ),
    );

    final body = resp.data;
    final ok = resp.statusCode != null &&
        resp.statusCode! >= 200 &&
        resp.statusCode! < 300;
    if (body is Map) {
      final msg = body['message']?.toString() ??
          (ok ? 'Saved successfully' : 'Validation failed');
      final success = body['success'] == true || (ok && body['success'] != false);
      return FrigateConfigSaveResult(success: success, message: msg);
    }
    return FrigateConfigSaveResult(
      success: ok,
      message: body?.toString() ?? 'HTTP ${resp.statusCode}',
    );
  }

  @override
  Future<FrigateConfigSaveResult> patchConfigStructured(
    Map<String, dynamic> configData, {
    bool requiresRestart = true,
  }) async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.put<dynamic>(
        '/api/config/set',
        data: {
          'requires_restart': requiresRestart ? 1 : 0,
          'config_data': configData,
        },
        options: Options(
          headers: headers,
          contentType: Headers.jsonContentType,
        ),
      ),
    );

    final body = resp.data;
    final ok = resp.statusCode != null &&
        resp.statusCode! >= 200 &&
        resp.statusCode! < 300;
    if (body is Map) {
      final msg = body['message']?.toString() ??
          (ok ? 'Config updated' : 'Failed to update config');
      final success = body['success'] == true || (ok && body['success'] != false);
      return FrigateConfigSaveResult(success: success, message: msg);
    }
    return FrigateConfigSaveResult(
      success: ok,
      message: body?.toString() ?? 'HTTP ${resp.statusCode}',
    );
  }

  @override
  Future<void> restartFrigate() async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.post<dynamic>(
        '/api/restart',
        options: Options(headers: headers),
      ),
    );
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300) {
      throw FrigateApiException(
        'Failed to restart Frigate',
        statusCode: resp.statusCode,
      );
    }
  }

  @override
  Future<FrigateFfprobeResult> probeRtspStream(String rtspUrl) async {
    final resp = await _authedRequest<dynamic>(
      (headers) => _dio.get<dynamic>(
        '/api/ffprobe',
        queryParameters: {'paths': rtspUrl.trim()},
        options: Options(
          headers: headers,
          receiveTimeout: const Duration(seconds: 15),
        ),
      ),
    );
    if (resp.statusCode != 200) {
      return FrigateFfprobeResult(
        reachable: false,
        errorMessage: 'ffprobe HTTP ${resp.statusCode}',
      );
    }
    return FrigateFfprobeResult.fromApiResponse(resp.data);
  }

  @override
  Future<FrigateCameraPtzInfo> fetchCameraPtzInfo(String cameraName) async {
    final encodedCam = Uri.encodeComponent(cameraName);
    try {
      final resp = await _authedRequest<dynamic>(
        (headers) => _dio.get<dynamic>(
          '/api/$encodedCam/ptz/info',
          options: Options(headers: headers),
        ),
      );
      if (resp.statusCode == 200 && resp.data is Map) {
        return FrigateCameraPtzInfo.fromJson(
          cameraName,
          (resp.data as Map).map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {
      // Camera without ONVIF/PTZ configured returns empty capabilities
    }
    return FrigateCameraPtzInfo(cameraName: cameraName);
  }

  @override
  Future<void> sendCameraPtzCommand({
    required String cameraName,
    required String command,
  }) async {
    final token = await _getToken();
    await publishFrigateWsToggle(
      baseUrl: baseUrl,
      trustedSha256: profile.trustedCertSha256,
      token: token,
      topic: '$cameraName/ptz',
      payload: command,
    );
  }

  @override
  Future<List<int>> fetchAuthedBinaryUrl(String urlOrPath) async {
    final resp = await _authedRequest<List<int>>(
      (headers) => _dio.get<List<int>>(
        urlOrPath,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 25),
        ),
      ),
    );
    if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
      throw FrigateApiException(
        'Failed to download media clip (HTTP ${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    return resp.data!;
  }

  /// Sends a lightweight authenticated `HEAD` request to trigger server-side
  /// clip pre-warming without downloading the video body.
  ///
  /// Returns the HTTP status code when the server replied, or `null` on
  /// network/timeout errors.
  Future<int?> prewarmMediaUrl(String urlOrPath) async {
    try {
      final resp = await _authedRequest<void>(
        (headers) => _dio.head<void>(
          urlOrPath,
          options: Options(
            headers: headers,
            receiveTimeout: const Duration(seconds: 5),
            sendTimeout: const Duration(seconds: 5),
          ),
        ),
        allowRelogin: false,
      );
      return resp.statusCode;
    } on FrigateApiException catch (e) {
      return e.statusCode;
    } catch (_) {
      // Strictly best-effort background pre-warm.
      return null;
    }
  }

  @override
  void close() {
    _dio.close(force: true);
  }
}

/// Extracts `frigate_token` from `Set-Cookie` headers, `X-Aguet-Set-Cookie`
/// (Web dev preview proxy), or JSON body fallback.
String? extractFrigateToken(Headers headers, dynamic body) {
  final setCookies = <String>[
    ...(headers['set-cookie'] ?? const <String>[]),
    ...(headers['x-aguet-set-cookie'] ?? const <String>[]),
  ];
  for (final raw in setCookies) {
    final match = RegExp(r'frigate_token=([^;,\s]+)').firstMatch(raw);
    if (match != null) {
      return match.group(1);
    }
  }

  if (body is Map) {
    final token = body['token'] ?? body['access_token'];
    if (token is String && token.isNotEmpty) {
      return token;
    }
  }
  return null;
}
