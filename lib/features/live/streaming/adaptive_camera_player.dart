import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/camera_grouping.dart';
import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/storage/secure_credential_store.dart';
import '../../../l10n/app_localizations.dart';
import 'live_snapshot_view.dart';
import 'media_kit_player_view.dart';
import 'stream_strategy.dart';
import 'web_mse_video_view.dart';
import 'webrtc_player_view.dart';

/// Can be overridden to `false` in headless widget tests so real WebRTC /
/// libmpv engines are never instantiated during widget tests.
final enableNativeStreamEnginesProvider = Provider<bool>((ref) => true);

/// Unified adaptive camera player implementing Aguet's streaming ladder:
/// - LAN default: WebRTC (or RTSP for HEVC) -> MSE (/live/mse/api/ws) -> Sub fallback -> Live Snapshot
/// - WAN default: MSE (/live/mse/api/ws) -> WebRTC (H.264) -> Sub fallback -> Live Snapshot
/// Always renders a zero-black-screen snapshot underlay until live video locks.
class AdaptiveCameraPlayer extends ConsumerStatefulWidget {
  const AdaptiveCameraPlayer({
    super.key,
    required this.camera,
    required this.preferredMode,
    this.quality = StreamQuality.hd,
    this.allowAutoQualityDowngrade = true,
    this.retryNonce = 0,
    this.muted = true,
    this.fit = BoxFit.contain,
    this.snapshotHeight = 1080,
    this.showLoadingOverlay = false,
    this.onTransportChanged,
    this.onQualityChanged,
    this.onFallbackReason,
    this.onSnapshotFrame,
  });

  final FrigateCameraSummary camera;
  final LiveStreamMode preferredMode;
  final StreamQuality quality;
  final bool allowAutoQualityDowngrade;
  final int retryNonce;
  final bool muted;
  final BoxFit fit;
  final int snapshotHeight;
  final bool showLoadingOverlay;
  final ValueChanged<ActiveStreamTransport>? onTransportChanged;
  final ValueChanged<StreamQuality>? onQualityChanged;
  final ValueChanged<String>? onFallbackReason;
  final ValueChanged<Uint8List>? onSnapshotFrame;

  @override
  ConsumerState<AdaptiveCameraPlayer> createState() =>
      _AdaptiveCameraPlayerState();
}

class _AdaptiveCameraPlayerState extends ConsumerState<AdaptiveCameraPlayer> {
  List<ActiveStreamTransport> _ladder = const [ActiveStreamTransport.snapshot];
  int _ladderIndex = 0;
  late StreamQuality _effectiveQuality;
  bool _hasAutoDowngradedQuality = false;
  bool _videoReady = false;
  bool _snapshotCoverDismissed = false;
  bool _hasSnapshotFrame = false;
  String? _jwtToken;
  bool _loadingToken = true;

  ActiveStreamTransport get _currentTransport =>
      _ladderIndex < _ladder.length
          ? _ladder[_ladderIndex]
          : ActiveStreamTransport.snapshot;

  @override
  void initState() {
    super.initState();
    _effectiveQuality = widget.quality;
    _rebuildLadderAndLoadToken();
  }

  @override
  void didUpdateWidget(covariant AdaptiveCameraPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cameraChanged = oldWidget.camera.name != widget.camera.name;
    final modeChanged = oldWidget.preferredMode != widget.preferredMode;
    final retryChanged = oldWidget.retryNonce != widget.retryNonce;
    final qualityChangedFromParent = oldWidget.quality != widget.quality &&
        widget.quality != _effectiveQuality;
    if (cameraChanged ||
        modeChanged ||
        retryChanged ||
        qualityChangedFromParent) {
      _effectiveQuality = widget.quality;
      _hasAutoDowngradedQuality = false;
      _rebuildLadderAndLoadToken();
    }
  }

  Future<String?> _refreshJwtToken() async {
    final connection = ref.read(connectionControllerProvider);
    final profile = connection.profile;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (profile == null || client == null) return null;
    try {
      await client.getVersion();
      final fresh =
          await ref.read(credentialStoreProvider).readJwtToken(profile.id);
      if (mounted && fresh != null && fresh.isNotEmpty) {
        _jwtToken = fresh;
      }
      return fresh;
    } catch (_) {
      return null;
    }
  }

