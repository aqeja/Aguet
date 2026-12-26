import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../../core/models/connection_state.dart';
import '../../../../core/network/connection_controller.dart';
import '../../../../core/storage/secure_credential_store.dart';
import '../../../../core/system/app_lifecycle.dart';
import '../../../../core/system/screen_wakelock.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../live/streaming/adaptive_camera_player.dart';
import '../../../live/streaming/media_kit_player_view.dart';
import '../../../live/streaming/mpv_options.dart';
import '../../application/events_controller.dart';
import 'clip_temp_file.dart';
import 'vod_hls_proxy.dart';
import 'web_clip_video.dart';

/// Returns `true` when [tracks] contains at least one real audio track
/// (excluding `media_kit`'s synthetic `auto` / `no` sentinels), `false` when
/// real video metadata has loaded without any audio track, or `null` while
/// track discovery is still pending.
bool? resolveClipHasAudioTrack(Tracks tracks) {
  final hasRealAudio = tracks.audio.any(
    (t) => t.id != 'auto' && t.id != 'no',
  );
  if (hasRealAudio) return true;
  final hasRealVideo = tracks.video.any(
    (t) => t.id != 'auto' && t.id != 'no',
  );
  if (hasRealVideo) return false;
  return null;
}

/// Determines whether [ClipVideoPlayer] should default to the server's
/// single-file 1080p transcoded MP4 (`compressedClipUrl`) on initial load.
///
/// Only short event clips ([preferStandardClip] == `true`) default to
/// single-file transcoding on WAN (or when no lossless remux endpoint exists).
/// Multi-minute recording timeline windows always stream via segmented HLS VOD
/// so playback starts immediately without waiting for a full-range transcode.
bool shouldDefaultToCompressedClip({
  required bool isWeb,
  required bool isLan,
  required bool preferStandardClip,
  required bool hasCompressedUrl,
  required bool hasRemuxUrl,
}) {
  if (isWeb || !hasCompressedUrl || !preferStandardClip) {
    return false;
  }
  return !isLan || !hasRemuxUrl;
}

