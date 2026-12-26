import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../../core/network/frigate_api_client.dart';
import 'webrtc_signaling.dart';

/// Renders a low-latency go2rtc HD WebRTC stream.
///
/// Primary signaling: Frigate's HTTP WHEP endpoint (`POST /api/go2rtc/webrtc?src=<stream>`),
/// which works identically on Android native (pinned TOFU + JWT) AND Web preview
/// (via our same-origin dev proxy).
/// Secondary fallback on native: WebSocket `/live/webrtc/api/ws`.
class Go2RtcWebRtcView extends StatefulWidget {
  const Go2RtcWebRtcView({
    super.key,
    required this.streamName,
    required this.wsUrl,
    required this.serverHost,
    required this.client,
    required this.trustedSha256,
    required this.jwtToken,
    required this.isLan,
    required this.muted,
    this.fit = BoxFit.contain,
    required this.onReady,
    required this.onFailed,
  });

  final String streamName;
  final String wsUrl;
  final String? serverHost;
  final FrigateClient? client;
  final String? trustedSha256;
  final String? jwtToken;
  final bool isLan;
  final bool muted;
  final BoxFit fit;
  final VoidCallback onReady;
  final ValueChanged<String> onFailed;

  @override
  State<Go2RtcWebRtcView> createState() => _Go2RtcWebRtcViewState();
}

