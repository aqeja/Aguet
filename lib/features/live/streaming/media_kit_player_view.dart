import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'mpv_options.dart';
import 'mse_ws_bridge.dart';

/// Attaches Frigate JWT auth headers ONLY for HTTP(S) streams (e.g. go2rtc MSE
/// `stream.mp4`). Never attaches HTTP headers to `rtsp://` URLs where
/// `http-header-fields` is irrelevant and can disrupt RTSP setup.
Map<String, String>? buildMediaKitHttpHeaders(
  String streamUrl,
  String? jwtToken,
) {
  final token = jwtToken?.trim();
  if (token == null || token.isEmpty) return null;
  final lower = streamUrl.trim().toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return null;
  }
  return <String, String>{
    'Cookie': 'frigate_token=$token',
    'Authorization': 'Bearer $token',
  };
}

/// Classifies whether an error emitted on `media_kit`'s `player.stream.error`
/// is truly fatal (cannot open/connect) vs a benign non-fatal libmpv/FFmpeg
/// decoder startup notice (e.g. HEVC waiting for its first IDR keyframe,
/// partial initial AAC frame, or MediaCodec fallback).
bool isFatalMediaKitError(String error) {
  final lower = error.toLowerCase();
  const nonFatalPatterns = [
    'could not find ref',
    'non-existing pps',
    'non-existing sps',
    'pps id out of range',
    'missing picture',
    'concealing',
    'poc',
    'hwdec',
    'mediacodec',
    'audio',
    'decode_slice_header',
    'no frame',
    'error setting option',
  ];
  for (final pattern in nonFatalPatterns) {
    if (lower.contains(pattern)) return false;
  }

  const fatalPatterns = [
    'failed to open',
    'error loading file',
    'protocol not found',
    'connection refused',
    'connection timed out',
    'connection reset',
    'server returned 4',
    'server returned 5',
    'no route to host',
    'network is unreachable',
    'failed to recognize file format',
    'cannot open',
    'no such file',
    'tls',
    'ssl',
    'certificate',
    '401 unauthorized',
    '403 forbidden',
    '404 not found',
  ];
  for (final pattern in fatalPatterns) {
    if (lower.contains(pattern)) return true;
  }
  return false;
}

/// Pure gate preventing Android `media_kit` from dismissing the snapshot cover
/// into a black screen.
///
/// On Android, `media_kit_video`'s `AndroidVideoController` completes
/// `waitUntilFirstFrameRendered` immediately inside `videoParams` right after
/// resizing an empty black `SurfaceTexture` — often 0.5–2s before `libmpv` and
/// MediaCodec actually decode the first IDR keyframe.
///
/// This gate waits until:
/// 1. Video dimensions are known (`width > 0` / `videoParams` / `rect`),
/// 2. The player is NOT stalled in `buffering`, AND
/// 3. Playback `position` genuinely advances past its initial stream PTS by at
///    least [minAdvance] (or 2+ advancing ticks), proving `vo_gpu` has clocked
///    out real decoded frames.
class MediaKitFirstFrameGate {
  MediaKitFirstFrameGate({
    this.minAdvance = const Duration(milliseconds: 80),
  });

  final Duration minAdvance;

  bool _hasVideoDimensions = false;
  bool _isBuffering = false;
  Duration? _baselinePosition;
  Duration? _lastPosition;
  int _advancingTicks = 0;
  bool _ready = false;

  bool get isReady => _ready;
  bool get hasVideoDimensions => _hasVideoDimensions;
  bool get isBuffering => _isBuffering;
  bool get canArmSafetyFallback =>
      !_ready && _hasVideoDimensions && !_isBuffering;

  void reset() {
    _hasVideoDimensions = false;
    _isBuffering = false;
    _baselinePosition = null;
    _lastPosition = null;
    _advancingTicks = 0;
    _ready = false;
  }

  /// Records that the demuxer/surface reported valid non-zero dimensions.
  /// Intentionally does NOT mark ready on its own because the SurfaceTexture is
  /// still black until decoded frames begin advancing.
  bool onVideoDimensions(int width, int height) {
    if (_ready) return false;
    if (width > 0 && height > 0) {
      _hasVideoDimensions = true;
    }
    return false;
  }

  bool onBufferingChanged(bool buffering) {
    if (_ready) return false;
    _isBuffering = buffering;
    if (!buffering && _hasVideoDimensions && _hasSufficientAdvance()) {
      _ready = true;
      return true;
    }
    return false;
  }

