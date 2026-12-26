import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/connection_controller.dart';
import '../../../core/storage/camera_frame_disk_cache.dart';

/// Two-tier (in-memory + app-cache disk) last-frame cache per camera so:
/// 1. Cold starts paint the last-known frame on frame 0 (zero gray flash).
/// 2. Entering fullscreen displays the card's current frame immediately.
class CameraLastFrameCache {
  static final Map<String, Uint8List> _frames = <String, Uint8List>{};
  static final Map<String, Uint8List> _scopedFrames = <String, Uint8List>{};

  static String _scopeKey(String profileId, String cameraName) =>
      '$profileId::$cameraName';

  static Uint8List? get(String cameraName, {String? profileId}) {
    if (profileId != null && profileId.isNotEmpty) {
      final scoped = _scopedFrames[_scopeKey(profileId, cameraName)];
      if (scoped != null) return scoped;
    }
    return _frames[cameraName];
  }

  static void put(
    String cameraName,
    Uint8List bytes, {
    String? profileId,
    bool persistToDisk = true,
    bool onlyIfMissingInMemory = false,
  }) {
    if (bytes.isEmpty) return;

    final scopedKey = (profileId != null && profileId.isNotEmpty)
        ? _scopeKey(profileId, cameraName)
        : null;

    if (!onlyIfMissingInMemory || _frames[cameraName] == null) {
      _frames[cameraName] = bytes;
    }
    if (scopedKey != null &&
        (!onlyIfMissingInMemory || _scopedFrames[scopedKey] == null)) {
      _scopedFrames[scopedKey] = bytes;
    }

    if (persistToDisk && profileId != null && profileId.isNotEmpty) {
      unawaited(
        writeCameraFrameToDisk(
          profileId: profileId,
          cameraName: cameraName,
          bytes: bytes,
        ),
      );
    }
  }

  /// Preloads cached camera frames from disk into memory in parallel.
  static Future<void> warmForProfile(
    String profileId,
    Iterable<String> cameraNames,
  ) async {
    if (profileId.isEmpty) return;
    final names = cameraNames.where((n) => n.isNotEmpty).toSet().toList();
    if (names.isEmpty) return;

    await Future.wait(
      names.map((name) async {
        final key = _scopeKey(profileId, name);
        if (_scopedFrames.containsKey(key)) return;
        final bytes = await readCameraFrameFromDisk(
          profileId: profileId,
          cameraName: name,
        );
        if (bytes != null && bytes.isNotEmpty) {
          _scopedFrames[key] = bytes;
          _frames.putIfAbsent(name, () => bytes);
        }
      }),
    );
  }

  static void clearForProfile(String profileId) {
    if (profileId.isEmpty) return;
    final prefix = '$profileId::';
    _scopedFrames.removeWhere((k, _) => k.startsWith(prefix));
  }

  static void clearAll() {
    _frames.clear();
    _scopedFrames.clear();
  }
}

/// Polling authenticated snapshot surface (`GET /api/<camera>/latest.jpg`).
/// Used both as a zero-black-screen underlay while WebRTC/MSE negotiates and
/// as an ultra-lightweight fallback / Web preview feed.
class LiveSnapshotStreamView extends ConsumerStatefulWidget {
  const LiveSnapshotStreamView({
    super.key,
    required this.cameraName,
    this.go2rtcStreamName,
    this.preferHdFrame = true,
    this.interval = const Duration(milliseconds: 1800),
    this.snapshotHeight = 720,
    this.fit = BoxFit.cover,
    this.enablePolling = true,
    this.onFrameLoaded,
  });

  final String cameraName;
  final String? go2rtcStreamName;
  final bool preferHdFrame;
  final Duration interval;
  final int snapshotHeight;
  final BoxFit fit;
  final bool enablePolling;
  final ValueChanged<Uint8List>? onFrameLoaded;

  @override
  ConsumerState<LiveSnapshotStreamView> createState() =>
      _LiveSnapshotStreamViewState();
}

class _LiveSnapshotStreamViewState
    extends ConsumerState<LiveSnapshotStreamView> {
  Uint8List? _bytes;
  Timer? _timer;
  bool _fetching = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    final profileId = ref.read(connectionControllerProvider).profile?.id;
    _bytes = CameraLastFrameCache.get(widget.cameraName, profileId: profileId);
    if (widget.enablePolling || _bytes == null) {
      _fetchFrame();
    }
    if (widget.enablePolling) {
      _startTimer();
    }
  }

  @override
  void didUpdateWidget(covariant LiveSnapshotStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = oldWidget.cameraName != widget.cameraName ||
        oldWidget.go2rtcStreamName != widget.go2rtcStreamName ||
        oldWidget.preferHdFrame != widget.preferHdFrame;
    if (sourceChanged) {
      final profileId = ref.read(connectionControllerProvider).profile?.id;
      _bytes = CameraLastFrameCache.get(widget.cameraName, profileId: profileId);
      if (widget.enablePolling || _bytes == null) {
        _fetchFrame();
      }
    }
    if (oldWidget.enablePolling != widget.enablePolling ||
        oldWidget.interval != widget.interval) {
      _timer?.cancel();
      if (widget.enablePolling) {
        if (!oldWidget.enablePolling && !sourceChanged) {
          _fetchFrame();
        }
        _startTimer();
      }
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(widget.interval, (_) => _fetchFrame());
  }

  Future<void> _fetchFrame() async {
    if (_fetching || _disposed) return;
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return;

    _fetching = true;
    try {
      final raw = await client.fetchCameraSnapshot(
        widget.cameraName,
        height: widget.snapshotHeight,
        go2rtcStreamName: widget.go2rtcStreamName,
        preferHdFrame: widget.preferHdFrame,
      );
      if (!_disposed && raw != null && raw.isNotEmpty) {
        final next = Uint8List.fromList(raw);
        final profileId = ref.read(connectionControllerProvider).profile?.id;
        CameraLastFrameCache.put(
          widget.cameraName,
          next,
          profileId: profileId,
        );
        widget.onFrameLoaded?.call(next);
        if (mounted) {
          setState(() => _bytes = next);
        }
      }
    } catch (_) {
      // Keep last valid frame on transient errors.
    } finally {
      _fetching = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (_bytes == null) {
      return Center(
        child: Icon(
          Icons.videocam_outlined,
          size: 38,
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      );
    }

    return Image.memory(
      _bytes!,
      fit: widget.fit,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Center(
        child: Icon(
          Icons.videocam_off_outlined,
          size: 36,
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}
