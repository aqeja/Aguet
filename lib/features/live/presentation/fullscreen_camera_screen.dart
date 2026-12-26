import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/camera_grouping.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/system/app_lifecycle.dart';
import '../../../core/system/screen_wakelock.dart';
import '../../../l10n/app_localizations.dart';
import '../../cameras/presentation/widgets/camera_feature_switches.dart';
import '../../events/presentation/widgets/event_object_badge.dart';
import '../../system/application/system_pulse_controller.dart';
import '../streaming/adaptive_camera_player.dart';
import '../streaming/live_snapshot_view.dart';
import '../streaming/stream_strategy.dart';
import 'widgets/ptz_control_pad.dart';

/// Shared visual tokens for the fullscreen HUD so every control maintains a
/// strict uniform 40dp height, matching border, and translucent dark surface.
const double _kHudControlHeight = 40.0;
const Color _kHudSurface = Color(0xB812161C);
const Color _kHudActiveSurface = Color(0xD92563EB);
const Color _kHudBorder = Color(0x29FFFFFF);
const Color _kHudActiveBorder = Color(0x6693C5FD);

/// Fullscreen immersive camera player:
/// - Automatically enters landscape + sticky immersive fullscreen on mobile
/// - Minimal 3-tier HUD:
///   - Top bar: Back + Camera name/live badge + Settings trigger
///   - Bottom dock: Optional multi-lens switcher (left) + 3–4 uniform 40dp
///     high-frequency playback controls (HD/SD, Audio, PTZ, Rotate)
///   - Settings panel (right drawer in landscape / bottom sheet in portrait):
///     Stream transport mode, diagnostics, reconnect, and Frigate camera switches
/// - Auto-hides HUD after 3.5s of inactivity (pauses while PTZ or Settings open)
class FullscreenCameraScreen extends ConsumerStatefulWidget {
  const FullscreenCameraScreen({
    super.key,
    required this.initialCameraName,
  });

  final String initialCameraName;

  @override
  ConsumerState<FullscreenCameraScreen> createState() =>
      _FullscreenCameraScreenState();
}

