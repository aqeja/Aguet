import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/models/connection_state.dart';
import '../../../../core/models/frigate_models.dart';
import '../../../../l10n/app_localizations.dart';

/// Can be overridden to `false` in widget tests so `pumpAndSettle()` never
/// blocks on the ambient breathing beacon or shimmer animations.
final enableAmbientAnimationsProvider = Provider<bool>((ref) => true);

/// Ultra-slim (~42dp) adaptive status & precision telemetry strip at the top of
/// the Live View.
///
/// Maintains identical container geometry across all connection phases
/// (`syncing` -> `connected` -> `offline` / `authError` / `untrustedCert`) so
/// cold starts and transient reconnects have zero vertical layout shift.
class LiveTelemetryStrip extends ConsumerWidget {
  const LiveTelemetryStrip({
    super.key,
    required this.connection,
    required this.snapshot,
    required this.onTap,
    this.onTapNetwork,
    this.isSyncing = false,
    this.cachedCameraCount = 0,
    this.onRetry,
    this.onVerifyCert,
  });

  final ActiveConnectionState connection;
  final FrigateSystemSnapshot? snapshot;
  final VoidCallback onTap;
  final VoidCallback? onTapNetwork;
  final bool isSyncing;
  final int cachedCameraCount;
  final VoidCallback? onRetry;
  final VoidCallback? onVerifyCert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final animateAmbient = ref.watch(enableAmbientAnimationsProvider);

    final bool showSyncing = isSyncing ||
        connection.routeMode == ActiveRouteMode.probing ||
        (connection.isConnected && snapshot == null);
    final bool showDisconnected = !showSyncing && !connection.isConnected;

    final Widget child;
    if (showSyncing) {
      child = _SyncingStripContent(
        key: const ValueKey('telemetry_syncing'),
        cachedCameraCount: cachedCameraCount,
        animateAmbient: animateAmbient,
        onTap: onTapNetwork ?? () => context.push('/settings/servers'),
      );
    } else if (showDisconnected) {
      child = _DisconnectedStripContent(
        key: ValueKey(
          'telemetry_disconnected_${connection.authStatus.name}_${connection.routeMode.name}',
        ),
        connection: connection,
        onTapManage: onTapNetwork ?? () => context.push('/settings/servers'),
        onRetry: onRetry,
        onVerifyCert: onVerifyCert,
      );
    } else {
      child = _ConnectedStripContent(
        key: const ValueKey('telemetry_connected'),
        connection: connection,
        snapshot: snapshot,
        animateAmbient: animateAmbient,
        onTap: onTap,
        onTapNetwork: onTapNetwork ?? () => context.push('/settings/servers'),
      );
    }

    if (!animateAmbient) return child;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }
}

class _SyncingStripContent extends StatelessWidget {
  const _SyncingStripContent({
    super.key,
    required this.cachedCameraCount,
    required this.animateAmbient,
    required this.onTap,
  });

  final int cachedCameraCount;
  final bool animateAmbient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final detailText = cachedCameraCount > 0
        ? l10n.liveSyncingCameras(cachedCameraCount)
        : l10n.liveSyncingCameraConfig;

