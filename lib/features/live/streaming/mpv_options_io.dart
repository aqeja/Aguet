import 'package:media_kit/media_kit.dart';

Future<void> _safeSetProperty(
  NativePlayer platform,
  String property,
  String value,
) async {
  try {
    await platform.setProperty(property, value);
  } catch (_) {
    // Ignore unsupported mpv properties on specific libmpv builds instead of
    // aborting stream initialization.
  }
}

/// Configures low-latency RTSP/HTTPS live playback options on Android/native
/// `libmpv` AFTER `VideoController` has initialized `vo` / `hwdec`.
Future<void> applyLowLatencyMpvOptions(
  Player player, {
  required bool allowPinnedSelfSignedTls,
  bool isWan = false,
}) async {
  final platform = player.platform;
  if (platform is NativePlayer) {
    // Keep a small demuxer buffer so high-bitrate H.265/HEVC streams lock
    // cleanly onto the next IDR keyframe without stalling. On WAN (FRP /
    // cellular), give slightly more jitter headroom and a longer timeout.
    await _safeSetProperty(platform, 'rtsp-transport', 'tcp');
    await _safeSetProperty(platform, 'cache', 'yes');
    await _safeSetProperty(platform, 'cache-secs', isWan ? '3' : '1');
    await _safeSetProperty(
      platform,
      'demuxer-readahead-secs',
      isWan ? '1.5' : '0.5',
    );
    await _safeSetProperty(platform, 'network-timeout', isWan ? '18' : '10');
    if (allowPinnedSelfSignedTls) {
      await _safeSetProperty(platform, 'tls-verify', 'no');
      await _safeSetProperty(platform, 'demuxer-lavf-o', 'tls_verify=0');
    }
  }
}

/// VOD clip playback options for local/proxied clips (enables MediaCodec
/// hardware decode without disabling buffering/seeking, with a bounded
/// network timeout so stalled WAN requests fail over cleanly).
Future<void> applyClipMpvOptions(Player player) async {
  final platform = player.platform;
  if (platform is NativePlayer) {
    await _safeSetProperty(platform, 'hwdec', 'auto-safe');
    await _safeSetProperty(platform, 'network-timeout', '25');
  }
}