  Future<void> _rebuildLadderAndLoadToken() async {
    final connection = ref.read(connectionControllerProvider);
    final allowNative = ref.read(enableNativeStreamEnginesProvider);
    final baseUrl = connection.activeBaseUrl ?? '';
    final streamName = widget.camera.streamNameForQuality(_effectiveQuality);
    final rtspUrl = buildRtspFallbackUrl(
      baseUrl: baseUrl,
      streamName: streamName,
      directRtspUrl: widget.camera.rtspUrlForQuality(_effectiveQuality),
    );

    final nextLadder = allowNative
        ? buildStreamFallbackLadder(
            preferred: widget.preferredMode,
            routeMode: connection.routeMode,
            isWeb: kIsWeb,
            hasRtspFallback: rtspUrl != null,
            isHevc: widget.camera.isHevcForQuality(_effectiveQuality),
          )
        : const [ActiveStreamTransport.snapshot];

    setState(() {
      _ladder = nextLadder;
      _ladderIndex = 0;
      _videoReady = false;
      _snapshotCoverDismissed = false;
      _hasSnapshotFrame = CameraLastFrameCache.get(
            widget.camera.name,
            profileId: connection.profile?.id,
          ) !=
          null;
      _loadingToken = true;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onTransportChanged?.call(_currentTransport);
    });

    final profile = connection.profile;
    String? token;
    if (profile != null) {
      token = await ref.read(credentialStoreProvider).readJwtToken(profile.id);
    }
    if (!mounted) return;
    setState(() {
      _jwtToken = token;
      _loadingToken = false;
    });
  }