    return Material(
      key: const ValueKey('telemetry_syncing_strip'),
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              colorScheme.surfaceContainerHigh,
              Color.alphaBlend(
                colorScheme.primaryContainer.withValues(alpha: 0.24),
                colorScheme.surfaceContainerHigh,
              ),
            ],
          ),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.65),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 42),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(11, 8, 10, 10),
                  child: Row(
                    children: [
                      _PulseBeacon(
                        color: colorScheme.primary,
                        animate: animateAmbient,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: l10n.liveConnecting,
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              TextSpan(
                                text: ' · $detailText',
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 2.5,
                child: animateAmbient
                    ? LinearProgressIndicator(
                        minHeight: 2.5,
                        color: colorScheme.primary,
                        backgroundColor:
                            colorScheme.primary.withValues(alpha: 0.14),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.32),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DisconnectedStripContent extends StatelessWidget {
  const _DisconnectedStripContent({
    super.key,
    required this.connection,
    required this.onTapManage,
    this.onRetry,
    this.onVerifyCert,
  });

  final ActiveConnectionState connection;
  final VoidCallback onTapManage;
  final VoidCallback? onRetry;
  final VoidCallback? onVerifyCert;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final isUntrusted = connection.authStatus == AuthStatus.untrustedCert &&
        connection.pendingCert != null;
    final isAuthError = connection.authStatus == AuthStatus.unauthenticated;

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    final Color actionBg;
    final Color actionFg;
    final IconData icon;
    final String primaryLabel;
    final String? secondaryLabel;

    if (isUntrusted) {
      bgColor = Color.alphaBlend(
        colorScheme.tertiaryContainer.withValues(alpha: 0.78),
        colorScheme.surfaceContainerHigh,
      );
      borderColor = colorScheme.tertiary.withValues(alpha: 0.45);
      fgColor = colorScheme.onTertiaryContainer;
      actionBg = colorScheme.tertiary;
      actionFg = colorScheme.onTertiary;
      icon = Icons.gpp_maybe_outlined;
      primaryLabel = l10n.statusUntrustedCert;
      secondaryLabel = null;
    } else {
      bgColor = Color.alphaBlend(
        colorScheme.errorContainer.withValues(alpha: 0.72),
        colorScheme.surfaceContainerHigh,
      );
      borderColor = colorScheme.error.withValues(alpha: 0.4);
      fgColor = colorScheme.onErrorContainer;
      actionBg = colorScheme.error;
      actionFg = colorScheme.onError;
      icon = isAuthError
          ? Icons.lock_outline_rounded
          : Icons.wifi_off_rounded;
      primaryLabel =
          isAuthError ? l10n.statusAuthRequired : l10n.statusOffline;
      secondaryLabel = isAuthError
          ? l10n.liveManageServers
          : l10n.liveOfflineBanner;
    }

    return Material(
      key: const ValueKey('telemetry_offline_strip'),
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: bgColor,
          border: Border.all(color: borderColor),
        ),
        child: InkWell(
          onTap: isUntrusted ? (onVerifyCert ?? onTapManage) : onTapManage,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 42),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: fgColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: primaryLabel,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: fgColor,
                            ),
                          ),
                          if (secondaryLabel != null)
                            TextSpan(
                              text: ' · $secondaryLabel',
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                                color: fgColor.withValues(alpha: 0.84),
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (isUntrusted && onVerifyCert != null) ...[
                    const SizedBox(width: 8),
                    _StripInlineActionChip(
                      key: const ValueKey('telemetry_verify_btn'),
                      label: l10n.actionTrust,
                      background: actionBg,
                      foreground: actionFg,
                      onTap: onVerifyCert!,
                    ),
                  ] else if (onRetry != null) ...[
                    const SizedBox(width: 8),
                    _StripInlineActionChip(
                      key: const ValueKey('telemetry_retry_btn'),
                      label: l10n.actionRetry,
                      background: actionBg,
                      foreground: actionFg,
                      onTap: onRetry!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StripInlineActionChip extends StatelessWidget {
  const _StripInlineActionChip({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      ),
    );
  }
}

class _ConnectedStripContent extends StatelessWidget {
  const _ConnectedStripContent({
    super.key,
    required this.connection,
    required this.snapshot,
    required this.animateAmbient,
    required this.onTap,
    required this.onTapNetwork,
  });

  final ActiveConnectionState connection;
  final FrigateSystemSnapshot? snapshot;
  final bool animateAmbient;
  final VoidCallback onTap;
  final VoidCallback onTapNetwork;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cameras = snapshot?.cameras ?? const <FrigateCameraSummary>[];
    final onlineCams =
        cameras.where((c) => c.enabled && c.cameraFps > 0).length;
    final totalCams = cameras.length;
    final hasOfflineCams = totalCams > 0 && onlineCams < totalCams;
    final allOfflineCams = totalCams > 0 && onlineCams == 0;

    final primaryDetector = snapshot != null && snapshot!.detectors.isNotEmpty
        ? snapshot!.detectors.first
        : null;
    final inferenceMs = primaryDetector?.inferenceSpeedMs;
    final cpu = snapshot?.systemCpuPercent;
    final mem = snapshot?.systemMemPercent;

    final isLan = connection.routeMode == ActiveRouteMode.lan;
    final latencyText = connection.probeLatencyMs != null
        ? '${connection.probeLatencyMs}ms'
        : null;

    final healthColor = _resolveHealthColor(
      colorScheme,
      inferenceMs: inferenceMs,
      cpuPercent: cpu,
      memPercent: mem,
      hasOfflineCams: hasOfflineCams,
      allOfflineCams: allOfflineCams,
    );
    final warnColor =
        isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

    final metricWidgets = <Widget>[
      // 1. Online cameras
      Tooltip(
        message: l10n.navCameras,
        child: _IconMetric(
          icon: hasOfflineCams
              ? Icons.videocam_off_rounded
              : Icons.videocam_rounded,
          value: totalCams > 0 ? '$onlineCams/$totalCams' : '0',
          iconColor: hasOfflineCams ? warnColor : colorScheme.primary,
          valueColor: hasOfflineCams ? warnColor : null,
        ),
      ),

      // 2. Network route icon + latency (taps to Server Profiles)
      Tooltip(
        message: isLan ? l10n.statusLan : l10n.statusWan,
        child: Material(
          key: const ValueKey('telemetry_network_pill'),
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTapNetwork,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isLan ? Icons.lan_outlined : Icons.public_rounded,
                    size: 14,
                    color: isLan ? colorScheme.primary : colorScheme.secondary,
                  ),
                  if (latencyText != null) ...[
                    const SizedBox(width: 3),
                    Text(
                      latencyText,
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                            color: colorScheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),

      // 3. AI inference latency
      if (inferenceMs != null)
        Tooltip(
          message: l10n.systemInferenceLabel,
          child: _IconMetric(
            icon: Icons.auto_awesome_rounded,
            value: '${inferenceMs.round()}ms',
            iconColor: _inferenceColor(colorScheme, isDark, inferenceMs),
            valueColor: _inferenceColor(colorScheme, isDark, inferenceMs),
          ),
        ),

      // 4. CPU load
      if (cpu != null)
        Tooltip(
          message: l10n.systemCpuLabel,
          child: _IconMetric(
            icon: Icons.memory_rounded,
            value: '${cpu.round()}%',
            iconColor: _loadColor(colorScheme, isDark, cpu, warn: 75, high: 90),
            valueColor: cpu >= 75
                ? _loadColor(colorScheme, isDark, cpu, warn: 75, high: 90)
                : null,
          ),
        ),

      // 5. RAM usage
      if (mem != null)
        Tooltip(
          message: l10n.systemMemoryLabel,
          child: _IconMetric(
            icon: Icons.developer_board_rounded,
            value: '${mem.round()}%',
            iconColor: _loadColor(colorScheme, isDark, mem, warn: 80, high: 90),
            valueColor: mem >= 80
                ? _loadColor(colorScheme, isDark, mem, warn: 80, high: 90)
                : null,
          ),
        ),
    ];

    final separatedChildren = <Widget>[];
    for (int i = 0; i < metricWidgets.length; i++) {
      separatedChildren.add(metricWidgets[i]);
      if (i < metricWidgets.length - 1) {
        separatedChildren.add(const _HairlineDivider());
      }
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              colorScheme.surfaceContainerHigh,
              Color.alphaBlend(
                colorScheme.primaryContainer.withValues(alpha: 0.24),
                colorScheme.surfaceContainerHigh,
              ),
            ],
          ),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.65),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 42),
            child: Padding(
              padding: const EdgeInsets.only(left: 11, right: 8),
              child: Row(
                children: [
                  _PulseBeacon(
                    color: healthColor,
                    animate: animateAmbient,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: constraints.maxWidth,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: separatedChildren,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Color _resolveHealthColor(
    ColorScheme scheme, {
    double? inferenceMs,
    double? cpuPercent,
    double? memPercent,
    bool hasOfflineCams = false,
    bool allOfflineCams = false,
  }) {
    if (allOfflineCams ||
        (inferenceMs != null && inferenceMs > 150) ||
        (cpuPercent != null && cpuPercent > 90) ||
        (memPercent != null && memPercent > 92)) {
      return scheme.error;
    }
    if (hasOfflineCams ||
        (inferenceMs != null && inferenceMs > 40) ||
        (cpuPercent != null && cpuPercent > 75) ||
        (memPercent != null && memPercent > 80)) {
      return const Color(0xFFE59B2C);
    }
    return const Color(0xFF28B463);
  }

  static Color _inferenceColor(ColorScheme scheme, bool isDark, double ms) {
    if (ms > 150) return scheme.error;
    if (ms > 40) {
      return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    }
    return scheme.onSurfaceVariant;
  }

  static Color _loadColor(
    ColorScheme scheme,
    bool isDark,
    double percent, {
    required double warn,
    required double high,
  }) {
    if (percent >= high) return scheme.error;
    if (percent >= warn) {
      return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
    }
    return scheme.onSurfaceVariant;
  }
}

class _IconMetric extends StatelessWidget {
  const _IconMetric({
    required this.icon,
    required this.value,
    required this.iconColor,
    this.valueColor,
  });

  final IconData icon;
  final String value;
  final Color iconColor;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: iconColor),
        const SizedBox(width: 3),
        Text(
          value,
          maxLines: 1,
          softWrap: false,
          style: textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 12,
            color: valueColor ?? Theme.of(context).colorScheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _HairlineDivider extends StatelessWidget {
  const _HairlineDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        height: 13,
        width: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context)
                .colorScheme
                .outlineVariant
                .withValues(alpha: 0.55),
          ),
        ),
      ),
    );
  }
}

class _PulseBeacon extends StatefulWidget {
  const _PulseBeacon({
    required this.color,
    required this.animate,
  });

  final Color color;
  final bool animate;

  @override
  State<_PulseBeacon> createState() => _PulseBeaconState();
}

class _PulseBeaconState extends State<_PulseBeacon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.animate) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _PulseBeacon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate) {
      return Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        return SizedBox(
          width: 15,
          height: 15,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 9 + (t * 6),
                height: 9 + (t * 6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: 0.28 * (1 - t * 0.65)),
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