class _Go2RtcWebRtcViewState extends State<Go2RtcWebRtcView> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  RTCPeerConnection? _pc;
  Go2RtcSignalingSocket? _socket;
  MediaStream? _remoteStream;
  Future<MediaStream>? _remoteStreamFuture;
  bool _ownsRemoteStream = false;
  Timer? _startupTimer;
  Timer? _resizeFallbackTimer;
  bool _rendererInitialized = false;
  bool _ready = false;
  bool _failed = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _startSession();
  }

  @override
  void didUpdateWidget(covariant Go2RtcWebRtcView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.muted != widget.muted) {
      _applyMute(widget.muted);
    }
    if (oldWidget.streamName != widget.streamName ||
        oldWidget.wsUrl != widget.wsUrl) {
      _restartSession();
    }
  }

  Future<void> _restartSession() async {
    await _teardownSession();
    if (!_disposed) {
      _ready = false;
      _failed = false;
      if (mounted) setState(() {});
      await _startSession();
    }
  }

  void _markReady() {
    if (_ready || _disposed) return;
    _ready = true;
    _startupTimer?.cancel();
    _resizeFallbackTimer?.cancel();
    _resizeFallbackTimer = null;
    if (mounted) setState(() {});
    widget.onReady();
  }

  void _markReadyAfterFrame() {
    if (_ready || _disposed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && !_ready) {
        _markReady();
      }
    });
  }

  Future<void> _startSession() async {
    try {
      if (!_rendererInitialized) {
        await _renderer.initialize();
        if (_disposed) return;
        _rendererInitialized = true;
        _renderer.onFirstFrameRendered = _markReadyAfterFrame;
        // On Android, `onResize` can fire slightly before the first decoded
        // frame actually paints to the SurfaceTexture. Wait briefly for
        // `onFirstFrameRendered` first, using a short fallback timer for Web.
        _renderer.onResize = () {
          if (_renderer.videoWidth > 0 &&
              _renderer.videoHeight > 0 &&
              !_ready &&
              !_disposed) {
            _resizeFallbackTimer ??= Timer(
              kIsWeb
                  ? const Duration(milliseconds: 120)
                  : const Duration(milliseconds: 450),
              () {
                if (!_disposed && !_ready) {
                  _markReadyAfterFrame();
                }
              },
            );
          }
        };
        if (mounted) setState(() {});
      }

      _startupTimer = Timer(const Duration(seconds: 8), () {
        if (!_ready && !_disposed) {
          _fail('WebRTC connection timed out');
        }
      });

      final pc = await createPeerConnection(
        {
          // Avoid external STUN servers on LAN (faster gathering & works in
          // restricted/offline LAN environments without hitting Google STUN).
          'iceServers': widget.isLan
              ? const <Map<String, dynamic>>[]
              : const <Map<String, dynamic>>[
                  {'urls': 'stun:stun.miwifi.com:3478'},
                  {'urls': 'stun:stun.cloudflare.com:3478'},
                ],
          'sdpSemantics': 'unified-plan',
        },
      );
      if (_disposed) {
        await pc.close();
        return;
      }
      _pc = pc;

      pc.onTrack = (RTCTrackEvent event) async {
        if (_disposed) return;
        if (event.streams.isNotEmpty) {
          _remoteStream = event.streams.first;
          _ownsRemoteStream = false;
        } else {
          // go2rtc WHEP SDP answers often omit `a=msid`, so `event.streams` is
          // empty; attach incoming tracks to a single shared synthetic stream
          // (guarded by `_remoteStreamFuture` so parallel video+audio `onTrack`
          // callbacks never race and overwrite `_renderer.srcObject`).
          _remoteStreamFuture ??= createLocalMediaStream('go2rtc_remote');
          final stream = await _remoteStreamFuture!;
          if (_disposed) return;
          _remoteStream = stream;
          _ownsRemoteStream = true;
          await stream.addTrack(event.track);
        }

        if (_disposed) return;
        if (_renderer.srcObject != _remoteStream) {
          _renderer.srcObject = _remoteStream;
        }
        _applyMute(widget.muted);
        // NOTE: Do NOT call `_markReady()` here! `onTrack` fires immediately
        // upon setRemoteDescription before any video frames are decoded.
        // Wait for `_renderer.onFirstFrameRendered` / `onResize` (`videoWidth > 0`)
        // so the snapshot cover never disappears into a black screen.
      };

      pc.onIceConnectionState = (RTCIceConnectionState state) {
        if (_disposed) return;
        if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          _fail('WebRTC ICE failed');
        }
      };

      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );

      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);

      // Primary signaling: Frigate HTTP WHEP (`POST /api/go2rtc/webrtc?src=<stream>`)
      final client = widget.client;
      if (client != null) {
        try {
          await _waitForIceGathering(pc);
          if (_disposed) return;

          final completeOffer = await pc.getLocalDescription() ?? offer;
          final answerRaw = await client.exchangeWebRtcOffer(
            streamName: widget.streamName,
            offerSdp: completeOffer.sdp ?? offer.sdp ?? '',
          );
          if (_disposed) return;

          final answerSdp = _extractSdpAnswer(answerRaw);
          await pc.setRemoteDescription(
            RTCSessionDescription(answerSdp, 'answer'),
          );
          return;
        } catch (whepErr) {
          if (kIsWeb) {
            _fail('WebRTC WHEP failed: $whepErr');
            return;
          }
        }
      }

      if (kIsWeb) {
        _fail('Missing Frigate client for WebRTC signaling');
        return;
      }

      // Native fallback: go2rtc WebSocket signaling (`/live/webrtc/api/ws`)
      pc.onIceCandidate = (RTCIceCandidate candidate) {
        final cand = candidate.candidate;
        if (cand != null && cand.isNotEmpty) {
          _socket?.send(
            jsonEncode({'type': 'webrtc/candidate', 'value': cand}),
          );
        }
      };

      final socket = await openGo2RtcSignalingSocket(
        wsUrl: widget.wsUrl,
        trustedSha256: widget.trustedSha256,
        jwtToken: widget.jwtToken,
      );
      if (_disposed) {
        socket.close();
        return;
      }
      _socket = socket;

      socket.messages.listen(_handleSignalMessage);
      socket.errors.listen((err) => _fail('WebRTC signaling error: $err'));
      socket.send(jsonEncode({'type': 'webrtc/offer', 'value': offer.sdp}));
    } catch (e) {
      _fail('WebRTC startup failed: $e');
    }
  }

  /// Waits briefly for local ICE host candidates to be embedded into the SDP
  /// offer for single-roundtrip WHEP signaling.
  Future<void> _waitForIceGathering(RTCPeerConnection pc) async {
    if (pc.iceGatheringState ==
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      return;
    }
    final completer = Completer<void>();
    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !completer.isCompleted) {
        completer.complete();
      }
    };
    await Future.any([
      completer.future,
      Future<void>.delayed(const Duration(milliseconds: 500)),
    ]);
  }

  String _extractSdpAnswer(String raw) {
    var sdp = raw.trim();
    if (sdp.startsWith('{')) {
      try {
        final decoded = jsonDecode(sdp);
        if (decoded is Map && decoded['sdp'] is String) {
          sdp = (decoded['sdp'] as String).trim();
        }
      } catch (_) {}
    }
    // If Frigate runs in a Docker bridge network without `webrtc.candidates`,
    // go2rtc's SDP advertises an unreachable container IP (e.g. 172.x.x.x).
    // Inject matching host candidates using the reachable Frigate server host.
    sdp = injectServerHostIceCandidates(sdp, widget.serverHost);

    // RFC 4566 / Chrome RTCPeerConnection strictly expects CRLF line endings
    // including a trailing CRLF.
    sdp = sdp.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
    if (!sdp.endsWith('\r\n')) {
      sdp = '$sdp\r\n';
    }
    return sdp;
  }

  Future<void> _handleSignalMessage(String raw) async {
    if (_disposed) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final type = decoded['type']?.toString();
      final value = decoded['value']?.toString();
      if (type == 'webrtc/answer' && value != null) {
        final answerSdp = _extractSdpAnswer(value);
        await _pc?.setRemoteDescription(
          RTCSessionDescription(answerSdp, 'answer'),
        );
      } else if (type == 'webrtc/candidate' &&
          value != null &&
          value.isNotEmpty) {
        await _pc?.addCandidate(RTCIceCandidate(value, '0', 0));
      } else if (type == 'error') {
        _fail(value ?? 'go2rtc returned WebRTC error');
      }
    } catch (_) {}
  }

  void _applyMute(bool muted) {
    final tracks = _remoteStream?.getAudioTracks() ?? const <MediaStreamTrack>[];
    for (final track in tracks) {
      track.enabled = !muted;
    }
  }

  void _fail(String reason) {
    if (_failed || _disposed) return;
    _failed = true;
    _startupTimer?.cancel();
    debugPrint('[Aguet WebRTC] ${widget.streamName}: $reason');
    widget.onFailed(reason);
  }

  Future<void> _teardownSession() async {
    _startupTimer?.cancel();
    _resizeFallbackTimer?.cancel();
    _resizeFallbackTimer = null;
    _socket?.close();
    _socket = null;
    try {
      _renderer.srcObject = null;
      if (_ownsRemoteStream) {
        await _remoteStream?.dispose();
      }
    } catch (_) {}
    _remoteStream = null;
    _remoteStreamFuture = null;
    _ownsRemoteStream = false;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _teardownSession();
    if (_rendererInitialized) {
      _renderer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_rendererInitialized) {
      return const SizedBox.shrink();
    }
    // Always paint RTCVideoView at full opacity so Android's SurfaceTexture
    // attaches and fires `onFirstFrameRendered` immediately;
    // AdaptiveCameraPlayer keeps the snapshot cover on top until `_ready`.
    return RTCVideoView(
      _renderer,
      objectFit: widget.fit == BoxFit.cover
          ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
          : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
    );
  }
}

/// Appends reachable Frigate host ICE candidates when go2rtc (running inside
/// a Docker bridge container without explicit `webrtc.candidates`) only
/// advertises container-internal private IPs like `172.17.0.2`.
String injectServerHostIceCandidates(String sdp, String? serverHost) {
  final host = serverHost?.trim();
  if (host == null || host.isEmpty || sdp.contains(' $host ')) {
    return sdp;
  }

  final lines = sdp.replaceAll('\r\n', '\n').split('\n');
  final out = <String>[];
  final candidateRegex = RegExp(
    r'^(a=candidate:\S+\s+\d+\s+\S+\s+\d+\s+)(\d{1,3}(?:\.\d{1,3}){3})(\s+\d+\s+typ\s+host.*)$',
  );

  for (final line in lines) {
    out.add(line);
    final match = candidateRegex.firstMatch(line);
    if (match != null) {
      final ip = match.group(2)!;
      if (ip != host) {
        out.add('${match.group(1)}$host${match.group(3)}');
      }
    }
  }
  return out.join('\r\n');
}