  bool onPositionChanged(Duration position) {
    if (_ready || !_hasVideoDimensions) return false;
    if (position < Duration.zero) return false;

    if (_baselinePosition == null) {
      _baselinePosition = position;
      _lastPosition = position;
      return false;
    }

    // Handle live stream PTS wrap/reset cleanly by resetting the baseline.
    if (position < _baselinePosition!) {
      _baselinePosition = position;
      _lastPosition = position;
      _advancingTicks = 0;
      return false;
    }

    if (_lastPosition != null && position > _lastPosition!) {
      _advancingTicks++;
    }
    _lastPosition = position;

    if (!_isBuffering && _hasSufficientAdvance()) {
      _ready = true;
      return true;
    }
    return false;
  }

  /// Safety valve for ultra-low-FPS cameras (e.g. 1 fps) or streams without
  /// monotonic PTS once dimensions are known and buffering has ended.
  bool onSafetyTimeout() {
    if (!canArmSafetyFallback) return false;
    _ready = true;
    return true;
  }

  bool _hasSufficientAdvance() {
    final base = _baselinePosition;
    final last = _lastPosition;
    if (base == null || last == null) return false;
    return (last - base) >= minAdvance || _advancingTicks >= 2;
  }
}

/// Plays Frigate go2rtc RTSP or MSE (WebSocket fMP4 via local loopback bridge)
/// streams via native `libmpv` (`media_kit`) with MediaCodec hardware decoding.
class MediaKitStreamView extends StatefulWidget {
  const MediaKitStreamView({
    super.key,
    required this.streamUrl,
    this.mseWsUrl,
    this.trustedSha256,
    required this.jwtToken,
    required this.allowPinnedSelfSignedTls,
    this.isWan = false,
    required this.muted,
    this.fit = BoxFit.contain,
    this.onRefreshJwtToken,
    required this.onReady,
    required this.onFailed,
  });

  final String streamUrl;

  /// When provided, opens Frigate's `/live/mse/api/ws` via [Go2RtcMseWsBridge]
  /// instead of pulling `streamUrl` directly over HTTP.
  final String? mseWsUrl;
  final String? trustedSha256;
  final String? jwtToken;
  final bool allowPinnedSelfSignedTls;
  final bool isWan;
  final bool muted;
  final BoxFit fit;
  final Future<String?> Function()? onRefreshJwtToken;
  final VoidCallback onReady;
  final ValueChanged<String> onFailed;

  @override
  State<MediaKitStreamView> createState() => _MediaKitStreamViewState();
}

