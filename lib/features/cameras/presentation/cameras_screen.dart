import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/frigate_config_models.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../live/presentation/live_screen.dart'
    show cameraSnapshotBytesProvider;
import '../../live/streaming/live_snapshot_view.dart';
import '../../settings/presentation/server_profiles_screen.dart';
import '../../system/application/system_pulse_controller.dart';
import '../data/onvif_discovery.dart';
import 'add_camera_sheet.dart';
import 'widgets/camera_feature_switches.dart';

/// Overridable ONVIF scanner hook for deterministic widget tests.
final onvifDiscoveryFnProvider =
    Provider<Future<List<DiscoveredOnvifCamera>> Function()>(
  (ref) => () => discoverLanOnvifCameras(),
);

/// Camera Management screen:
/// 1. Top — Add New Camera card (LAN ONVIF Scan + Manual RTSP on a balanced row).
/// 2. Below — Connected Cameras list, each with a static latest-frame preview
///    thumbnail (tap to open Fullscreen live player) and self-explanatory
///    Material 3 Switch rows for Motion / AI Detection / Recordings / Snapshots.
class CamerasScreen extends ConsumerStatefulWidget {
  const CamerasScreen({super.key});

  @override
  ConsumerState<CamerasScreen> createState() => _CamerasScreenState();
}

class _CamerasScreenState extends ConsumerState<CamerasScreen> {
  bool _scanning = false;
  bool _hasScanned = false;
  List<DiscoveredOnvifCamera> _discovered = const [];

