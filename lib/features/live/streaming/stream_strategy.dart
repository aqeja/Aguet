import '../../../core/models/connection_state.dart';
import '../../../core/models/server_profile.dart';

enum LiveStreamMode { auto, webRtc, mse, rtsp, snapshot }

enum ActiveStreamTransport { webRtc, mse, rtsp, snapshot }

/// Builds the ordered fallback ladder of streaming transports for a camera.
List<ActiveStreamTransport> buildStreamFallbackLadder({
  required LiveStreamMode preferred,
  required ActiveRouteMode routeMode,
  required bool isWeb,
  required bool hasRtspFallback,
  bool isHevc = false,
}) {
  if (isWeb) {
    // Web browsers generally cannot decode raw H.265/HEVC over WebRTC, but
    // modern Chrome/Safari decode H.265 smoothly via fragmented MP4 (MSE)
    // inside `<video>`, falling back to HD frames only if decoding fails.
    if (preferred == LiveStreamMode.snapshot) {
      return const [ActiveStreamTransport.snapshot];
    }
    if (isHevc || preferred == LiveStreamMode.mse) {
      return const [
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ];
    }
    return const [
      ActiveStreamTransport.webRtc,
      ActiveStreamTransport.mse,
      ActiveStreamTransport.snapshot,
    ];
  }

  // On WAN (e.g. FRP / HTTPS reverse proxy), raw RTSP (private camera IP or
  // unexposed port 8554) is unreachable and only adds a 10–12s timeout before
  // masking the real failure reason. Only include RTSP in automatic fallback
  // ladders on LAN (while still honoring explicit `LiveStreamMode.rtsp`).
  final allowAutoRtsp = hasRtspFallback && routeMode == ActiveRouteMode.lan;

  // On native Android, hardware-accelerated libmpv RTSP/MSE handles H.265
  // seamlessly whereas WebRTC cannot decode raw H.265 tracks.
  if (preferred == LiveStreamMode.auto && isHevc) {
    return [
      if (allowAutoRtsp) ActiveStreamTransport.rtsp,
      ActiveStreamTransport.mse,
      ActiveStreamTransport.snapshot,
    ];
  }

  return switch (preferred) {
    LiveStreamMode.auto => routeMode == ActiveRouteMode.lan
        ? [
            ActiveStreamTransport.webRtc,
            if (allowAutoRtsp) ActiveStreamTransport.rtsp,
            ActiveStreamTransport.mse,
            ActiveStreamTransport.snapshot,
          ]
        : [
            ActiveStreamTransport.mse,
            ActiveStreamTransport.webRtc,
            ActiveStreamTransport.snapshot,
          ],
    LiveStreamMode.webRtc => [
        ActiveStreamTransport.webRtc,
        if (allowAutoRtsp) ActiveStreamTransport.rtsp,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ],
    LiveStreamMode.mse => [
        ActiveStreamTransport.mse,
        if (allowAutoRtsp) ActiveStreamTransport.rtsp,
        ActiveStreamTransport.snapshot,
      ],
    LiveStreamMode.rtsp => [
        if (hasRtspFallback) ActiveStreamTransport.rtsp,
        ActiveStreamTransport.mse,
        ActiveStreamTransport.snapshot,
      ],
    LiveStreamMode.snapshot => const [ActiveStreamTransport.snapshot],
  };
}

/// Builds Frigate's go2rtc WebRTC WebSocket signaling URL (`/live/webrtc/api/ws`).
String buildGo2RtcWebRtcWsUrl(String baseUrl, String streamName) {
  final uri = Uri.parse(ServerProfile.normalizeBaseUrl(baseUrl));
  final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
  final cleanPath = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  return uri
      .replace(
        scheme: wsScheme,
        path: '$cleanPath/live/webrtc/api/ws',
        queryParameters: {'src': streamName},
      )
      .toString();
}

/// Builds Frigate's official go2rtc MSE WebSocket URL (`/live/mse/api/ws`).
/// Works across Frigate 0.14–0.18+ (unlike `/api/go2rtc/api/stream.mp4`, which
/// was removed in Frigate 0.18) and bypasses HTTP reverse-proxy buffering.
String buildGo2RtcMseWsUrl(String baseUrl, String streamName) {
  final uri = Uri.parse(ServerProfile.normalizeBaseUrl(baseUrl));
  final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
  final cleanPath = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  return uri
      .replace(
        scheme: wsScheme,
        path: '$cleanPath/live/mse/api/ws',
        queryParameters: {'src': streamName},
      )
      .toString();
}

/// Builds Frigate's legacy go2rtc fragmented-MP4 HTTP URL (Frigate <=0.17).
String buildGo2RtcMseMp4Url(String baseUrl, String streamName) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final encoded = Uri.encodeQueryComponent(streamName);
  return '$clean/api/go2rtc/api/stream.mp4?src=$encoded';
}

/// Resolves an RTSP fallback URL if usable (ignoring unresolved Frigate `{ENV}` templates).
String? buildRtspFallbackUrl({
  required String baseUrl,
  required String streamName,
  String? directRtspUrl,
}) {
  if (directRtspUrl != null &&
      directRtspUrl.trim().isNotEmpty &&
      !directRtspUrl.contains('{')) {
    return directRtspUrl.trim();
  }
  final uri = Uri.tryParse(ServerProfile.normalizeBaseUrl(baseUrl));
  if (uri == null || uri.host.isEmpty) return null;
  final encoded = Uri.encodeComponent(streamName);
  return 'rtsp://${uri.host}:8554/$encoded';
}