  void _advanceFallback(String reason) {
    if (!mounted) return;
    widget.onFallbackReason?.call(reason);
    final nextTransport = _ladderIndex + 1 < _ladder.length
        ? _ladder[_ladderIndex + 1]
        : ActiveStreamTransport.snapshot;

    // Before degrading all the way to 1.5s/frame snapshots, automatically step
    // down from high-bitrate HD main stream to the lightweight Sub stream so
    // constrained WAN links stay on smooth real-time video.
    if (nextTransport == ActiveStreamTransport.snapshot &&
        widget.allowAutoQualityDowngrade &&
        widget.preferredMode != LiveStreamMode.snapshot &&
        !_hasAutoDowngradedQuality &&
        _effectiveQuality == StreamQuality.hd &&
        widget.camera.hasDualQualityStreams) {
      _hasAutoDowngradedQuality = true;
      _effectiveQuality = StreamQuality.sub;
      widget.onQualityChanged?.call(StreamQuality.sub);
      _rebuildLadderAndLoadToken();
      return;
    }

    if (_ladderIndex + 1 < _ladder.length) {
      setState(() {
        _ladderIndex++;
        _videoReady = false;
        _snapshotCoverDismissed = false;
      });
      widget.onTransportChanged?.call(_currentTransport);
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref.watch(connectionControllerProvider);
    final baseUrl = connection.activeBaseUrl;
    final profile = connection.profile;
    final transport = _currentTransport;
    final isWan = connection.routeMode != ActiveRouteMode.lan;
    final streamName = widget.camera.streamNameForQuality(_effectiveQuality);
    final qualityRtsp = widget.camera.rtspUrlForQuality(_effectiveQuality);

    final showSnapshotUnderlay =
        transport == ActiveStreamTransport.snapshot || !_videoReady;
    final isBuffering = widget.showLoadingOverlay &&
        ((transport != ActiveStreamTransport.snapshot && !_videoReady) ||
            (transport == ActiveStreamTransport.snapshot &&
                !_hasSnapshotFrame));

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Live video engine rendered underneath at full 1.0 opacity so
        // Android GPU Textures / SurfaceViews always attach and decode without
        // being skipped by Opacity(0.0).
        if (!_loadingToken &&
            baseUrl != null &&
            transport == ActiveStreamTransport.webRtc)
          Go2RtcWebRtcView(
            key: ValueKey(
              'webrtc_${widget.camera.name}_${_effectiveQuality.name}_${_ladderIndex}_${widget.retryNonce}',
            ),
            streamName: streamName,
            wsUrl: buildGo2RtcWebRtcWsUrl(baseUrl, streamName),
            serverHost: Uri.tryParse(baseUrl)?.host,
            client: ref.read(connectionControllerProvider.notifier).activeClient,
            trustedSha256: profile?.trustedCertSha256,
            jwtToken: _jwtToken,
            isLan: connection.routeMode == ActiveRouteMode.lan,
            muted: widget.muted,
            fit: widget.fit,
            onReady: () {
              if (mounted) setState(() => _videoReady = true);
            },
            onFailed: _advanceFallback,
          ),
        if (!_loadingToken &&
            baseUrl != null &&
            kIsWeb &&
            transport == ActiveStreamTransport.mse)
          WebMseVideoView(
            key: ValueKey(
              'web_mse_${widget.camera.name}_${_effectiveQuality.name}_${_ladderIndex}_${widget.retryNonce}',
            ),
            targetMp4Url: buildGo2RtcMseMp4Url(baseUrl, streamName),
            streamName: streamName,
            serverHost: Uri.tryParse(baseUrl)?.host,
            jwtToken: _jwtToken,
            isHevc: widget.camera.isHevcForQuality(_effectiveQuality),
            muted: widget.muted,
            fit: widget.fit,
            onReady: () {
              if (mounted) setState(() => _videoReady = true);
            },
            onFailed: _advanceFallback,
          ),
        if (!_loadingToken &&
            baseUrl != null &&
            !kIsWeb &&
            (transport == ActiveStreamTransport.mse ||
                transport == ActiveStreamTransport.rtsp))
          MediaKitStreamView(
            key: ValueKey(
              'mk_${transport.name}_${widget.camera.name}_${_effectiveQuality.name}_${_ladderIndex}_${widget.retryNonce}',
            ),
            streamUrl: transport == ActiveStreamTransport.mse
                ? buildGo2RtcMseMp4Url(baseUrl, streamName)
                : (buildRtspFallbackUrl(
                      baseUrl: baseUrl,
                      streamName: streamName,
                      directRtspUrl: qualityRtsp,
                    ) ??
                    buildGo2RtcMseMp4Url(baseUrl, streamName)),
            mseWsUrl: transport == ActiveStreamTransport.mse
                ? buildGo2RtcMseWsUrl(baseUrl, streamName)
                : null,
            trustedSha256: profile?.trustedCertSha256,
            jwtToken: _jwtToken,
            allowPinnedSelfSignedTls: profile?.trustedCertSha256 != null,
            isWan: isWan,
            muted: widget.muted,
            fit: widget.fit,
            onRefreshJwtToken: _refreshJwtToken,
            onReady: () {
              if (mounted) setState(() => _videoReady = true);
            },
            onFailed: _advanceFallback,
          ),
        // 2. Opaque snapshot cover on top while the live stream is negotiating
        // (zero black screen), dissolving smoothly over 220ms once real video
        // frames are actively rendering on the GPU surface.
        if (showSnapshotUnderlay || !_snapshotCoverDismissed)
          IgnorePointer(
            ignoring: !showSnapshotUnderlay,
            child: AnimatedOpacity(
              opacity: showSnapshotUnderlay ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              onEnd: () {
                if (!showSnapshotUnderlay &&
                    !_snapshotCoverDismissed &&
                    mounted) {
                  setState(() => _snapshotCoverDismissed = true);
                }
              },
              child: ColoredBox(
                color: Colors.black,
                child: LiveSnapshotStreamView(
                  cameraName: widget.camera.name,
                  go2rtcStreamName: streamName,
                  preferHdFrame: _effectiveQuality == StreamQuality.hd,
                  fit: widget.fit,
                  snapshotHeight: widget.snapshotHeight,
                  enablePolling: transport == ActiveStreamTransport.snapshot,
                  interval: const Duration(milliseconds: 1500),
                  onFrameLoaded: (bytes) {
                    if (!_hasSnapshotFrame && mounted) {
                      setState(() => _hasSnapshotFrame = true);
                    }
                    widget.onSnapshotFrame?.call(bytes);
                  },
                ),
              ),
            ),
          ),
        if (widget.showLoadingOverlay)
          AnimatedOpacity(
            opacity: isBuffering ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        context.l10n.streamConnecting,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
