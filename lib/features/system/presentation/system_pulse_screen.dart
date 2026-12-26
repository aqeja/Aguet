import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/window_size.dart';
import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../cameras/presentation/widgets/camera_feature_switches.dart';
import '../../settings/presentation/widgets/connection_status_pill.dart';
import '../application/system_pulse_controller.dart';

class SystemPulseScreen extends ConsumerWidget {
  const SystemPulseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionControllerProvider);
    final pulseAsync = ref.watch(systemPulseProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.systemPulseTitle),
        actions: [
          const ConnectionStatusPill(),
          IconButton(
            tooltip: l10n.actionRefresh,
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.read(systemPulseProvider.notifier).refresh(),
          ),
        ],
      ),
      body: !connection.isConnected
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.monitor_heart_outlined,
                        size: 56,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.systemNoConnection,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                      if (connection.errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          connection.errorMessage!,
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: colorScheme.error,
                                  ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () => context.push('/settings/servers'),
                        icon: const Icon(Icons.dns_outlined),
                        label: Text(l10n.liveManageServers),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : pulseAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 48,
                        color: colorScheme.error,
                      ),
                      const SizedBox(height: 12),
                      Text(err.toString(), textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () =>
                            ref.read(systemPulseProvider.notifier).refresh(),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(l10n.actionRetry),
                      ),
                    ],
                  ),
                ),
              ),
              data: (snapshot) {
                if (snapshot == null) {
                  return Center(child: Text(l10n.systemNoConnection));
                }

                final telemetryPane = _TelemetryColumn(
                  connection: connection,
                  snapshot: snapshot,
                );
                final camerasPane = _CamerasControlColumn(
                  cameras: snapshot.cameras,
                  onToggle: (cameraName, feature, value) async {
                    final ok = await ref
                        .read(systemPulseProvider.notifier)
                        .toggleCameraFeature(
                          cameraName: cameraName,
                          feature: feature,
                          enabled: value,
                        );
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(l10n.toggleFailed)),
                      );
                    }
                  },
                );

                if (context.isExpanded) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: AdaptiveTwoPane(
                      primary: SingleChildScrollView(child: telemetryPane),
                      secondary: SingleChildScrollView(child: camerasPane),
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(systemPulseProvider.notifier).refresh(),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      telemetryPane,
                      const SizedBox(height: 16),
                      camerasPane,
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _TelemetryColumn extends StatelessWidget {
  const _TelemetryColumn({
    required this.connection,
    required this.snapshot,
  });

  final ActiveConnectionState connection;
  final FrigateSystemSnapshot snapshot;

  Color _loadColor(double ratio, bool isDark) {
    if (ratio >= 0.85) {
      return isDark ? const Color(0xFFFF6B6B) : const Color(0xFFD32F2F);
    }
    if (ratio >= 0.60) {
      return isDark ? const Color(0xFFFFB74D) : const Color(0xFFD97706);
    }
    return isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
  }

  Color _inferenceColor(double ms, bool isDark) {
    if (ms >= 120) {
      return isDark ? const Color(0xFFFF6B6B) : const Color(0xFFD32F2F);
    }
    if (ms >= 40) {
      return isDark ? const Color(0xFFFFB74D) : const Color(0xFFD97706);
    }
    return isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cpu = snapshot.systemCpuPercent;
    final mem = snapshot.systemMemPercent;
    final primaryDetector =
        snapshot.detectors.isNotEmpty ? snapshot.detectors.first : null;
    final inferenceMs = primaryDetector?.inferenceSpeedMs;
    final latencyMs = connection.probeLatencyMs;

    final offlineCount =
        snapshot.cameras.where((c) => !c.enabled || c.cameraFps <= 0).length;
    final totalCams = snapshot.cameras.length;
    final onlineCams = totalCams - offlineCount;
    final allOffline = totalCams > 0 && onlineCams == 0;
    final partialOffline = offlineCount > 0 && onlineCams > 0;

    final isElevated =
        (cpu != null && cpu >= 80) ||
        (mem != null && mem >= 85) ||
        (inferenceMs != null && inferenceMs >= 150);

    final Color heroAccent;
    final IconData heroIcon;
    final String heroTitle;

    if (allOffline) {
      heroAccent = isDark ? const Color(0xFFF87171) : const Color(0xFFC62828);
      heroIcon = Icons.videocam_off_rounded;
      heroTitle = l10n.systemAllOfflineTitle;
    } else if (partialOffline) {
      heroAccent = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
      heroIcon = Icons.warning_amber_rounded;
      heroTitle = l10n.systemPartialOfflineTitle;
    } else if (isElevated) {
      heroAccent = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
      heroIcon = Icons.speed_rounded;
      heroTitle = l10n.systemElevatedTitle;
    } else {
      heroAccent = isDark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A);
      heroIcon = Icons.verified_rounded;
      heroTitle = l10n.systemHealthyTitle;
    }

    final routeText = connection.routeMode == ActiveRouteMode.lan
        ? l10n.statusLan
        : l10n.statusWan;

    // Separate primary disk partitions from memory tmpfs caches & deduplicate
    // shared mount points (e.g. /media/frigate/recordings & /clips on same disk)
    final diskVolumes = <FrigateStorageStat>[];
    final cacheVolumes = <FrigateStorageStat>[];
    for (final v in snapshot.storage) {
      final isCache =
          v.mount.startsWith('/tmp') || v.mount.startsWith('/dev/shm');
      if (isCache) {
        cacheVolumes.add(v);
      } else {
        final dup = diskVolumes.any(
          (existing) =>
              (existing.totalMb - v.totalMb).abs() < 128 &&
              (existing.usedMb - v.usedMb).abs() < 128,
        );
        if (!dup) diskVolumes.add(v);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Calm, objective Health Status Hero Banner (aggregate metrics only —
        // never embeds variable-length camera names that break layout).
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                heroAccent.withValues(alpha: isDark ? 0.14 : 0.09),
                colorScheme.surfaceContainerLow,
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: heroAccent.withValues(alpha: isDark ? 0.34 : 0.28),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: heroAccent.withValues(alpha: isDark ? 0.20 : 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  heroIcon,
                  color: heroAccent,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heroTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '$routeText · $onlineCams/$totalCams ${l10n.camerasOnline}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                        if (offlineCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: heroAccent.withValues(
                                alpha: isDark ? 0.20 : 0.13,
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              l10n.systemOfflineCountChip(offlineCount),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: heroAccent,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 11,
                                  ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: colorScheme.surface.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _formatUptime(snapshot.uptimeSeconds),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. 2x2 Core Performance Dashboard Grid
        Row(
          children: [
            Expanded(
              child: _DashboardGaugeCard(
                icon: Icons.developer_board_rounded,
                label: l10n.systemCpuLabel,
                value: cpu != null ? '${cpu.toStringAsFixed(1)}%' : '—',
                accent: cpu != null
                    ? _loadColor(cpu / 100.0, isDark)
                    : colorScheme.primary,
                progress: cpu != null ? (cpu / 100.0).clamp(0.0, 1.0) : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _DashboardGaugeCard(
                icon: Icons.memory_rounded,
                label: l10n.systemMemoryLabel,
                value: mem != null ? '${mem.toStringAsFixed(1)}%' : '—',
                accent: mem != null
                    ? _loadColor(mem / 100.0, isDark)
                    : colorScheme.secondary,
                progress: mem != null ? (mem / 100.0).clamp(0.0, 1.0) : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _DashboardGaugeCard(
                icon: Icons.auto_awesome_rounded,
                label: l10n.systemInferenceLabel,
                value: inferenceMs != null
                    ? '${inferenceMs.toStringAsFixed(1)} ms'
                    : '—',
                subtitle: primaryDetector?.name,
                accent: inferenceMs != null
                    ? _inferenceColor(inferenceMs, isDark)
                    : colorScheme.tertiary,
                progress: inferenceMs != null
                    ? (inferenceMs / 200.0).clamp(0.05, 1.0)
                    : null,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _DashboardGaugeCard(
                icon: connection.routeMode == ActiveRouteMode.lan
                    ? Icons.lan_outlined
                    : Icons.public_rounded,
                label: l10n.systemLatencyLabel,
                value: latencyMs != null ? '$latencyMs ms' : '—',
                subtitle: routeText,
                accent: isDark
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF1D4ED8),
                progress: latencyMs != null
                    ? (latencyMs / 300.0).clamp(0.05, 1.0)
                    : null,
              ),
            ),
          ],
        ),

        // Additional detectors (if >1 detector configured)
        if (snapshot.detectors.length > 1) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.systemDetectorsSection,
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  for (final det in snapshot.detectors)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 16,
                            color: _inferenceColor(det.inferenceSpeedMs, isDark),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(det.name)),
                          Text(
                            '${det.inferenceSpeedMs.toStringAsFixed(1)} ms',
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  color: _inferenceColor(
                                    det.inferenceSpeedMs,
                                    isDark,
                                  ),
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 14),

        // 3. Deduplicated Storage Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.storage_rounded,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.systemStorageSection,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (snapshot.storage.isEmpty)
                  Text(
                    l10n.systemNoStorage,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  )
                else ...[
                  for (final vol in diskVolumes) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            diskVolumes.length == 1
                                ? l10n.systemPrimaryStorage
                                : vol.mount,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '${l10n.systemFreeSpace} ${_formatMb(vol.freeMb)}',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(
                                color: _loadColor(vol.usedRatio, isDark),
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: vol.usedRatio,
                        minHeight: 7,
                        color: _loadColor(vol.usedRatio, isDark),
                        backgroundColor:
                            colorScheme.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          '${_formatMb(vol.usedMb)} / ${_formatMb(vol.totalMb)}',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                        const Spacer(),
                        Text(
                          '${(vol.usedRatio * 100).round()}%',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (cacheVolumes.isNotEmpty) ...[
                    Divider(
                      height: 16,
                      color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                    Text(
                      l10n.systemMemoryCache,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (int i = 0; i < cacheVolumes.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHighest
                                    .withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cacheVolumes[i].mount,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          fontFamily: 'monospace',
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${_formatMb(cacheVolumes[i].usedMb)} / ${_formatMb(cacheVolumes[i].totalMb)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 4. Low-priority Metadata Footer (Frigate version & host URL)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Frigate ${snapshot.version}'
                  '${connection.activeBaseUrl != null ? " · ${connection.activeBaseUrl}" : ""}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.78),
                      ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _formatUptime(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (d > 0) return '${d}d ${h}h ${m}m';
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  static String _formatMb(double mb) {
    if (mb >= 1024 * 1024) {
      return '${(mb / (1024 * 1024)).toStringAsFixed(2)} TB';
    }
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(1)} GB';
    }
    return '${mb.toStringAsFixed(0)} MB';
  }
}

class _DashboardGaugeCard extends StatelessWidget {
  const _DashboardGaugeCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
    this.subtitle,
    this.progress,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color accent;
  final String? subtitle;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 17, color: accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress ?? 0,
                minHeight: 4,
                color: accent,
                backgroundColor: colorScheme.surfaceContainerHighest,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CamerasControlColumn extends StatelessWidget {
  const _CamerasControlColumn({
    required this.cameras,
    required this.onToggle,
  });

  final List<FrigateCameraSummary> cameras;
  final Future<void> Function(
    String cameraName,
    FrigateCameraFeature feature,
    bool value,
  ) onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.systemCamerasSection,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            if (cameras.isEmpty)
              Text(
                l10n.liveNoCameras,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              )
            else
              for (int i = 0; i < cameras.length; i++) ...[
                Builder(
                  builder: (context) {
                    final cam = cameras[i];
                    final isOnline = cam.enabled && cam.cameraFps > 0;
                    final isDark =
                        Theme.of(context).brightness == Brightness.dark;
                    final offlineAccent = isDark
                        ? const Color(0xFFFBBF24)
                        : const Color(0xFFB45309);
                    final onlineAccent = isDark
                        ? const Color(0xFF4ADE80)
                        : const Color(0xFF15803D);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              isOnline
                                  ? Icons.videocam_rounded
                                  : Icons.videocam_off_rounded,
                              size: 18,
                              color: isOnline
                                  ? colorScheme.primary
                                  : offlineAccent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                cam.name,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (isOnline)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: onlineAccent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${cam.cameraFps.toStringAsFixed(1)} fps',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: onlineAccent,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: offlineAccent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  l10n.systemCameraOfflineBadge,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: offlineAccent,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                          ],
                        ),
                        if (!isOnline) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: offlineAccent.withValues(
                                alpha: isDark ? 0.14 : 0.08,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: offlineAccent.withValues(alpha: 0.28),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.error_outline_rounded,
                                  size: 16,
                                  color: offlineAccent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    l10n.systemCameraOfflineHint,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: offlineAccent,
                                          height: 1.3,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        CameraFeatureSwitchList(
                          camera: cam,
                          showMotion: true,
                          compact: true,
                          enabled: isOnline,
                          onToggle: (feature, enabled) =>
                              onToggle(cam.name, feature, enabled),
                        ),
                      ],
                    );
                  },
                ),
                if (i < cameras.length - 1) const Divider(height: 24),
              ],
          ],
        ),
      ),
    );
  }
}