class _MediaKitStreamViewState extends State<MediaKitStreamView> {
  Player? _player;
  VideoController? _controller;
  Go2RtcMseWsBridge? _bridge;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<int?>? _widthSub;
  StreamSubscription<VideoParams>? _videoParamsSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _bufferingSub;
  Timer? _startupTimer;
  Timer? _fallbackReadyTimer;
  Timer? _reconnectTimer;
  final MediaKitFirstFrameGate _firstFrameGate = MediaKitFirstFrameGate();
  String? _lastError;
  int _openEpoch = 0;
  int _reconnectAttempts = 0;
  bool _ready = false;
  bool _readyScheduled = false;
  bool _failed = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  @override
  void didUpdateWidget(covariant MediaKitStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.muted != widget.muted) {
      _player?.setVolume(widget.muted ? 0 : 100);
    }
    if (oldWidget.streamUrl != widget.streamUrl ||
        oldWidget.mseWsUrl != widget.mseWsUrl ||
        oldWidget.isWan != widget.isWan) {
      _reconnectAttempts = 0;
      _openStream();
    }
  }

  void _syncFallbackReadyTimer(int epoch) {
    if (_ready || _readyScheduled || _failed || _disposed) {
      _fallbackReadyTimer?.cancel();
      _fallbackReadyTimer = null;
      return;
    }
    if (_firstFrameGate.canArmSafetyFallback) {
      _fallbackReadyTimer ??= Timer(
        widget.isWan
            ? const Duration(milliseconds: 1200)
            : const Duration(milliseconds: 900),
        () {
          if (_disposed || _failed || epoch != _openEpoch) return;
          if (_firstFrameGate.onSafetyTimeout()) {
            _scheduleReadyAfterPaint(epoch);
          }
        },
      );
    } else {
      _fallbackReadyTimer?.cancel();
      _fallbackReadyTimer = null;
    }
  }

  void _scheduleReadyAfterPaint(int epoch) {
    if (_ready || _readyScheduled || _failed || _disposed) return;
    _readyScheduled = true;
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    // Wait two vsync frames so Android's GPU TextureLayer definitely composites
    // the freshly decoded frame before the snapshot cover begins fading out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || _failed || epoch != _openEpoch) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || _failed || epoch != _openEpoch) return;
        _markReady();
      });
    });
  }

  void _markReady() {
    if (_ready || _failed || _disposed) return;
    _ready = true;
    _readyScheduled = false;
    _reconnectAttempts = 0;
    _startupTimer?.cancel();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    if (mounted) setState(() {});
    widget.onReady();
  }

  Future<void> _initPlayer() async {
    try {
      final player = Player(
        configuration: const PlayerConfiguration(
          bufferSize: 6 * 1024 * 1024,
        ),
      );
      _player = player;

      // Create VideoController BEFORE setting live demuxer options so
      // AndroidVideoController initializes `vo=gpu` + `hwdec=auto-safe`
      // cleanly without being clobbered or racing property setup.
      final controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          hwdec: 'auto-safe',
        ),
      );
      _controller = controller;

      // Wait until the underlying AndroidVideoController is ready before
      // applying demuxer/RTSP options and opening the stream.
      await controller.platform.future;
      if (_disposed) return;

      await applyLowLatencyMpvOptions(
        player,
        allowPinnedSelfSignedTls: widget.allowPinnedSelfSignedTls,
        isWan: widget.isWan,
      );
      if (_disposed) return;

      await player.setVolume(widget.muted ? 0 : 100);
      if (_disposed) return;

      // Note: On Android, `controller.waitUntilFirstFrameRendered`, `width`,
      // and `videoParams` fire immediately when `SetSurfaceSize` allocates an
      // empty black SurfaceTexture — BEFORE the first IDR frame is decoded.
      // Feed them into `_firstFrameGate` and wait for real position progress!
      unawaited(
        controller.waitUntilFirstFrameRendered.then((_) {
          if (_disposed) return;
          final w = player.state.width ??
              controller.rect.value?.width.toInt() ??
              1;
          final h = player.state.height ??
              controller.rect.value?.height.toInt() ??
              1;
          _firstFrameGate.onVideoDimensions(w, h);
          _syncFallbackReadyTimer(_openEpoch);
        }),
      );

      _widthSub = player.stream.width.listen((w) {
        if ((w ?? 0) > 0 && !_disposed) {
          final h = player.state.height ?? 1;
          _firstFrameGate.onVideoDimensions(w!, h > 0 ? h : 1);
          _syncFallbackReadyTimer(_openEpoch);
        }
      });

      _videoParamsSub = player.stream.videoParams.listen((params) {
        final w = params.dw ?? params.w ?? 0;
        final h = params.dh ?? params.h ?? 0;
        if (w > 0 && h > 0 && !_disposed) {
          _firstFrameGate.onVideoDimensions(w, h);
          _syncFallbackReadyTimer(_openEpoch);
        }
      });

      _bufferingSub = player.stream.buffering.listen((buffering) {
        if (_disposed) return;
        if (_firstFrameGate.onBufferingChanged(buffering)) {
          _scheduleReadyAfterPaint(_openEpoch);
        } else {
          _syncFallbackReadyTimer(_openEpoch);
        }
      });

      _positionSub = player.stream.position.listen((position) {
        if (_disposed) return;
        if (_firstFrameGate.onPositionChanged(position)) {
          _scheduleReadyAfterPaint(_openEpoch);
        }
      });

      _errorSub = player.stream.error.listen((err) {
        final trimmed = err.trim();
        if (trimmed.isEmpty || _disposed) return;
        _lastError = trimmed;
        debugPrint(
          '[Aguet libmpv] ${widget.mseWsUrl ?? widget.streamUrl}: $trimmed',
        );
        // Only abort immediately on truly fatal open/transport errors.
        // Benign HEVC non-IDR startup warnings or AAC notices are ignored so
        // libmpv smoothly locks onto the next IDR keyframe.
        if (!_ready && isFatalMediaKitError(trimmed)) {
          _fail('libmpv: $trimmed');
        }
      });

      if (mounted) setState(() {});
      await _openStream();
    } catch (e) {
      _fail('media_kit init failed: $e');
    }
  }

  Future<void> _closeBridge() async {
    final prev = _bridge;
    _bridge = null;
    if (prev != null) {
      try {
        await prev.close();
      } catch (_) {}
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _failed) return;
    if (_reconnectAttempts >= 3) {
      _fail('MSE stream disconnected');
      return;
    }
    _reconnectAttempts++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!_disposed && !_failed) {
        unawaited(_openStream());
      }
    });
  }

  Future<void> _openStream() async {
    final player = _player;
    if (player == null || _disposed) return;

    final epoch = ++_openEpoch;
    _ready = false;
    _readyScheduled = false;
    _failed = false;
    _lastError = null;
    _firstFrameGate.reset();
    _startupTimer?.cancel();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    _reconnectTimer?.cancel();
    await _closeBridge();
    if (_disposed || epoch != _openEpoch) return;

    final startupTimeout =
        widget.isWan ? const Duration(seconds: 20) : const Duration(seconds: 12);
    _startupTimer = Timer(startupTimeout, () {
      if (!_ready && !_disposed && epoch == _openEpoch) {
        final detail = _lastError != null
            ? 'Stream timed out ($_lastError)'
            : 'Stream open timed out';
        _fail(detail);
      }
    });

    String effectiveUrl = widget.streamUrl;
    Map<String, String>? headers;

    final mseWsUrl = widget.mseWsUrl;
    if (mseWsUrl != null && mseWsUrl.isNotEmpty) {
      final bridge = Go2RtcMseWsBridge(
        wsUrl: mseWsUrl,
        trustedSha256: widget.trustedSha256,
        jwtToken: widget.jwtToken,
        onRefreshJwtToken: widget.onRefreshJwtToken,
        connectTimeout: widget.isWan
            ? const Duration(seconds: 15)
            : const Duration(seconds: 10),
        onError: (err) {
          if (_disposed || epoch != _openEpoch) return;
          _lastError = err;
          if (!_ready) {
            _fail(err);
          } else {
            _scheduleReconnect();
          }
        },
        onUnexpectedClose: () {
          if (_disposed || epoch != _openEpoch) return;
          if (_ready) {
            _scheduleReconnect();
          }
        },
      );
      _bridge = bridge;

      try {
        effectiveUrl = await bridge.start();
      } catch (e) {
        if (_disposed || epoch != _openEpoch) {
          unawaited(bridge.close());
          return;
        }
        _fail('MSE WebSocket failed: $e');
        return;
      }

      if (_disposed || epoch != _openEpoch) {
        unawaited(bridge.close());
        return;
      }
    } else {
      headers = buildMediaKitHttpHeaders(widget.streamUrl, widget.jwtToken);
    }

    try {
      await player.open(
        Media(
          effectiveUrl,
          httpHeaders: headers,
        ),
        play: true,
      );
      if (!_disposed &&
          epoch == _openEpoch &&
          (player.state.width ?? 0) > 0) {
        _firstFrameGate.onVideoDimensions(
          player.state.width!,
          (player.state.height ?? 1) > 0 ? (player.state.height ?? 1) : 1,
        );
        _firstFrameGate.onBufferingChanged(player.state.buffering);
        _syncFallbackReadyTimer(epoch);
      }
    } catch (e) {
      if (epoch == _openEpoch) {
        _fail('Stream open failed: $e');
      }
    }
  }

  void _fail(String reason) {
    if (_failed || _disposed) return;
    _failed = true;
    _startupTimer?.cancel();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    _reconnectTimer?.cancel();
    unawaited(_closeBridge());
    widget.onFailed(reason);
  }

  @override
  void dispose() {
    _disposed = true;
    _openEpoch++;
    _startupTimer?.cancel();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    _reconnectTimer?.cancel();
    _errorSub?.cancel();
    _widthSub?.cancel();
    _videoParamsSub?.cancel();
    _positionSub?.cancel();
    _bufferingSub?.cancel();
    unawaited(_closeBridge());
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    // Always paint Video at full opacity (never Opacity(0.0)) so Android's
    // Texture/Surface attaches and decodes immediately; AdaptiveCameraPlayer
    // overlays the snapshot cover on top until `_ready` becomes true.
    return Video(
      controller: controller,
      controls: NoVideoControls,
      fit: widget.fit,
      fill: Colors.black,
      wakelock: false,
    );
  }
}