/// Converts raw `libmpv` / proxy error strings into a clean user-facing
/// diagnostic message without leaking Aguet's internal `127.0.0.1:<port>`
/// loopback proxy address.
String formatClipPlaybackError(
  String rawError, {
  String? upstreamError,
}) {
  final trimmedRaw = rawError.trim();
  final trimmedUpstream = upstreamError?.trim();
  final mentionsLoopback = RegExp(
    r'https?://(?:127\.0\.0\.1|localhost|\[::1\]):\d+\S*',
    caseSensitive: false,
  ).hasMatch(trimmedRaw);

  if (trimmedUpstream != null && trimmedUpstream.isNotEmpty) {
    return trimmedUpstream;
  }
  if (mentionsLoopback) {
    final cleaned = trimmedRaw
        .replaceAll(
          RegExp(
            r'https?://(?:127\.0\.0\.1|localhost|\[::1\]):\d+\S*',
            caseSensitive: false,
          ),
          'server stream',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isNotEmpty
        ? cleaned
        : 'Unable to load video stream from server';
  }
  return trimmedRaw;
}

enum _PlaybackSourceTier {
  none,
  compressed,
  remux,
  vodHls,
  tempFile,
}

/// Unified clip & recording VOD player:
/// - Android native: streams directly from Frigate's `nginx-vod-module` HLS
///   endpoint (`/vod/event/<id>` or `/vod/<cam>/start/.../end/...`) via Aguet's
///   TOFU-pinned local loopback [FrigateVodHlsProxy] (instant startup, smooth
///   seeking, automatic 401 JWT refresh, and automatic `502` video-only track
///   fallback), falling back to downloading `clip.mp4` only if VOD is absent.
/// - Web preview: Range-capable HTML5 `<video controls>` via `/__media` (which
///   automatically re-tags `hev1` -> `hvc1` zero-copy for Chrome/Safari H.265).
class ClipVideoPlayer extends ConsumerStatefulWidget {
  const ClipVideoPlayer({
    super.key,
    required this.clipUrl,
    this.fallbackClipUrl,
    this.vodBaseUrl,
    this.fallbackVodBaseUrl,
    this.remuxClipUrl,
    this.compressedClipUrl,
    this.preferStandardClip = false,
    this.posterBytes,
    this.ownerShellBranch = 1,
  });

  final String clipUrl;
  final String? fallbackClipUrl;
  final String? vodBaseUrl;
  final String? fallbackVodBaseUrl;

  /// Optional zero-reencode lossless `+faststart` MP4 endpoint (`mode=remux`,
  /// ~0.2s on server). Used by default on LAN when [preferStandardClip] is true,
  /// and whenever the user switches to Original quality.
  final String? remuxClipUrl;
  final String? compressedClipUrl;

  /// When `true` (used for short 20s event clips), defaults to single-file
  /// `+faststart` MP4 on BOTH LAN (`remuxClipUrl`, lossless 3K) and WAN
  /// (`compressedClipUrl`, VAAPI 1080p) so duration and seek bars stay
  /// rock-solid without cross-segment HLS timestamp jumps.
  final bool preferStandardClip;
  final Uint8List? posterBytes;

  /// Shell branch index that owns this player (`1` = Events & Timeline tab;
  /// `null` for standalone pages outside the shell). When the user switches to
  /// another shell tab, playback automatically pauses.
  final int? ownerShellBranch;

  @override
  ConsumerState<ClipVideoPlayer> createState() => _ClipVideoPlayerState();
}

class _ClipVideoPlayerState extends ConsumerState<ClipVideoPlayer>
    with RouteAware {
  static const _speeds = [0.5, 1.0, 2.0, 4.0];

  Player? _player;
  VideoController? _controller;
  FrigateVodHlsProxy? _vodProxy;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<String>? _errSub;
  StreamSubscription<int?>? _widthSub;
  StreamSubscription<VideoParams>? _videoParamsSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<Tracks>? _tracksSub;

  final MediaKitFirstFrameGate _firstFrameGate = MediaKitFirstFrameGate();
  Timer? _fallbackReadyTimer;
  Timer? _seekSettleTimer;

  String? _jwtToken;
  String? _tempClipPath;
  bool _loading = true;
  bool _videoReady = false;
  bool _posterDismissed = false;
  bool _isPlaying = false;
  bool _hasCompleted = false;
  bool _muted = false;
  bool? _hasAudioTrack;
  bool _useCompressed = false;
  bool _isScrubbing = false;
  double _scrubRatio = 0.0;
  Duration? _pendingSeekTarget;
  double _speed = 1.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  bool _usedFallbackUrl = false;
  bool _isFullscreen = false;
  bool _isRouteCurrent = true;
  ModalRoute<void>? _subscribedRoute;
  late final RouteObserver<ModalRoute<void>> _branchRouteObserver;
  bool _disposed = false;
  int _loadGeneration = 0;
  int _activePlaybackGen = 0;
  _PlaybackSourceTier _activeSourceTier = _PlaybackSourceTier.none;
  final Set<_PlaybackSourceTier> _failedTiers = <_PlaybackSourceTier>{};

  String get _effectiveClipUrl =>
      _usedFallbackUrl && widget.fallbackClipUrl != null
          ? widget.fallbackClipUrl!
          : widget.clipUrl;

  bool _isPlaybackAllowedNow() {
    final ownerBranch = widget.ownerShellBranch;
    final isBranchActive = ownerBranch == null ||
        ref.read(activeShellBranchProvider) == ownerBranch;
    return shouldClipPlayerStayActive(
      isAppForeground: ref.read(appForegroundProvider),
      isBranchActive: isBranchActive,
      isShellOccluded: ref.read(shellOccludedProvider),
      isOwnFullscreen: _isFullscreen,
      isRouteCurrent: _isRouteCurrent,
    );
  }

  void _pauseForLifecycleIfNeeded() {
    if (_disposed || _isPlaybackAllowedNow()) return;
    final player = _player;
    if (player != null) {
      unawaited(player.pause());
    }
  }

  @override
  void initState() {
    super.initState();
    _branchRouteObserver = ref.read(branchRouteObserverProvider);
    final connection = ref.read(connectionControllerProvider);
    final isLan = connection.routeMode == ActiveRouteMode.lan;
    final clipProxySupported = readClipProxySupport(
      ref.read(clipProxySupportProvider),
      connection.activeBaseUrl,
    );
    // On LAN: prefer lossless ~0.2s `remuxClipUrl` (Original) when available;
    // on WAN (5G): default to compact VAAPI 1080p `compressedClipUrl` for short
    // event clips (`preferStandardClip == true`), while multi-minute timeline
    // windows stream directly via segmented HLS VOD.
    _useCompressed = clipProxySupported != false &&
        shouldDefaultToCompressedClip(
          isWeb: kIsWeb,
          isLan: isLan,
          preferStandardClip: widget.preferStandardClip,
          hasCompressedUrl: widget.compressedClipUrl != null,
          hasRemuxUrl: widget.remuxClipUrl != null,
        );
    _init();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && !identical(route, _subscribedRoute)) {
      if (_subscribedRoute != null) {
        _branchRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      _isRouteCurrent = route.isCurrent;
      _branchRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    _isRouteCurrent = false;
    _pauseForLifecycleIfNeeded();
  }

  @override
  void didPopNext() {
    _isRouteCurrent = true;
  }

  @override
  void didUpdateWidget(covariant ClipVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clipUrl != widget.clipUrl ||
        oldWidget.fallbackClipUrl != widget.fallbackClipUrl ||
        oldWidget.vodBaseUrl != widget.vodBaseUrl ||
        oldWidget.fallbackVodBaseUrl != widget.fallbackVodBaseUrl ||
        oldWidget.remuxClipUrl != widget.remuxClipUrl ||
        oldWidget.compressedClipUrl != widget.compressedClipUrl) {
      final connection = ref.read(connectionControllerProvider);
      final isLan = connection.routeMode == ActiveRouteMode.lan;
      final clipProxySupported = readClipProxySupport(
        ref.read(clipProxySupportProvider),
        connection.activeBaseUrl,
      );
      _failedTiers.clear();
      _activeSourceTier = _PlaybackSourceTier.none;
      setState(() {
        _error = null;
        _usedFallbackUrl = false;
        _useCompressed = clipProxySupported != false &&
            shouldDefaultToCompressedClip(
              isWeb: kIsWeb,
              isLan: isLan,
              preferStandardClip: widget.preferStandardClip,
              hasCompressedUrl: widget.compressedClipUrl != null,
              hasRemuxUrl: widget.remuxClipUrl != null,
            );
        _hasCompleted = false;
        _isScrubbing = false;
        _pendingSeekTarget = null;
        _hasAudioTrack = null;
        _position = Duration.zero;
        _duration = Duration.zero;
      });
      if (!kIsWeb && _player != null) {
        _loadAndPlayNativeClip();
      }
    }
  }

  void _syncFallbackReadyTimer(int gen) {
    if (_videoReady || _disposed || gen != _activePlaybackGen) {
      _fallbackReadyTimer?.cancel();
      _fallbackReadyTimer = null;
      return;
    }
    if (_firstFrameGate.canArmSafetyFallback) {
      _fallbackReadyTimer ??= Timer(const Duration(milliseconds: 700), () {
        if (_disposed || gen != _activePlaybackGen) return;
        if (_firstFrameGate.onSafetyTimeout()) {
          _markVideoReadyAfterPaint(gen);
        }
      });
    } else {
      _fallbackReadyTimer?.cancel();
      _fallbackReadyTimer = null;
    }
  }

  void _markVideoReadyAfterPaint(int gen) {
    if (_videoReady || _disposed || gen != _activePlaybackGen) return;
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || gen != _activePlaybackGen) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || gen != _activePlaybackGen || _videoReady) return;
        if (mounted) {
          setState(() {
            _videoReady = true;
            _loading = false;
          });
        }
      });
    });
  }

  Future<void> _init() async {
    final connection = ref.read(connectionControllerProvider);
    final profile = connection.profile;
    String? token;
    if (profile != null) {
      token = await ref.read(credentialStoreProvider).readJwtToken(profile.id);
    }
    if (_disposed) return;
    setState(() => _jwtToken = token);

    if (kIsWeb || !ref.read(enableNativeStreamEnginesProvider)) {
      setState(() => _loading = false);
      return;
    }

    try {
      final player = Player();
      _player = player;
      _controller = VideoController(
        player,
        configuration: const VideoControllerConfiguration(
          hwdec: 'auto-safe',
        ),
      );
      await _controller!.platform.future;
      if (_disposed) return;
      await applyClipMpvOptions(player);

      _playingSub = player.stream.playing.listen((v) {
        if (!mounted || _activePlaybackGen != _loadGeneration) return;
        setState(() {
          _isPlaying = v;
          if (v) _hasCompleted = false;
        });
      });
      _completedSub = player.stream.completed.listen((done) {
        if (!mounted || _activePlaybackGen != _loadGeneration) return;
        setState(() {
          _hasCompleted = done;
          if (done && _duration > Duration.zero && !_isScrubbing) {
            _position = _duration;
          }
        });
      });
      _posSub = player.stream.position.listen((d) {
        if (!mounted || _activePlaybackGen != _loadGeneration) return;
        if (_firstFrameGate.onPositionChanged(d)) {
          _markVideoReadyAfterPaint(_activePlaybackGen);
        }
        if (_isScrubbing) {
          final target = _pendingSeekTarget;
          if (target != null && (d - target).abs() <= const Duration(milliseconds: 500)) {
            _seekSettleTimer?.cancel();
            _seekSettleTimer = null;
            _pendingSeekTarget = null;
            setState(() {
              _isScrubbing = false;
              _position = d;
            });
          }
          return;
        }
        setState(() => _position = d);
      });
      _durSub = player.stream.duration.listen((d) {
        if (!mounted || _activePlaybackGen != _loadGeneration) return;
        if (d <= Duration.zero) return;
        setState(() => _duration = d);
      });
      _widthSub = player.stream.width.listen((w) {
        if (_disposed || _activePlaybackGen != _loadGeneration) return;
        if ((w ?? 0) > 0) {
          final h = player.state.height ?? 1;
          _firstFrameGate.onVideoDimensions(w!, h > 0 ? h : 1);
          _syncFallbackReadyTimer(_activePlaybackGen);
        }
      });
      _videoParamsSub = player.stream.videoParams.listen((params) {
        if (_disposed || _activePlaybackGen != _loadGeneration) return;
        final w = params.dw ?? params.w ?? 0;
        final h = params.dh ?? params.h ?? 0;
        if (w > 0 && h > 0) {
          _firstFrameGate.onVideoDimensions(w, h);
          _syncFallbackReadyTimer(_activePlaybackGen);
        }
      });
      _bufferingSub = player.stream.buffering.listen((buffering) {
        if (_disposed || _activePlaybackGen != _loadGeneration) return;
        if (_firstFrameGate.onBufferingChanged(buffering)) {
          _markVideoReadyAfterPaint(_activePlaybackGen);
        } else {
          _syncFallbackReadyTimer(_activePlaybackGen);
        }
      });
      _tracksSub = player.stream.tracks.listen((tracks) {
        if (!mounted || _activePlaybackGen != _loadGeneration) return;
        final nextHasAudio = resolveClipHasAudioTrack(tracks);
        if (nextHasAudio == true && _hasAudioTrack != true) {
          // Re-assert volume once the audio track is bound so Android
          // AudioTrack never stays silent if setVolume ran before demuxing.
          unawaited(player.setVolume(_muted ? 0 : 100));
        }
        if (nextHasAudio != _hasAudioTrack) {
          setState(() => _hasAudioTrack = nextHasAudio);
        }
      });
      _errSub = player.stream.error.listen((err) {
        final trimmed = err.trim();
        if (trimmed.isNotEmpty &&
            isFatalMediaKitError(trimmed) &&
            mounted &&
            _activePlaybackGen == _loadGeneration) {
          _handleRuntimeMediaError(trimmed);
        }
      });

      if (mounted) setState(() {});
      await _loadAndPlayNativeClip();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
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

  Future<void> _closeVodProxy() async {
    final prev = _vodProxy;
    _vodProxy = null;
    if (prev != null) {
      try {
        await prev.close();
      } catch (_) {}
    }
  }

  Future<String?> _tryStartVodProxy(int gen) async {
    final connection = ref.read(connectionControllerProvider);
    final profile = connection.profile;
    final candidates = <String>[
      if (widget.vodBaseUrl != null && widget.vodBaseUrl!.trim().isNotEmpty)
        widget.vodBaseUrl!.trim(),
      if (widget.fallbackVodBaseUrl != null &&
          widget.fallbackVodBaseUrl!.trim().isNotEmpty &&
          widget.fallbackVodBaseUrl!.trim() != widget.vodBaseUrl?.trim())
        widget.fallbackVodBaseUrl!.trim(),
    ];
    if (candidates.isEmpty) return null;

    for (final base in candidates) {
      if (_disposed || gen != _loadGeneration) return null;
      final proxy = FrigateVodHlsProxy(
        vodBaseUrl: base,
        trustedSha256: profile?.trustedCertSha256,
        jwtToken: _jwtToken,
        onRefreshJwtToken: _refreshJwtToken,
      );
      try {
        final localPlaylistUrl = await proxy.start();
        if (_disposed || gen != _loadGeneration) {
          unawaited(proxy.close());
          return null;
        }
        _vodProxy = proxy;
        return localPlaylistUrl;
      } catch (e) {
        unawaited(proxy.close());
        debugPrint('[Aguet VOD] $base failed ($e), trying next candidate');
      }
    }
    return null;
  }

  Future<String?> _tryStartDirectClipProxy(
    int gen, {
    required String? targetUrl,
    required String tag,
  }) async {
    final url = targetUrl?.trim();
    if (url == null || url.isEmpty) {
      return null;
    }
    final connection = ref.read(connectionControllerProvider);
    final profile = connection.profile;
    final activeBaseUrl = connection.activeBaseUrl;
    final supportNotifier = ref.read(clipProxySupportProvider.notifier);

    final proxy = FrigateVodHlsProxy(
      vodBaseUrl: url,
      trustedSha256: profile?.trustedCertSha256,
      jwtToken: _jwtToken,
      onRefreshJwtToken: _refreshJwtToken,
      requestTimeout: const Duration(seconds: 25),
    );
    try {
      final localUrl = await proxy.startDirectStream(url);
      recordClipProxyProbeResult(
        supportNotifier,
        baseUrl: activeBaseUrl,
        statusCode: 200,
      );
      if (_disposed || gen != _loadGeneration) {
        unawaited(proxy.close());
        return null;
      }
      _vodProxy = proxy;
      return localUrl;
    } catch (e) {
      recordClipProxyProbeResult(
        supportNotifier,
        baseUrl: activeBaseUrl,
        statusCode: proxy.lastUpstreamStatusCode,
      );
      unawaited(proxy.close());
      debugPrint('[Aguet $tag] $url unavailable ($e), trying next source');
      return null;
    }
  }

  void _handleRuntimeMediaError(String rawError) {
    final upstreamError = _vodProxy?.lastUpstreamError;
    final failedTier = _activeSourceTier;

    // If a direct proxy stream (`compressed` / `remux`) or `vodHls` failed
    // before the first frame rendered (e.g. `HEAD` returned 200 but `GET` hit
    // upstream 502/timeout), automatically fall back to the next tier instead
    // of stranding the user on an error screen.
    if (!_videoReady &&
        failedTier != _PlaybackSourceTier.none &&
        failedTier != _PlaybackSourceTier.tempFile) {
      final hasFallback = switch (failedTier) {
        _PlaybackSourceTier.compressed =>
          (widget.remuxClipUrl != null &&
                  !_failedTiers.contains(_PlaybackSourceTier.remux)) ||
              ((widget.vodBaseUrl != null ||
                      widget.fallbackVodBaseUrl != null) &&
                  !_failedTiers.contains(_PlaybackSourceTier.vodHls)) ||
              !_failedTiers.contains(_PlaybackSourceTier.tempFile),
        _PlaybackSourceTier.remux =>
          ((widget.vodBaseUrl != null || widget.fallbackVodBaseUrl != null) &&
                  !_failedTiers.contains(_PlaybackSourceTier.vodHls)) ||
              !_failedTiers.contains(_PlaybackSourceTier.tempFile),
        _PlaybackSourceTier.vodHls =>
          !_failedTiers.contains(_PlaybackSourceTier.tempFile),
        _ => false,
      };
      if (hasFallback) {
        _failedTiers.add(failedTier);
        debugPrint(
          '[Aguet Clip] Runtime error on $failedTier '
          '(${upstreamError ?? rawError}); falling back to next source',
        );
        if (failedTier == _PlaybackSourceTier.compressed && _useCompressed) {
          setState(() => _useCompressed = false);
        }
        unawaited(_loadAndPlayNativeClip(preserveFailedTiers: true));
        return;
      }
    }

    setState(() {
      _loading = false;
      _error = formatClipPlaybackError(
        rawError,
        upstreamError: upstreamError,
      );
    });
  }

  Future<void> _openAndBindMedia(
    int gen,
    String source, {
    required _PlaybackSourceTier tier,
  }) async {
    final player = _player;
    if (player == null || _disposed || gen != _loadGeneration) return;
    _firstFrameGate.reset();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    _activePlaybackGen = gen;
    _activeSourceTier = tier;
    await player.setRate(_speed);
    await player.setVolume(_muted ? 0 : 100);
    await player.open(Media(source), play: _isPlaybackAllowedNow());
    if (!_disposed && gen == _loadGeneration) {
      final initialHasAudio = resolveClipHasAudioTrack(player.state.tracks);
      if (initialHasAudio != _hasAudioTrack && mounted) {
        setState(() => _hasAudioTrack = initialHasAudio);
      }
      if (player.state.duration > Duration.zero && mounted) {
        setState(() => _duration = player.state.duration);
      }
      if ((player.state.width ?? 0) > 0) {
        _firstFrameGate.onVideoDimensions(
          player.state.width!,
          (player.state.height ?? 1) > 0 ? (player.state.height ?? 1) : 1,
        );
        _firstFrameGate.onBufferingChanged(player.state.buffering);
        _syncFallbackReadyTimer(gen);
      }
    }
  }

  Future<void> _loadAndPlayNativeClip({bool preserveFailedTiers = false}) async {
    final player = _player;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (player == null || client == null || _disposed) return;

    if (!preserveFailedTiers) {
      _failedTiers.clear();
    }

    final gen = ++_loadGeneration;
    _activePlaybackGen = 0;
    _activeSourceTier = _PlaybackSourceTier.none;
    _firstFrameGate.reset();
    _fallbackReadyTimer?.cancel();
    _fallbackReadyTimer = null;
    _seekSettleTimer?.cancel();
    _seekSettleTimer = null;

    setState(() {
      _loading = true;
      _videoReady = false;
      _posterDismissed = false;
      _hasCompleted = false;
      _isScrubbing = false;
      _pendingSeekTarget = null;
      _hasAudioTrack = null;
      _error = null;
      _position = Duration.zero;
      _duration = Duration.zero;
    });

    try {
      await player.stop();
    } catch (_) {}
    if (_disposed || gen != _loadGeneration) return;

    await _closeVodProxy();
    if (_disposed || gen != _loadGeneration) return;

    final oldPath = _tempClipPath;
    _tempClipPath = null;
    if (oldPath != null) {
      unawaited(deleteClipTempFile(oldPath));
    }

    try {
      final activeBaseUrl =
          ref.read(connectionControllerProvider).activeBaseUrl;
      bool isClipProxyKnownUnsupported() =>
          readClipProxySupport(
            ref.read(clipProxySupportProvider),
            activeBaseUrl,
          ) ==
          false;

      if (isClipProxyKnownUnsupported() && _useCompressed && mounted) {
        setState(() => _useCompressed = false);
      }

      // 1. WAN / 1080p selected: VAAPI hardware-encoded single-file `+faststart`
      //    1080p MP4 (~2.5-3MB, pre-warmed for recent events).
      if (!isClipProxyKnownUnsupported() &&
          _useCompressed &&
          widget.compressedClipUrl != null &&
          !_failedTiers.contains(_PlaybackSourceTier.compressed)) {
        final compressedUrl = await _tryStartDirectClipProxy(
          gen,
          targetUrl: widget.compressedClipUrl,
          tag: '1080p',
        );
        if (_disposed || gen != _loadGeneration) return;
        if (compressedUrl != null) {
          await _openAndBindMedia(
            gen,
            compressedUrl,
            tier: _PlaybackSourceTier.compressed,
          );
          return;
        }
        _failedTiers.add(_PlaybackSourceTier.compressed);
        if (mounted && gen == _loadGeneration) {
          setState(() => _useCompressed = false);
        }
      }

      // 2. LAN / Original selected: zero-reencode lossless 3K `+faststart` MP4
      //    (`mode=remux`, ~0.2s on server, rock-solid exact duration & seeking).
      if (!isClipProxyKnownUnsupported() &&
          !_useCompressed &&
          widget.remuxClipUrl != null &&
          !_failedTiers.contains(_PlaybackSourceTier.remux)) {
        final remuxUrl = await _tryStartDirectClipProxy(
          gen,
          targetUrl: widget.remuxClipUrl,
          tag: 'remux',
        );
        if (_disposed || gen != _loadGeneration) return;
        if (remuxUrl != null) {
          await _openAndBindMedia(
            gen,
            remuxUrl,
            tier: _PlaybackSourceTier.remux,
          );
          return;
        }
        _failedTiers.add(_PlaybackSourceTier.remux);
      }

      // 3. Primary engine for multi-minute timeline windows & standard Frigate
      //    servers without optional `clip-proxy`: Frigate nginx-vod HLS.
      if (!_failedTiers.contains(_PlaybackSourceTier.vodHls)) {
        final vodPlaylistUrl = await _tryStartVodProxy(gen);
        if (_disposed || gen != _loadGeneration) return;

        if (vodPlaylistUrl != null) {
          await _openAndBindMedia(
            gen,
            vodPlaylistUrl,
            tier: _PlaybackSourceTier.vodHls,
          );
          return;
        }
        _failedTiers.add(_PlaybackSourceTier.vodHls);
      }

      // 4. If raw VOD returned 404, try the 1080p endpoint as fallback.
      if (!isClipProxyKnownUnsupported() &&
          !_useCompressed &&
          widget.compressedClipUrl != null &&
          !_failedTiers.contains(_PlaybackSourceTier.compressed)) {
        final fallbackCompressedUrl = await _tryStartDirectClipProxy(
          gen,
          targetUrl: widget.compressedClipUrl,
          tag: '1080p-fallback',
        );
        if (_disposed || gen != _loadGeneration) return;
        if (fallbackCompressedUrl != null) {
          if (mounted && gen == _loadGeneration) {
            setState(() => _useCompressed = true);
          }
          await _openAndBindMedia(
            gen,
            fallbackCompressedUrl,
            tier: _PlaybackSourceTier.compressed,
          );
          return;
        }
        _failedTiers.add(_PlaybackSourceTier.compressed);
      }

      // 5. Legacy fallback: download progressive MP4 clip via TOFU-pinned Dio.
      var targetUrl = _effectiveClipUrl;
      List<int> bytes;
      try {
        bytes = await client.fetchAuthedBinaryUrl(targetUrl);
      } catch (_) {
        final fallback = widget.fallbackClipUrl;
        if (!_usedFallbackUrl && fallback != null && fallback != targetUrl) {
          _usedFallbackUrl = true;
          targetUrl = fallback;
          bytes = await client.fetchAuthedBinaryUrl(targetUrl);
        } else {
          rethrow;
        }
      }
      if (_disposed || gen != _loadGeneration) return;

      final localPath = await writeClipBytesToTempFile(bytes, targetUrl);
      if (_disposed || gen != _loadGeneration) {
        unawaited(deleteClipTempFile(localPath));
        return;
      }
      _tempClipPath = localPath;

      await _openAndBindMedia(
        gen,
        localPath,
        tier: _PlaybackSourceTier.tempFile,
      );
    } catch (e) {
      if (mounted && gen == _loadGeneration) {
        setState(() {
          _loading = false;
          _error = formatClipPlaybackError(
            e.toString(),
            upstreamError: _vodProxy?.lastUpstreamError,
          );
        });
      }
    }
  }

  void _retry() {
    if (kIsWeb) {
      setState(() {
        _error = null;
        _loadGeneration++;
      });
    } else {
      _loadAndPlayNativeClip();
    }
  }

  void _cycleSpeed() {
    final idx = _speeds.indexOf(_speed);
    final next = _speeds[(idx + 1) % _speeds.length];
    setState(() => _speed = next);
    _player?.setRate(next);
  }

  void _toggleMute() {
    if (_hasAudioTrack == false) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.clipNoAudioTrack),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final next = !_muted;
    setState(() => _muted = next);
    _player?.setVolume(next ? 0 : 100);
  }

  void _toggleCompressedQuality() {
    if (kIsWeb || widget.compressedClipUrl == null) return;
    setState(() {
      _useCompressed = !_useCompressed;
      _error = null;
    });
    _loadAndPlayNativeClip();
  }

  Future<void> _openFullscreen() async {
    final player = _player;
    final controller = _controller;
    if (kIsWeb || player == null || controller == null || _isFullscreen) return;

    setState(() => _isFullscreen = true);
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => _FullscreenClipPlayerPage(
            player: player,
            controller: controller,
            initialMuted: _muted,
            initialHasAudioTrack: _hasAudioTrack,
            initialSpeed: _speed,
            speeds: _speeds,
            onMutedChanged: (m) {
              if (mounted) setState(() => _muted = m);
            },
            onSpeedChanged: (s) {
              if (mounted) setState(() => _speed = s);
            },
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isFullscreen = false);
        Future<void>.microtask(_pauseForLifecycleIfNeeded);
      }
    }
  }

  Future<void> _togglePlayOrReplay() async {
    final player = _player;
    if (player == null) return;
    if (_hasCompleted) {
      setState(() {
        _hasCompleted = false;
        _position = Duration.zero;
      });
      await player.seek(Duration.zero);
      await player.play();
      return;
    }
    await player.playOrPause();
  }

  void _commitSeekRatio(double ratio) {
    final totalMs = _duration.inMilliseconds;
    if (totalMs <= 0) {
      setState(() => _isScrubbing = false);
      return;
    }
    final clampedRatio = ratio.clamp(0.0, 1.0);
    final target = Duration(milliseconds: (totalMs * clampedRatio).round());
    _pendingSeekTarget = target;
    _seekSettleTimer?.cancel();
    _seekSettleTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _isScrubbing) {
        setState(() {
          _isScrubbing = false;
          _pendingSeekTarget = null;
        });
      }
    });
    setState(() {
      _scrubRatio = clampedRatio;
      _position = target;
      _hasCompleted = false;
    });
    unawaited(_player?.seek(target));
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final mins = (totalSec ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSec % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _disposed = true;
    if (_subscribedRoute != null) {
      _branchRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    _fallbackReadyTimer?.cancel();
    _seekSettleTimer?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _widthSub?.cancel();
    _videoParamsSub?.cancel();
    _bufferingSub?.cancel();
    _tracksSub?.cancel();
    _errSub?.cancel();
    unawaited(_closeVodProxy());
    _player?.dispose();
    unawaited(deleteClipTempFile(_tempClipPath));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(appForegroundProvider, (_, isForeground) {
      if (!isForeground) {
        _pauseForLifecycleIfNeeded();
      }
    });
    if (widget.ownerShellBranch != null) {
      ref.listen<int>(activeShellBranchProvider, (_, activeBranch) {
        if (activeBranch != widget.ownerShellBranch) {
          _pauseForLifecycleIfNeeded();
        }
      });
    }
    ref.listen<bool>(shellOccludedProvider, (_, isOccluded) {
      if (isOccluded && !_isFullscreen) {
        _pauseForLifecycleIfNeeded();
      }
    });

    final l10n = context.l10n;
    final allowNative = ref.watch(enableNativeStreamEnginesProvider);
    final totalMs = _duration.inMilliseconds;
    final clampedPos = totalMs > 0 && _position > _duration
        ? _duration
        : (_position < Duration.zero ? Duration.zero : _position);
    final sliderValue = _isScrubbing
        ? _scrubRatio.clamp(0.0, 1.0)
        : (totalMs > 0
            ? (clampedPos.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : 0.0);
    final displayedPosition = _isScrubbing && totalMs > 0
        ? Duration(milliseconds: (totalMs * sliderValue).round())
        : clampedPos;
    final showPosterCover = !kIsWeb && allowNative && !_videoReady;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: Colors.black,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (!kIsWeb &&
                      allowNative &&
                      _controller != null &&
                      _error == null &&
                      !_isFullscreen)
                    Video(
                      controller: _controller!,
                      controls: NoVideoControls,
                      fit: BoxFit.contain,
                      fill: Colors.black,
                    ),
                  if (widget.posterBytes != null &&
                      (kIsWeb ||
                          !allowNative ||
                          showPosterCover ||
                          !_posterDismissed))
                    IgnorePointer(
                      ignoring: !showPosterCover,
                      child: AnimatedOpacity(
                        opacity: (kIsWeb || !allowNative || showPosterCover)
                            ? 1.0
                            : 0.0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        onEnd: () {
                          if (!showPosterCover &&
                              !_posterDismissed &&
                              mounted) {
                            setState(() => _posterDismissed = true);
                          }
                        },
                        child: ColoredBox(
                          color: Colors.black,
                          child: Image.memory(
                            widget.posterBytes!,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
                  if (_error != null)
                    ColoredBox(
                      color: Colors.black.withValues(alpha: 0.72),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                color: Colors.white70,
                                size: 30,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                l10n.clipPlaybackError,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _error!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 10),
                              FilledButton.tonal(
                                onPressed: _retry,
                                child: Text(l10n.actionRetry),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (!allowNative)
                    Center(
                      child: Icon(
                        Icons.play_circle_outline_rounded,
                        size: 48,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    )
                  else if (kIsWeb && !_loading)
                    WebClipVideoElement(
                      key: ValueKey('${_effectiveClipUrl}_$_loadGeneration'),
                      targetUrl: _effectiveClipUrl,
                      jwtToken: _jwtToken,
                      playbackSpeed: _speed,
                      muted: _muted,
                      paused: !shouldClipPlayerStayActive(
                        isAppForeground: ref.watch(appForegroundProvider),
                        isBranchActive: widget.ownerShellBranch == null ||
                            ref.watch(activeShellBranchProvider) ==
                                widget.ownerShellBranch,
                        isShellOccluded: ref.watch(shellOccludedProvider),
                        isOwnFullscreen: _isFullscreen,
                        isRouteCurrent: _isRouteCurrent,
                      ),
                      onError: (e) {
                        if (!mounted) return;
                        if (!_usedFallbackUrl &&
                            widget.fallbackClipUrl != null &&
                            widget.fallbackClipUrl != widget.clipUrl) {
                          setState(() {
                            _usedFallbackUrl = true;
                            _error = null;
                            _loadGeneration++;
                          });
                        } else {
                          setState(() => _error = e);
                        }
                      },
                    ),
                  if (_loading)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Compact transport bar: speed control (works on both Web & Android)
            // plus native seek bar / play-pause on Android.
            Container(
              color: const Color(0xFF14171C),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  if (!kIsWeb) ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        _isPlaying && !_hasCompleted
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                      ),
                      onPressed: _togglePlayOrReplay,
                    ),
                    Text(
                      _formatDuration(displayedPosition),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                        ),
                        child: Slider(
                          padding: EdgeInsets.zero,
                          value: sliderValue,
                          onChangeStart: totalMs > 0
                              ? (ratio) {
                                  _seekSettleTimer?.cancel();
                                  _pendingSeekTarget = null;
                                  setState(() {
                                    _isScrubbing = true;
                                    _scrubRatio = ratio.clamp(0.0, 1.0);
                                  });
                                }
                              : null,
                          onChanged: totalMs > 0
                              ? (ratio) {
                                  setState(() {
                                    _isScrubbing = true;
                                    _scrubRatio = ratio.clamp(0.0, 1.0);
                                  });
                                }
                              : null,
                          onChangeEnd: totalMs > 0 ? _commitSeekRatio : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      _formatDuration(_duration),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ] else ...[
                    Icon(
                      Icons.movie_outlined,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l10n.playbackSpeedLabel,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.78),
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                  ],
                  if (!kIsWeb &&
                      widget.compressedClipUrl != null &&
                      readClipProxySupport(
                            ref.watch(clipProxySupportProvider),
                            ref.watch(connectionControllerProvider).activeBaseUrl,
                          ) !=
                          false)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: _useCompressed
                            ? const Color(0xFF93C5FD)
                            : Colors.white70,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(42, 32),
                      ),
                      onPressed: _toggleCompressedQuality,
                      child: Text(
                        _useCompressed
                            ? l10n.clipQuality1080p
                            : l10n.clipQualityOriginal,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: _hasAudioTrack == false
                        ? l10n.clipNoAudioTrack
                        : (_muted ? l10n.audioUnmute : l10n.audioMute),
                    icon: Icon(
                      (_hasAudioTrack == false || _muted)
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: _hasAudioTrack == false
                          ? Colors.white38
                          : Colors.white70,
                      size: 18,
                    ),
                    onPressed: _toggleMute,
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(38, 32),
                    ),
                    onPressed: _cycleSpeed,
                    child: Text(
                      '${_speed == _speed.roundToDouble() ? _speed.toStringAsFixed(0) : _speed}x',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (!kIsWeb)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: l10n.menuOpenFullscreen,
                      icon: const Icon(
                        Icons.fullscreen_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: _controller != null && !_loading
                          ? _openFullscreen
                          : null,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FullscreenClipPlayerPage extends StatefulWidget {
  const _FullscreenClipPlayerPage({
    required this.player,
    required this.controller,
    required this.initialMuted,
    required this.initialHasAudioTrack,
    required this.initialSpeed,
    required this.speeds,
    required this.onMutedChanged,
    required this.onSpeedChanged,
  });

  final Player player;
  final VideoController controller;
  final bool initialMuted;
  final bool? initialHasAudioTrack;
  final double initialSpeed;
  final List<double> speeds;
  final ValueChanged<bool> onMutedChanged;
  final ValueChanged<double> onSpeedChanged;

  @override
  State<_FullscreenClipPlayerPage> createState() =>
      _FullscreenClipPlayerPageState();
}

class _FullscreenClipPlayerPageState extends State<_FullscreenClipPlayerPage> {
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<Tracks>? _tracksSub;
  Timer? _seekSettleTimer;

  late bool _isPlaying;
  bool _hasCompleted = false;
  late Duration _position;
  late Duration _duration;
  late bool _muted;
  bool? _hasAudioTrack;
  late double _speed;
  bool _isScrubbing = false;
  double _scrubRatio = 0.0;
  Duration? _pendingSeekTarget;
  bool _showHud = true;
  bool _landscapeLocked = true;

  @override
  void initState() {
    super.initState();
    _isPlaying = widget.player.state.playing;
    _hasCompleted = widget.player.state.completed;
    _position = widget.player.state.position;
    _duration = widget.player.state.duration;
    _muted = widget.initialMuted;
    _hasAudioTrack = widget.initialHasAudioTrack ??
        resolveClipHasAudioTrack(widget.player.state.tracks);
    _speed = widget.initialSpeed;

    _playingSub = widget.player.stream.playing.listen((v) {
      if (!mounted) return;
      setState(() {
        _isPlaying = v;
        if (v) _hasCompleted = false;
      });
    });
    _completedSub = widget.player.stream.completed.listen((done) {
      if (!mounted) return;
      setState(() {
        _hasCompleted = done;
        if (done && _duration > Duration.zero && !_isScrubbing) {
          _position = _duration;
        }
      });
    });
    _posSub = widget.player.stream.position.listen((d) {
      if (!mounted) return;
      if (_isScrubbing) {
        final target = _pendingSeekTarget;
        if (target != null && (d - target).abs() <= const Duration(milliseconds: 500)) {
          _seekSettleTimer?.cancel();
          _seekSettleTimer = null;
          _pendingSeekTarget = null;
          setState(() {
            _isScrubbing = false;
            _position = d;
          });
        }
        return;
      }
      setState(() => _position = d);
    });
    _durSub = widget.player.stream.duration.listen((d) {
      if (mounted && d > Duration.zero) setState(() => _duration = d);
    });
    _tracksSub = widget.player.stream.tracks.listen((tracks) {
      if (!mounted) return;
      final nextHasAudio = resolveClipHasAudioTrack(tracks);
      if (nextHasAudio != _hasAudioTrack) {
        setState(() => _hasAudioTrack = nextHasAudio);
      }
    });

    _enterImmersiveLandscape();
  }

  Future<void> _togglePlayOrReplay() async {
    if (_hasCompleted) {
      setState(() {
        _hasCompleted = false;
        _position = Duration.zero;
      });
      await widget.player.seek(Duration.zero);
      await widget.player.play();
      return;
    }
    await widget.player.playOrPause();
  }

  void _commitSeekRatio(double ratio) {
    final totalMs = _duration.inMilliseconds;
    if (totalMs <= 0) {
      setState(() => _isScrubbing = false);
      return;
    }
    final clampedRatio = ratio.clamp(0.0, 1.0);
    final target = Duration(milliseconds: (totalMs * clampedRatio).round());
    _pendingSeekTarget = target;
    _seekSettleTimer?.cancel();
    _seekSettleTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted && _isScrubbing) {
        setState(() {
          _isScrubbing = false;
          _pendingSeekTarget = null;
        });
      }
    });
    setState(() {
      _scrubRatio = clampedRatio;
      _position = target;
      _hasCompleted = false;
    });
    unawaited(widget.player.seek(target));
  }

  Future<void> _enterImmersiveLandscape() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _toggleOrientation() async {
    final nextLandscape = !_landscapeLocked;
    setState(() => _landscapeLocked = nextLandscape);
    if (nextLandscape) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  Future<void> _restoreSystemUi() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  void _toggleMute() {
    if (_hasAudioTrack == false) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(context.l10n.clipNoAudioTrack),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final next = !_muted;
    setState(() => _muted = next);
    widget.player.setVolume(next ? 0 : 100);
    widget.onMutedChanged(next);
  }

  void _cycleSpeed() {
    final idx = widget.speeds.indexOf(_speed);
    final next = widget.speeds[(idx + 1) % widget.speeds.length];
    setState(() => _speed = next);
    widget.player.setRate(next);
    widget.onSpeedChanged(next);
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final mins = (totalSec ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSec % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  void dispose() {
    _seekSettleTimer?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _tracksSub?.cancel();
    _restoreSystemUi();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final totalMs = _duration.inMilliseconds;
    final clampedPos = totalMs > 0 && _position > _duration
        ? _duration
        : (_position < Duration.zero ? Duration.zero : _position);
    final sliderValue = _isScrubbing
        ? _scrubRatio.clamp(0.0, 1.0)
        : (totalMs > 0
            ? (clampedPos.inMilliseconds / totalMs).clamp(0.0, 1.0)
            : 0.0);
    final displayedPosition = _isScrubbing && totalMs > 0
        ? Duration(milliseconds: (totalMs * sliderValue).round())
        : clampedPos;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _showHud = !_showHud),
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 5.0,
              child: SizedBox.expand(
                child: Video(
                  controller: widget.controller,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                  fill: Colors.black,
                ),
              ),
            ),
          ),

          // Top HUD bar
          AnimatedPositioned(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            top: _showHud ? 0 : -100,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xCC000000), Color(0x00000000)],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 12, 12),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: l10n.toggleOrientation,
                        icon: Icon(
                          _landscapeLocked
                              ? Icons.stay_current_portrait_rounded
                              : Icons.stay_current_landscape_rounded,
                          color: Colors.white,
                        ),
                        onPressed: _toggleOrientation,
                      ),
                      IconButton(
                        tooltip: _hasAudioTrack == false
                            ? l10n.clipNoAudioTrack
                            : (_muted ? l10n.audioUnmute : l10n.audioMute),
                        icon: Icon(
                          (_hasAudioTrack == false || _muted)
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          color: _hasAudioTrack == false
                              ? Colors.white38
                              : Colors.white,
                        ),
                        onPressed: _toggleMute,
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _cycleSpeed,
                        child: Text(
                          '${_speed == _speed.roundToDouble() ? _speed.toStringAsFixed(0) : _speed}x',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Bottom playback scrubber dock
          AnimatedPositioned(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            bottom: _showHud ? 0 : -110,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xDD000000), Color(0x00000000)],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          _isPlaying && !_hasCompleted
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                        onPressed: _togglePlayOrReplay,
                      ),
                      Text(
                        _formatDuration(displayedPosition),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3.5,
                            activeTrackColor: Colors.white,
                            inactiveTrackColor: Colors.white30,
                            thumbColor: Colors.white,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 7,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                          ),
                          child: Slider(
                            padding: EdgeInsets.zero,
                            value: sliderValue,
                            onChangeStart: totalMs > 0
                                ? (ratio) {
                                    _seekSettleTimer?.cancel();
                                    _pendingSeekTarget = null;
                                    setState(() {
                                      _isScrubbing = true;
                                      _scrubRatio = ratio.clamp(0.0, 1.0);
                                    });
                                  }
                                : null,
                            onChanged: totalMs > 0
                                ? (ratio) {
                                    setState(() {
                                      _isScrubbing = true;
                                      _scrubRatio = ratio.clamp(0.0, 1.0);
                                    });
                                  }
                                : null,
                            onChangeEnd: totalMs > 0 ? _commitSeekRatio : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        _formatDuration(_duration),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.fullscreen_exit_rounded,
                          color: Colors.white,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