  Future<void> _scanOnvif() async {
    setState(() {
      _scanning = true;
      _hasScanned = true;
    });
    final scanner = ref.read(onvifDiscoveryFnProvider);
    final results = await scanner();
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _discovered = results;
    });
  }

  Future<void> _openAddWizard({DiscoveredOnvifCamera? discovered}) async {
    final saved = await showAddCameraWizardSheet(
      context,
      discovered: discovered,
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.cameraWizardSaved)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final connection = ref.watch(connectionControllerProvider);
    final snapshot = ref.watch(systemPulseProvider).valueOrNull;
    final cameras = snapshot?.cameras ?? const <FrigateCameraSummary>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.camerasTitle),
      ),
      body: !connection.isConnected
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.videocam_off_outlined,
                        size: 48,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l10n.camerasOnboardingTitle,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.camerasOnboardingDesc,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: connection.profile != null
                            ? () => ref
                                .read(connectionControllerProvider.notifier)
                                .reconnect()
                            : () => showServerProfileEditorSheet(context),
                        icon: Icon(
                          connection.profile != null
                              ? Icons.refresh_rounded
                              : Icons.add_rounded,
                          size: 18,
                        ),
                        label: Text(
                          connection.profile != null
                              ? l10n.actionRetry
                              : l10n.liveAddServerCta,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () =>
                  ref.read(systemPulseProvider.notifier).refresh(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  // Section 1 (Top): Add New Camera (LAN ONVIF Scan + Manual RTSP)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.add_a_photo_outlined,
                                  color: colorScheme.onPrimaryContainer,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.camerasDiscoverSectionTitle,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      l10n.camerasDiscoverSectionDesc,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                            height: 1.4,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  onPressed: _scanning ? null : _scanOnvif,
                                  icon: _scanning
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.radar_rounded,
                                          size: 18,
                                        ),
                                  label: Text(
                                    _scanning
                                        ? l10n.camerasScanning
                                        : l10n.camerasScanOnvif,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _openAddWizard(),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: Text(
                                    l10n.camerasManualAddAction,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_hasScanned && !_scanning) ...[
                            const Divider(height: 24),
                            if (_discovered.isEmpty)
                              Text(
                                l10n.camerasScanEmpty,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                              )
                            else ...[
                              Text(
                                '${l10n.camerasDiscoveredTitle} (${_discovered.length})',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelLarge
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 10),
                              for (final dev in _discovered) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: colorScheme.outlineVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.videocam_outlined,
                                        size: 20,
                                        color: colorScheme.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              dev.displayTitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            Text(
                                              '${dev.ip}:${dev.onvifPort}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                    fontFamily: 'monospace',
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      FilledButton.tonal(
                                        onPressed: () => _openAddWizard(
                                          discovered: dev,
                                        ),
                                        child: Text(l10n.camerasAdoptAction),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Section 2: Connected Cameras
                  _SectionHeader(
                    title: l10n.camerasConfiguredTitle,
                    count: cameras.length,
                  ),
                  const SizedBox(height: 10),
                  if (cameras.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          l10n.liveNoCameras,
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    for (final cam in cameras) ...[
                      _ConfiguredCameraCard(camera: cam),
                      const SizedBox(height: 12),
                    ],
                ],
              ),
            ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurfaceVariant,
              ),
        ),
        if (count != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
              color: colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ConfiguredCameraCard extends ConsumerWidget {
  const _ConfiguredCameraCard({required this.camera});

  final FrigateCameraSummary camera;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final isOnline = camera.enabled && camera.cameraFps > 0;
    final codec = camera.hdIsHevc ? 'H.265' : 'H.264';
    final metaParts = <String>[
      isOnline ? l10n.camerasOnline : l10n.camerasOffline,
      if (camera.sourceIp != null) camera.sourceIp!,
      codec,
      if (isOnline) '${camera.cameraFps.toStringAsFixed(1)} fps',
    ];

    // Fetch a single static latest frame (epoch=0, no continuous polling) so
    // the user immediately recognizes which angle/location each camera covers.
    final cachedBytes = CameraLastFrameCache.get(camera.name);
    final snapshotAsync = ref.watch(
      cameraSnapshotBytesProvider((camera.name, 0, 360, null, false)),
    );
    final thumbBytes = snapshotAsync.valueOrNull ?? cachedBytes;

    void openFullscreen() {
      context.push('/live/player/${Uri.encodeComponent(camera.name)}');
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Tappable header: 16:9 static preview thumbnail + Name & Status
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: openFullscreen,
              child: Row(
                children: [
                  // Compact 16:9 latest-frame thumbnail (tap -> Fullscreen live)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 108,
                      height: 62,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: colorScheme.surfaceContainerHighest,
                            child: thumbBytes != null
                                ? Image.memory(
                                    thumbBytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  )
                                : Center(
                                    child: Icon(
                                      Icons.videocam_outlined,
                                      size: 22,
                                      color: colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.55),
                                    ),
                                  ),
                          ),
                          // Subtle status dot top-left
                          Positioned(
                            top: 5,
                            left: 5,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isOnline
                                    ? const Color(0xFF2ECC71)
                                    : const Color(0xFF95A5A6),
                                border: Border.all(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  width: 1,
                                ),
                              ),
                            ),
                          ),
                          // Subtle fullscreen/play cue bottom-right
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.56),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(
                                Icons.fullscreen_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          camera.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (!isOnline) ...[
              Builder(
                builder: (ctx) {
                  final isDark = Theme.of(ctx).brightness == Brightness.dark;
                  final warnColor = isDark
                      ? const Color(0xFFFBBF24)
                      : const Color(0xFFB45309);
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: warnColor.withValues(alpha: isDark ? 0.14 : 0.09),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: warnColor.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: warnColor,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            l10n.systemCameraOfflineHint,
                            style:
                                Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                      color: warnColor,
                                      height: 1.3,
                                    ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
            Divider(
              height: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 2),
            // Self-explanatory Material 3 Switch controls (disabled while offline)
            CameraFeatureSwitchList(
              camera: camera,
              showMotion: true,
              showDescriptions: true,
              compact: true,
              enabled: isOnline,
              onToggle: (feature, enabled) {
                ref.read(systemPulseProvider.notifier).toggleCameraFeature(
                      cameraName: camera.name,
                      feature: feature,
                      enabled: enabled,
                    );
              },
            ),
          ],
        ),
      ),
    );
  }
}