class _FullscreenCameraScreenState
    extends ConsumerState<FullscreenCameraScreen> {
  static const Duration _hudAutoHideDelay = Duration(milliseconds: 3500);

  late String _activeCameraName;
  LiveStreamMode _preferredMode = LiveStreamMode.auto;
  StreamQuality _quality = StreamQuality.hd;
  ActiveStreamTransport _activeTransport = ActiveStreamTransport.snapshot;
  String? _lastFallbackReason;
  int _retryNonce = 0;
  bool _muted = true;
  bool _showHud = true;
  bool _showPtz = false;
  bool _settingsOpen = false;
  bool _landscapeLocked = true;
  Timer? _hudAutoHideTimer;
  late final ScreenWakelockController _wakelock;
  late final String _wakelockToken;

  @override
  void initState() {
    super.initState();
    _activeCameraName = widget.initialCameraName;
    _wakelock = ref.read(screenWakelockProvider);
    _wakelockToken = 'fullscreen_live:${identityHashCode(this)}';
    _wakelock.acquire(_wakelockToken);
    if (!kIsWeb) {
      _enterImmersiveLandscape();
    }
    _scheduleAutoHide();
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
    _scheduleAutoHide();
    if (kIsWeb) return;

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
    if (kIsWeb) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  bool get _isSnapshotDegraded =>
      _activeTransport == ActiveStreamTransport.snapshot &&
      _preferredMode != LiveStreamMode.snapshot;

  void _cancelAutoHide() {
    _hudAutoHideTimer?.cancel();
    _hudAutoHideTimer = null;
  }

  void _scheduleAutoHide() {
    _cancelAutoHide();
    if (!_showHud || _showPtz || _settingsOpen || _isSnapshotDegraded) {
      return;
    }
    _hudAutoHideTimer = Timer(_hudAutoHideDelay, () {
      if (!mounted || _showPtz || _settingsOpen || _isSnapshotDegraded) return;
      setState(() => _showHud = false);
    });
  }

  void _toggleHudVisibility() {
    final next = !_showHud;
    setState(() => _showHud = next);
    if (next) {
      _scheduleAutoHide();
    } else {
      _cancelAutoHide();
    }
  }

  void _retryLiveStream() {
    setState(() {
      _retryNonce++;
      _lastFallbackReason = null;
    });
    _scheduleAutoHide();
  }

  @override
  void dispose() {
    _cancelAutoHide();
    _wakelock.release(_wakelockToken);
    _restoreSystemUi();
    super.dispose();
  }

  String _transportLabel(AppLocalizations l10n, ActiveStreamTransport t) {
    return switch (t) {
      ActiveStreamTransport.webRtc => l10n.streamModeWebRtc,
      ActiveStreamTransport.mse => l10n.streamModeMse,
      ActiveStreamTransport.rtsp => l10n.streamModeRtsp,
      ActiveStreamTransport.snapshot => l10n.streamModeSnapshot,
    };
  }

  String _modeLabel(AppLocalizations l10n, LiveStreamMode m) {
    return switch (m) {
      LiveStreamMode.auto => l10n.streamModeAuto,
      LiveStreamMode.webRtc => l10n.streamModeWebRtc,
      LiveStreamMode.mse => l10n.streamModeMse,
      LiveStreamMode.rtsp => l10n.streamModeRtsp,
      LiveStreamMode.snapshot => l10n.streamModeSnapshot,
    };
  }

  Future<void> _openSettingsPanel(FrigateCameraSummary initialCamera) async {
    _cancelAutoHide();
    setState(() => _settingsOpen = true);

    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;

    Widget buildSheetBody(
      BuildContext sheetCtx,
      void Function(void Function()) setSheetState,
    ) {
      return _FullscreenSettingsPanel(
        cameraName: initialCamera.name,
        fallbackCamera: initialCamera,
        preferredMode: _preferredMode,
        quality: _quality,
        activeTransport: _activeTransport,
        lastFallbackReason: _lastFallbackReason,
        modeLabel: (m) => _modeLabel(sheetCtx.l10n, m),
        transportLabel: (t) => _transportLabel(sheetCtx.l10n, t),
        onSelectQuality: (q) {
          if (_quality != q) {
            setState(() {
              _quality = q;
              _lastFallbackReason = null;
            });
            setSheetState(() {});
          }
        },
        onSelectMode: (mode) {
          if (_preferredMode != mode) {
            setState(() {
              _preferredMode = mode;
              _lastFallbackReason = null;
            });
            setSheetState(() {});
          }
        },
        onReconnect: () {
          _retryLiveStream();
          Navigator.of(sheetCtx).pop();
        },
        onToggleFeature: (feature, enabled) => _toggleFeature(
          initialCamera.name,
          feature,
          enabled,
        ),
        onClose: () => Navigator.of(sheetCtx).pop(),
      );
    }

    try {
      if (isLandscape) {
        await showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: context.l10n.fullscreenSettingsTooltip,
          barrierColor: const Color(0x66000000),
          transitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (dialogCtx, _, _) {
            return Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: Colors.transparent,
                child: StatefulBuilder(
                  builder: (ctx, setSheetState) {
                    return Container(
                      width: (size.width * 0.44).clamp(300.0, 380.0),
                      height: double.infinity,
                      decoration: const BoxDecoration(
                        color: Color(0xF014181F),
                        border: Border(
                          left: BorderSide(color: _kHudBorder),
                        ),
                      ),
                      child: SafeArea(
                        left: false,
                        child: buildSheetBody(ctx, setSheetState),
                      ),
                    );
                  },
                ),
              ),
            );
          },
          transitionBuilder: (_, animation, _, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(1, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            );
          },
        );
      } else {
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: const Color(0xF514181F),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          builder: (sheetCtx) {
            return StatefulBuilder(
              builder: (ctx, setSheetState) {
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: size.height * 0.78,
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 10),
                        Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Flexible(
                          child: buildSheetBody(ctx, setSheetState),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      }
    } finally {
      if (mounted) {
        setState(() => _settingsOpen = false);
        _scheduleAutoHide();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final snapshot = ref.watch(systemPulseProvider).valueOrNull;
    final cameras = snapshot?.cameras ?? const <FrigateCameraSummary>[];

    final activeCamera = cameras.firstWhere(
      (c) => c.name == _activeCameraName,
      orElse: () => FrigateCameraSummary(name: _activeCameraName),
    );
    final ptzInfo =
        ref.watch(cameraPtzInfoProvider(activeCamera.name)).valueOrNull;
    final hasPtz = ptzInfo != null && ptzInfo.isSupported;

    // Find sibling cameras sharing the exact same upstream IP (dual-lens / multi-channel)
    final siblingCameras = (activeCamera.sourceIp != null &&
            activeCamera.sourceIp!.isNotEmpty)
        ? cameras.where((c) => c.sourceIp == activeCamera.sourceIp).toList()
        : const <FrigateCameraSummary>[];

    final cardHelper = siblingCameras.length >= 2
        ? LiveCameraCardModel(
            cameras: siblingCameras,
            activeCamera: activeCamera,
            groupIp: activeCamera.sourceIp,
            isMerged: true,
            canMergeWithSiblings: true,
          )
        : null;

    final isSnapshotDegraded =
        _activeTransport == ActiveStreamTransport.snapshot &&
            _preferredMode != LiveStreamMode.snapshot;

    final playbackButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (activeCamera.hasDualQualityStreams) ...[
          _HudPillButton(
            key: const ValueKey('hud_quality_btn'),
            label: _quality == StreamQuality.hd
                ? l10n.streamQualityHd
                : l10n.streamQualitySub,
            dotColor: _quality == StreamQuality.hd
                ? const Color(0xFF2ECC71)
                : Colors.white54,
            onTap: () {
              setState(() {
                _quality = _quality == StreamQuality.hd
                    ? StreamQuality.sub
                    : StreamQuality.hd;
                _lastFallbackReason = null;
              });
              _scheduleAutoHide();
            },
          ),
          const SizedBox(width: 8),
        ],
        _HudIconButton(
          key: const ValueKey('hud_audio_btn'),
          tooltip: _muted ? l10n.audioUnmute : l10n.audioMute,
          icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          active: !_muted,
          onTap: () {
            setState(() => _muted = !_muted);
            _scheduleAutoHide();
          },
        ),
        if (hasPtz) ...[
          const SizedBox(width: 8),
          _HudIconButton(
            key: const ValueKey('hud_ptz_btn'),
            tooltip: l10n.ptzControlsTooltip,
            icon: Icons.control_camera_rounded,
            active: _showPtz,
            onTap: () {
              final next = !_showPtz;
              setState(() => _showPtz = next);
              if (next) {
                _cancelAutoHide();
              } else {
                _scheduleAutoHide();
              }
            },
          ),
        ],
        const SizedBox(width: 8),
        _HudIconButton(
          key: const ValueKey('hud_rotate_btn'),
          tooltip: l10n.toggleOrientation,
          icon: _landscapeLocked
              ? Icons.stay_current_portrait_rounded
              : Icons.stay_current_landscape_rounded,
          onTap: _toggleOrientation,
        ),
      ],
    );

    final isForeground = ref.watch(appForegroundProvider);
    if (isForeground) {
      _wakelock.acquire(_wakelockToken);
    } else {
      _wakelock.release(_wakelockToken);
    }
    final cachedFrame = CameraLastFrameCache.get(
      activeCamera.name,
      profileId: ref.read(connectionControllerProvider).profile?.id,
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Edge-to-edge interactive pinch-to-zoom video surface
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleHudVisibility,
            child: InteractiveViewer(
              minScale: 1.0,
              maxScale: 5.0,
              child: SizedBox.expand(
                child: isForeground
                    ? AdaptiveCameraPlayer(
                        camera: activeCamera,
                        preferredMode: _preferredMode,
                        quality: _quality,
                        retryNonce: _retryNonce,
                        muted: _muted,
                        fit: BoxFit.contain,
                        snapshotHeight: 1080,
                        showLoadingOverlay: true,
                        onTransportChanged: (transport) {
                          if (!mounted || _activeTransport == transport) return;
                          setState(() => _activeTransport = transport);
                          if (_isSnapshotDegraded) {
                            _cancelAutoHide();
                          } else {
                            _scheduleAutoHide();
                          }
                        },
                        onQualityChanged: (nextQuality) {
                          if (mounted && _quality != nextQuality) {
                            setState(() => _quality = nextQuality);
                          }
                        },
                        onFallbackReason: (reason) {
                          if (mounted) {
                            setState(() => _lastFallbackReason = reason);
                          }
                        },
                      )
                    : (cachedFrame != null
                        ? Image.memory(
                            cachedFrame,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          )
                        : const SizedBox.shrink()),
              ),
            ),
          ),

          // 2. Top HUD bar (pure info + back + settings trigger)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showHud,
              child: AnimatedOpacity(
                opacity: _showHud ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedSlide(
                  offset: _showHud ? Offset.zero : const Offset(0, -0.35),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xA6000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                        child: Row(
                          children: [
                            _HudIconButton(
                              key: const ValueKey('hud_back_btn'),
                              tooltip: MaterialLocalizations.of(context)
                                  .backButtonTooltip,
                              icon: Icons.arrow_back_rounded,
                              onTap: () => Navigator.of(context).pop(),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      activeCamera.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            shadows: const [
                                              Shadow(
                                                color: Color(0x88000000),
                                                blurRadius: 6,
                                              ),
                                            ],
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _HudStatusPill(
                                    label: _transportLabel(
                                      l10n,
                                      _activeTransport,
                                    ),
                                    dotColor: _activeTransport ==
                                            ActiveStreamTransport.snapshot
                                        ? const Color(0xFFE59B2C)
                                        : const Color(0xFF2ECC71),
                                  ),
                                  if (activeCamera.activeObjectLabel !=
                                      null) ...[
                                    const SizedBox(width: 6),
                                    _HudStatusPill(
                                      label: localizeFrigateLabel(
                                        activeCamera.activeObjectLabel!,
                                        Localizations.localeOf(context),
                                      ),
                                      dotColor: const Color(0xFFF59E0B),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            _HudIconButton(
                              key: const ValueKey('hud_settings_btn'),
                              tooltip: l10n.fullscreenSettingsTooltip,
                              icon: Icons.tune_rounded,
                              active: _settingsOpen,
                              onTap: () => _openSettingsPanel(activeCamera),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // 3. Floating ONVIF PTZ Joystick & Presets Pad
          if (hasPtz && _showPtz)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              right: 16,
              bottom: _showHud ? 76 : 20,
              child: SafeArea(
                child: PtzControlPad(
                  info: ptzInfo,
                  onCommand: (cmd) {
                    ref.read(systemPulseProvider.notifier).sendPtzCommand(
                          cameraName: activeCamera.name,
                          command: cmd,
                        );
                  },
                ),
              ),
            ),

          // 4. Bottom HUD dock (lens switcher + uniform 40dp playback controls)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showHud,
              child: AnimatedOpacity(
                opacity: _showHud ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: AnimatedSlide(
                  offset: _showHud ? Offset.zero : const Offset(0, 0.35),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xB3000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSnapshotDegraded) ...[
                              _SnapshotRetryBanner(
                                key: const ValueKey('hud_snapshot_retry_banner'),
                                label: l10n.fullscreenSnapshotDegraded,
                                retryLabel: l10n.actionRetry,
                                onRetry: _retryLiveStream,
                              ),
                              const SizedBox(height: 10),
                            ],
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final lensSwitcher = cardHelper == null
                                    ? null
                                    : _HudLensSwitcher(
                                        cameras: siblingCameras,
                                        activeCameraName: activeCamera.name,
                                        labelFor: cardHelper.channelChipLabel,
                                        onSelect: (nextName) {
                                          if (nextName == _activeCameraName) {
                                            return;
                                          }
                                          setState(() {
                                            _activeCameraName = nextName;
                                            _lastFallbackReason = null;
                                          });
                                          _scheduleAutoHide();
                                          if (activeCamera.sourceIp != null) {
                                            ref
                                                .read(
                                                  cameraLayoutPreferencesProvider
                                                      .notifier,
                                                )
                                                .selectCameraInGroup(
                                                  activeCamera.sourceIp!,
                                                  nextName,
                                                );
                                          }
                                        },
                                      );

                                if (lensSwitcher == null) {
                                  final isNarrow = constraints.maxWidth < 520;
                                  return Align(
                                    alignment: isNarrow
                                        ? Alignment.center
                                        : Alignment.centerRight,
                                    child: playbackButtons,
                                  );
                                }

                                // On narrow portrait screens with multi-lens
                                // switcher, stack neatly centered so nothing
                                // ever overflows horizontally.
                                if (constraints.maxWidth < 400) {
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      lensSwitcher,
                                      const SizedBox(height: 8),
                                      playbackButtons,
                                    ],
                                  );
                                }

                                return Row(
                                  children: [
                                    Flexible(child: lensSwitcher),
                                    const SizedBox(width: 12),
                                    playbackButtons,
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleFeature(
    String cameraName,
    FrigateCameraFeature feature,
    bool enabled,
  ) async {
    final ok = await ref
        .read(systemPulseProvider.notifier)
        .toggleCameraFeature(
          cameraName: cameraName,
          feature: feature,
          enabled: enabled,
        );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.toggleFailed)),
      );
    }
  }
}

/// Uniform 40×40dp circular frosted-glass icon button used across top & bottom HUD.
class _HudIconButton extends StatelessWidget {
  const _HudIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: active ? _kHudActiveSurface : _kHudSurface,
      shape: CircleBorder(
        side: BorderSide(
          color: active ? _kHudActiveBorder : _kHudBorder,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: _kHudControlHeight,
          height: _kHudControlHeight,
          child: Center(
            child: Icon(
              icon,
              size: 20,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );

    if (tooltip == null || tooltip!.isEmpty) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// Uniform 40dp-tall capsule button matching [_HudIconButton] height & styling.
class _HudPillButton extends StatelessWidget {
  const _HudPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.dotColor,
  });

  final String label;
  final VoidCallback onTap;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _kHudSurface,
      shape: const StadiumBorder(
        side: BorderSide(color: _kHudBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: _kHudControlHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dotColor != null) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Read-only status pill in the top bar (e.g. `● MSE` or detected object).
class _HudStatusPill extends StatelessWidget {
  const _HudStatusPill({
    required this.label,
    required this.dotColor,
  });

  final String label;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: _kHudSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kHudBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Uniform 40dp-tall multi-lens channel switcher pill aligned with playback buttons.
class _HudLensSwitcher extends StatelessWidget {
  const _HudLensSwitcher({
    required this.cameras,
    required this.activeCameraName,
    required this.labelFor,
    required this.onSelect,
  });

  final List<FrigateCameraSummary> cameras;
  final String activeCameraName;
  final String Function(FrigateCameraSummary) labelFor;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: _kHudControlHeight,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _kHudSurface,
        borderRadius: BorderRadius.circular(_kHudControlHeight / 2),
        border: Border.all(color: _kHudBorder),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final cam in cameras)
              _LensSegment(
                label: labelFor(cam),
                selected: cam.name == activeCameraName,
                onTap: () => onSelect(cam.name),
              ),
          ],
        ),
      ),
    );
  }
}

class _LensSegment extends StatelessWidget {
  const _LensSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        height: _kHudControlHeight - 6,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular((_kHudControlHeight - 6) / 2),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white.withValues(alpha: 0.85),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Compact amber retry capsule shown ONLY when live video degraded to snapshot.
class _SnapshotRetryBanner extends StatelessWidget {
  const _SnapshotRetryBanner({
    super.key,
    required this.label,
    required this.retryLabel,
    required this.onRetry,
  });

  final String label;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xCC2A1E08),
      shape: StadiumBorder(
        side: BorderSide(
          color: const Color(0xFFE59B2C).withValues(alpha: 0.55),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onRetry,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Color(0xFFFBBF24),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFE59B2C),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.refresh_rounded,
                      size: 13,
                      color: Colors.black,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      retryLabel,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Secondary settings panel holding stream transport diagnostics & Frigate
/// camera runtime switches (kept off the main video HUD to prevent clutter and
/// accidental toggles).
class _FullscreenSettingsPanel extends ConsumerWidget {
  const _FullscreenSettingsPanel({
    required this.cameraName,
    required this.fallbackCamera,
    required this.preferredMode,
    required this.quality,
    required this.activeTransport,
    required this.lastFallbackReason,
    required this.modeLabel,
    required this.transportLabel,
    required this.onSelectQuality,
    required this.onSelectMode,
    required this.onReconnect,
    required this.onToggleFeature,
    required this.onClose,
  });

  final String cameraName;
  final FrigateCameraSummary fallbackCamera;
  final LiveStreamMode preferredMode;
  final StreamQuality quality;
  final ActiveStreamTransport activeTransport;
  final String? lastFallbackReason;
  final String Function(LiveStreamMode) modeLabel;
  final String Function(ActiveStreamTransport) transportLabel;
  final ValueChanged<StreamQuality> onSelectQuality;
  final ValueChanged<LiveStreamMode> onSelectMode;
  final VoidCallback onReconnect;
  final void Function(FrigateCameraFeature feature, bool enabled) onToggleFeature;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final liveCameras =
        ref.watch(systemPulseProvider).valueOrNull?.cameras ??
            const <FrigateCameraSummary>[];
    final currentCam = liveCameras.firstWhere(
      (c) => c.name == cameraName,
      orElse: () => fallbackCamera,
    );

    final darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF3B6084),
        brightness: Brightness.dark,
      ),
    );

    return Theme(
      data: darkTheme,
      child: Builder(
        builder: (themedCtx) {
          final colorScheme = Theme.of(themedCtx).colorScheme;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.fullscreenSettingsTooltip,
                            style: Theme.of(themedCtx)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${currentCam.name} · ${l10n.fullscreenActiveLinkLabel}: ${transportLabel(activeTransport)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(themedCtx)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.65),
                                ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Section 1: Video Stream settings
                Text(
                  l10n.fullscreenStreamSection,
                  style: Theme.of(themedCtx).textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                ),
                const SizedBox(height: 10),

                if (currentCam.hasDualQualityStreams) ...[
                  Row(
                    children: [
                      Text(
                        l10n.fullscreenQualityLabel,
                        style: Theme.of(themedCtx).textTheme.bodyMedium?.copyWith(
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                      ),
                      const Spacer(),
                      SegmentedButton<StreamQuality>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        segments: [
                          ButtonSegment<StreamQuality>(
                            value: StreamQuality.hd,
                            label: Text(l10n.streamQualityHd),
                          ),
                          ButtonSegment<StreamQuality>(
                            value: StreamQuality.sub,
                            label: Text(l10n.streamQualitySub),
                          ),
                        ],
                        selected: {quality},
                        onSelectionChanged: (sel) {
                          if (sel.isNotEmpty) onSelectQuality(sel.first);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],

                Text(
                  l10n.fullscreenTransportLabel,
                  style: Theme.of(themedCtx).textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in LiveStreamMode.values)
                      ChoiceChip(
                        label: Text(modeLabel(mode)),
                        selected: preferredMode == mode,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => onSelectMode(mode),
                      ),
                  ],
                ),

                if (lastFallbackReason != null &&
                    lastFallbackReason!.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x33E59B2C),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0x66E59B2C),
                      ),
                    ),
                    child: Text(
                      lastFallbackReason!,
                      style: Theme.of(themedCtx).textTheme.bodySmall?.copyWith(
                            color: const Color(0xFFFDE68A),
                          ),
                    ),
                  ),
                ],

                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: onReconnect,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.fullscreenReconnectStream),
                ),

                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Divider(height: 1, color: _kHudBorder),
                ),

                // Section 2: Frigate Camera Runtime Switches
                Text(
                  l10n.fullscreenCameraSwitchesSection,
                  style: Theme.of(themedCtx).textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                ),
                const SizedBox(height: 8),
                CameraFeatureSwitchList(
                  camera: currentCam,
                  showMotion: true,
                  showDescriptions: true,
                  onToggle: onToggleFeature,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
