import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/camera_grouping.dart';
import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/storage/home_snapshot_cache.dart';
import '../../../core/system/app_lifecycle.dart';
import '../../../core/system/screen_wakelock.dart';
import '../../../core/widgets/aguet_brand_icon.dart';
import '../../../l10n/app_localizations.dart';
import '../../cameras/presentation/widgets/camera_feature_switches.dart';
import '../../events/presentation/widgets/event_object_badge.dart';
import '../../settings/presentation/server_profiles_screen.dart';
import '../../settings/presentation/widgets/connection_status_pill.dart';
import '../../settings/presentation/widgets/tofu_cert_dialog.dart';
import '../../system/application/system_pulse_controller.dart';
import '../streaming/adaptive_camera_player.dart';
import '../streaming/live_snapshot_view.dart';
import '../streaming/stream_strategy.dart';
import 'widgets/live_telemetry_strip.dart';

/// Monotonic tick incremented on manual refresh to reload camera snapshots.
final liveSnapshotEpochProvider = StateProvider<int>((ref) => 0);

final cameraSnapshotBytesProvider = FutureProvider.autoDispose.family<
    Uint8List?,
    (
      String cameraName,
      int epoch,
      int height,
      String? go2rtcStream,
      bool preferHdFrame,
    )>((
  ref,
  key,
) async {
  final connection = ref.watch(connectionControllerProvider);
  if (!connection.isConnected) return null;

  final client = ref.read(connectionControllerProvider.notifier).activeClient;
  if (client == null) return null;

  try {
    final bytes = await client.fetchCameraSnapshot(
      key.$1,
      height: key.$3,
      go2rtcStreamName: key.$4,
      preferHdFrame: key.$5,
    );
    if (bytes == null || bytes.isEmpty) return null;
    final data = Uint8List.fromList(bytes);
    final profileId = connection.profile?.id;
    // Persist every fetched preview to disk for instant cold-start frame-0
    // rendering, while preserving crisp >=360px frames in memory for fullscreen.
    CameraLastFrameCache.put(
      key.$1,
      data,
      profileId: profileId,
      onlyIfMissingInMemory: key.$3 < 360,
    );
    return data;
  } catch (_) {
    return null;
  }
});

/// Warms cached disk frames when switching to a server profile whose thumbnails
/// were not preloaded during `main()`.
final profileFrameWarmupProvider =
    FutureProvider.autoDispose.family<int, String>((ref, profileId) async {
  final cached = ref.read(homeSnapshotCacheStoreProvider).read(profileId);
  if (cached == null || !cached.hasCameras) return 0;
  await CameraLastFrameCache.warmForProfile(
    profileId,
    cached.cameras.map((c) => c.name),
  );
  return cached.cameras.length;
});

enum _LiveAppBarAction {
  toggleViewMode,
  reorderCameras,
  toggleMerge,
  manageCameras,
  refresh,
}

class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  int _resolveColumnsForMode(
    double availableWidth,
    LiveViewLayoutMode mode,
  ) {
    if (mode == LiveViewLayoutMode.grid) {
      if (availableWidth >= 1100) return 4;
      if (availableWidth >= 760) return 3;
      return 2;
    }
    // List view: 1 large feed per row on phones, 2 spacious columns on tablets
    // (1024dp tablet minus 220dp extended NavigationRail has ~803dp inner width).
    return availableWidth >= 700 ? 2 : 1;
  }

  double _resolveHorizontalPadding(double availableWidth) {
    if (availableWidth >= 1000) return 24;
    return 16;
  }

  int _resolveSkeletonCount(int columns) {
    if (columns <= 1) return 3;
    if (columns == 2) return 4;
    return columns * 2;
  }

  Future<void> _refreshAll(
    WidgetRef ref,
    ActiveConnectionState connection,
  ) async {
    if (connection.isConnected) {
      ref.read(liveSnapshotEpochProvider.notifier).state++;
      await ref.read(systemPulseProvider.notifier).refresh();
    } else {
      await ref.read(connectionControllerProvider.notifier).reconnect();
    }
  }

  Future<void> _openReorderSheet(
    BuildContext context,
    List<FrigateCameraSummary> cameras,
  ) async {
    if (cameras.length < 2) return;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CameraReorderSheet(cameras: cameras),
    );
  }

  Future<void> _openTofuVerify(
    BuildContext context,
    WidgetRef ref,
    ActiveConnectionState connection,
  ) async {
    final cert = connection.pendingCert;
    if (cert == null) return;
    final approved = await showTofuCertificateDialog(
      context,
      certificate: cert,
    );
    if (approved == true) {
      await ref
          .read(connectionControllerProvider.notifier)
          .trustPendingCertificate();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionControllerProvider);
    final pulseAsync = ref.watch(systemPulseProvider);
    final snapshotEpoch = ref.watch(liveSnapshotEpochProvider);
    final layoutPrefs = ref.watch(cameraLayoutPreferencesProvider);

    final profile = connection.profile;
    final liveSnapshot = pulseAsync.valueOrNull;
    final cachedSnapshot = profile != null
        ? ref.watch(cachedHomeSnapshotProvider(profile.id))
        : null;

    // Warm cached disk frames if switching to a different server at runtime.
    if (profile != null && cachedSnapshot != null && cachedSnapshot.hasCameras) {
      ref.watch(profileFrameWarmupProvider(profile.id));
    }

    final isProbing = connection.routeMode == ActiveRouteMode.probing;
    final isConnecting = isProbing ||
        (connection.isConnected && liveSnapshot == null && !pulseAsync.hasError);
    final hasCachedCameras =
        cachedSnapshot != null && cachedSnapshot.hasCameras;

    final effectiveCameras = liveSnapshot?.cameras ??
        cachedSnapshot?.cameras ??
        const <FrigateCameraSummary>[];
    final hasAnyCamerasToLayout = effectiveCameras.isNotEmpty;
    final showReorderAction = effectiveCameras.length >= 2;
    final showMergeToggle =
        hasAnyCamerasToLayout && hasAnySameIpCameraGroup(effectiveCameras);
    final isGridView = layoutPrefs.viewLayoutMode == LiveViewLayoutMode.grid;

    // Keep the real home canvas visible whenever a server is configured and
    // either connected, connecting, or backed by cached camera topology.
    final showCanvasLayout = profile != null &&
        (connection.isConnected || isConnecting || hasCachedCameras);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (profile != null)
              Text(
                profile.iconEmoji,
                style: const TextStyle(fontSize: 22, height: 1.0),
              )
            else
              const AguetBrandIcon(size: 32),
            SizedBox(width: profile != null ? 8 : 10),
            Flexible(
              child: Text(
                profile?.name ?? l10n.liveTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ],
        ),
        actions: [
          if (profile == null) const ConnectionStatusPill(),
          if (profile != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: PopupMenuButton<_LiveAppBarAction>(
                tooltip: l10n.liveViewOptionsTooltip,
                icon: const Icon(Icons.more_horiz_rounded),
                onSelected: (action) {
                  switch (action) {
                    case _LiveAppBarAction.toggleViewMode:
                      ref
                          .read(cameraLayoutPreferencesProvider.notifier)
                          .setViewLayoutMode(
                            isGridView
                                ? LiveViewLayoutMode.list
                                : LiveViewLayoutMode.grid,
                          );
                    case _LiveAppBarAction.reorderCameras:
                      _openReorderSheet(context, effectiveCameras);
                    case _LiveAppBarAction.toggleMerge:
                      ref
                          .read(cameraLayoutPreferencesProvider.notifier)
                          .setMergeSameIpCameras(
                            !layoutPrefs.mergeSameIpCameras,
                          );
                    case _LiveAppBarAction.manageCameras:
                      context.push('/settings/cameras');
                    case _LiveAppBarAction.refresh:
                      _refreshAll(ref, connection);
                  }
                },
                itemBuilder: (context) => [
                  if (showCanvasLayout)
                    PopupMenuItem(
                      value: _LiveAppBarAction.toggleViewMode,
                      child: Row(
                        children: [
                          Icon(
                            isGridView
                                ? Icons.view_agenda_outlined
                                : Icons.grid_view_rounded,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            isGridView
                                ? l10n.liveSwitchToListView
                                : l10n.liveSwitchToGridView,
                          ),
                        ],
                      ),
                    ),
                  if (showReorderAction)
                    PopupMenuItem(
                      value: _LiveAppBarAction.reorderCameras,
                      child: Row(
                        children: [
                          const Icon(Icons.swap_vert_rounded, size: 18),
                          const SizedBox(width: 10),
                          Text(l10n.liveReorderCameras),
                        ],
                      ),
                    ),
                  if (showMergeToggle)
                    CheckedPopupMenuItem(
                      value: _LiveAppBarAction.toggleMerge,
                      checked: layoutPrefs.mergeSameIpCameras,
                      child: Text(l10n.mergeSameIpTitle),
                    ),
                  if (connection.isConnected)
                    PopupMenuItem(
                      value: _LiveAppBarAction.manageCameras,
                      child: Row(
                        children: [
                          const Icon(Icons.linked_camera_outlined, size: 18),
                          const SizedBox(width: 10),
                          Text(l10n.liveManageCameras),
                        ],
                      ),
                    ),
                  PopupMenuItem(
                    value: _LiveAppBarAction.refresh,
                    child: Row(
                      children: [
                        const Icon(Icons.refresh_rounded, size: 18),
                        const SizedBox(width: 10),
                        Text(l10n.actionRefresh),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      body: profile == null
          ? const _UnconfiguredLiveState()
          : !showCanvasLayout
              ? _ConnectionErrorLiveState(
                  connection: connection,
                  onVerifyCert: () => _openTofuVerify(context, ref, connection),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = _resolveColumnsForMode(
                      constraints.maxWidth,
                      layoutPrefs.viewLayoutMode,
                    );
                    final hPad = _resolveHorizontalPadding(constraints.maxWidth);

                    return RefreshIndicator(
                      onRefresh: () => _refreshAll(ref, connection),
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 12),
                            sliver: SliverToBoxAdapter(
                              child: LiveTelemetryStrip(
                                connection: connection,
                                snapshot: liveSnapshot,
                                isSyncing: isConnecting,
                                cachedCameraCount:
                                    cachedSnapshot?.cameras.length ?? 0,
                                onTap: () => context.push('/settings/system'),
                                onTapNetwork: () =>
                                    context.push('/settings/servers'),
                                onRetry: () => ref
                                    .read(connectionControllerProvider.notifier)
                                    .reconnect(),
                                onVerifyCert: connection.pendingCert != null
                                    ? () => _openTofuVerify(
                                          context,
                                          ref,
                                          connection,
                                        )
                                    : null,
                              ),
                            ),
                          ),
                          ..._buildCanvasSlivers(
                            context,
                            ref,
                            profile: profile,
                            connection: connection,
                            pulseAsync: pulseAsync,
                            cachedSnapshot: cachedSnapshot,
                            layoutPrefs: layoutPrefs,
                            columns: columns,
                            horizontalPadding: hPad,
                            snapshotEpoch: snapshotEpoch,
                            isConnecting: isConnecting,
                          ),
                          const SliverToBoxAdapter(child: SizedBox(height: 24)),
                        ],
                      ),
                    );
                  },
                ),
    );
  }

  List<Widget> _buildCanvasSlivers(
    BuildContext context,
    WidgetRef ref, {
    required ServerProfile profile,
    required ActiveConnectionState connection,
    required AsyncValue<FrigateSystemSnapshot?> pulseAsync,
    required CachedHomeSnapshot? cachedSnapshot,
    required CameraLayoutPreferences layoutPrefs,
    required int columns,
    required double horizontalPadding,
    required int snapshotEpoch,
    required bool isConnecting,
  }) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final liveSnapshot = pulseAsync.valueOrNull;

    // 1. Fully connected with live snapshot data
    if (connection.isConnected && liveSnapshot != null) {
      final cameras = liveSnapshot.cameras;
      if (cameras.isEmpty) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.liveNoCameras,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
            ),
          ),
        ];
      }

      final cards = buildLiveCameraCards(cameras, layoutPrefs);
      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 16 / 9,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final card = cards[index];
                return _MinimalCameraCard(
                  card: card,
                  snapshotEpoch: snapshotEpoch,
                  liveStreamInGrid: layoutPrefs.gridLiveStreaming,
                  preferredGridQuality: StreamQuality.sub,
                  isWanMode: connection.routeMode != ActiveRouteMode.lan,
                  onOpenFullscreen: () => context.push(
                    '/live/player/${Uri.encodeComponent(card.activeCamera.name)}',
                  ),
                  onSelectChannel: (cameraName) {
                    if (card.groupIp != null) {
                      ref
                          .read(cameraLayoutPreferencesProvider.notifier)
                          .selectCameraInGroup(card.groupIp!, cameraName);
                    }
                  },
                  onToggleGroupMerge: () {
                    if (card.groupIp != null) {
                      ref
                          .read(cameraLayoutPreferencesProvider.notifier)
                          .setGroupMergeOverride(
                            card.groupIp!,
                            !card.isMerged,
                          );
                    }
                  },
                  onToggleFeature: (feature, enabled) async {
                    final ok = await ref
                        .read(systemPulseProvider.notifier)
                        .toggleCameraFeature(
                          cameraName: card.activeCamera.name,
                          feature: feature,
                          enabled: enabled,
                        );
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(l10n.toggleFailed)),
                      );
                    }
                  },
                );
              },
              childCount: cards.length,
            ),
          ),
        ),
      ];
    }

    // 2. Connected, snapshot fetch errored, and no cached fallback exists
    if (connection.isConnected &&
        pulseAsync.hasError &&
        (cachedSnapshot == null || !cachedSnapshot.hasCameras)) {
      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          sliver: SliverToBoxAdapter(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pulseAsync.error.toString(),
                      style: TextStyle(color: colorScheme.error),
                    ),
                    const SizedBox(height: 12),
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
          ),
        ),
      ];
    }

    // 3. Stale-While-Revalidate cached camera cards (during cold start or offline)
    if (cachedSnapshot != null && cachedSnapshot.hasCameras) {
      final cards = buildLiveCameraCards(cachedSnapshot.cameras, layoutPrefs);
      final expectWanStyle = connection.routeMode == ActiveRouteMode.wan ||
          profile.routePreference == RoutePreference.forceWan ||
          (isConnecting && cachedSnapshot.lastRouteMode == ActiveRouteMode.wan);
      final isOffline = !isConnecting && !connection.isConnected;

      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 16 / 9,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final card = cards[index];
                return _CachedStandbyCameraCard(
                  profileId: profile.id,
                  card: card,
                  isSyncing: isConnecting,
                  isOffline: isOffline,
                  expectWanStyle: expectWanStyle,
                  onTapOffline: () => ref
                      .read(connectionControllerProvider.notifier)
                      .reconnect(),
                );
              },
              childCount: cards.length,
            ),
          ),
        ),
      ];
    }

    // 4. First-time connection (profile exists, no cached topology yet):
    //    render responsive Material 3 layout-matched 16:9 shimmer skeletons.
    final skeletonCount = _resolveSkeletonCount(columns);
    return [
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 16 / 9,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) => _CameraSkeletonCard(
              key: ValueKey('camera_skeleton_$index'),
            ),
            childCount: skeletonCount,
          ),
        ),
      ),
    ];
  }
}

/// First-run onboarding view shown ONLY when zero server profiles exist.
class _UnconfiguredLiveState extends StatelessWidget {
  const _UnconfiguredLiveState();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const AguetBrandIcon(size: 72),
              const SizedBox(height: 20),
              Text(
                l10n.liveHeroTitle,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.liveHeroSubtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.45,
                    ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => showServerProfileEditorSheet(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(l10n.liveAddServerCta),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Focused error/TOFU view shown ONLY when a configured server fails to connect
/// AND has no cached camera topology to fall back to.
class _ConnectionErrorLiveState extends ConsumerWidget {
  const _ConnectionErrorLiveState({
    required this.connection,
    required this.onVerifyCert,
  });

  final ActiveConnectionState connection;
  final VoidCallback onVerifyCert;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final isUntrusted = connection.authStatus == AuthStatus.untrustedCert &&
        connection.pendingCert != null;
    final isAuthError = connection.authStatus == AuthStatus.unauthenticated;

    final IconData icon;
    final Color badgeBg;
    final Color badgeFg;
    final String subtitle;

    if (isUntrusted) {
      icon = Icons.verified_user_outlined;
      badgeBg = colorScheme.tertiaryContainer;
      badgeFg = colorScheme.onTertiaryContainer;
      subtitle = l10n.liveUntrustedCertSubtitle;
    } else if (isAuthError) {
      icon = Icons.lock_outline_rounded;
      badgeBg = colorScheme.errorContainer;
      badgeFg = colorScheme.onErrorContainer;
      subtitle = connection.errorMessage ?? l10n.liveAuthFailedSubtitle;
    } else {
      icon = Icons.wifi_off_rounded;
      badgeBg = colorScheme.errorContainer;
      badgeFg = colorScheme.onErrorContainer;
      subtitle = connection.errorMessage ?? l10n.liveOfflineSubtitle;
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 32, color: badgeFg),
              ),
              const SizedBox(height: 18),
              Text(
                connection.profile?.name ?? l10n.liveOfflineBanner,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: isUntrusted
                          ? colorScheme.onSurfaceVariant
                          : colorScheme.error,
                      height: 1.45,
                    ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  if (isUntrusted)
                    FilledButton.icon(
                      onPressed: onVerifyCert,
                      icon: const Icon(Icons.shield_outlined, size: 18),
                      label: Text(l10n.statusUntrustedCert),
                    )
                  else
                    FilledButton.icon(
                      onPressed: () => ref
                          .read(connectionControllerProvider.notifier)
                          .reconnect(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(l10n.actionRetry),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => context.push('/settings/servers'),
                    icon: const Icon(Icons.dns_outlined, size: 18),
                    label: Text(l10n.liveManageServers),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cached Stale-While-Revalidate camera card shown immediately on cold start
/// (frame 0) and during graceful offline degradation.
class _CachedStandbyCameraCard extends ConsumerWidget {
  const _CachedStandbyCameraCard({
    required this.profileId,
    required this.card,
    required this.isSyncing,
    required this.isOffline,
    required this.expectWanStyle,
    required this.onTapOffline,
  });

  final String profileId;
  final LiveCameraCardModel card;
  final bool isSyncing;
  final bool isOffline;
  final bool expectWanStyle;
  final VoidCallback onTapOffline;

  static const ColorFilter _offlineDesaturateFilter = ColorFilter.matrix(<double>[
    0.38, 0.45, 0.17, 0, -18,
    0.26, 0.56, 0.18, 0, -18,
    0.26, 0.45, 0.29, 0, -18,
    0,    0,    0,    1,   0,
  ]);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final animateAmbient = ref.watch(enableAmbientAnimationsProvider);
    final camera = card.activeCamera;
    final cachedBytes =
        CameraLastFrameCache.get(camera.name, profileId: profileId);

    Widget surface;
    if (cachedBytes != null) {
      surface = Image.memory(
        cachedBytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _MaterialShimmerSurface(
          animate: isSyncing && animateAmbient,
        ),
      );
      if (isOffline) {
        surface = ColorFiltered(
          colorFilter: _offlineDesaturateFilter,
          child: surface,
        );
      } else if (expectWanStyle) {
        surface = ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: surface,
        );
      }
    } else {
      surface = _MaterialShimmerSurface(
        animate: isSyncing && animateAmbient,
      );
    }

    final statusDotColor = isOffline
        ? colorScheme.error
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.75);

    return ClipRRect(
      key: ValueKey('cached_card_${camera.name}'),
      borderRadius: BorderRadius.circular(18),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isOffline ? onTapOffline : null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            surface,

            // Subtle tonal shimmer sweep over cached frame while syncing on LAN
            if (isSyncing && !expectWanStyle && cachedBytes != null)
              IgnorePointer(
                child: _SoftShimmerSweepOverlay(
                  animate: animateAmbient,
                ),
              ),

            // Frosted WAN standby veil while syncing so Play button fades in seamlessly
            if (isSyncing && expectWanStyle)
              ColoredBox(
                color: const Color(0x52000000),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: const Color(0x73000000),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.28),
                            width: 1.2,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 28,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x73000000),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          camera.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .labelMedium
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Top-left muted/offline status dot matching live card geometry
            Positioned(
              top: 10,
              left: 10,
              child: IgnorePointer(
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: cachedBytes != null
                        ? const Color(0x66000000)
                        : colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.8),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: statusDotColor,
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-left camera label (hidden in WAN frosted style where label is centered)
            if (!(isSyncing && expectWanStyle))
              Positioned(
                left: 10,
                bottom: 10,
                right: 10,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cachedBytes != null
                          ? const Color(0x80000000)
                          : colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      isOffline
                          ? '${l10n.liveCachedPreviewBadge} · ${camera.name}'
                          : camera.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: cachedBytes != null
                                ? Colors.white.withValues(alpha: 0.92)
                                : colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Layout-matched Material 3 16:9 skeleton card shown ONLY during a server's
/// very first connection before any camera topology has been cached.
class _CameraSkeletonCard extends ConsumerWidget {
  const _CameraSkeletonCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final animateAmbient = ref.watch(enableAmbientAnimationsProvider);

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _MaterialShimmerSurface(animate: animateAmbient),
          Positioned(
            top: 12,
            left: 12,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.16),
              ),
            ),
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: Container(
              width: 78,
              height: 16,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Theme-aware Material 3 tonal shimmer surface (adapts automatically to
/// Light mode, Dark mode, and Android 12+ Material You Dynamic Color).
class _MaterialShimmerSurface extends StatefulWidget {
  const _MaterialShimmerSurface({required this.animate});

  final bool animate;

  @override
  State<_MaterialShimmerSurface> createState() =>
      _MaterialShimmerSurfaceState();
}

class _MaterialShimmerSurfaceState extends State<_MaterialShimmerSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.animate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _MaterialShimmerSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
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
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = colorScheme.surfaceContainerHigh;
    final highlightColor = Color.alphaBlend(
      colorScheme.surfaceContainerLowest.withValues(alpha: isDark ? 0.16 : 0.72),
      colorScheme.surfaceContainerHighest,
    );

    if (!widget.animate) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colorScheme.surfaceContainerHighest,
              colorScheme.surfaceContainerHigh,
            ],
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final slide = -1.2 + (_controller.value * 2.4);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(slide - 0.6, -0.35),
              end: Alignment(slide + 0.6, 0.35),
              colors: [baseColor, highlightColor, baseColor],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

/// Subtle translucent light sweep layered over a cached photo frame during
/// background revalidation so the user senses live sync without hiding the scene.
class _SoftShimmerSweepOverlay extends StatefulWidget {
  const _SoftShimmerSweepOverlay({required this.animate});

  final bool animate;

  @override
  State<_SoftShimmerSweepOverlay> createState() =>
      _SoftShimmerSweepOverlayState();
}

class _SoftShimmerSweepOverlayState extends State<_SoftShimmerSweepOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
    if (widget.animate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _SoftShimmerSweepOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final veil = Colors.black.withValues(alpha: isDark ? 0.18 : 0.10);

    if (!widget.animate) {
      return ColoredBox(color: veil);
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final slide = -1.3 + (_controller.value * 2.6);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: veil,
            gradient: LinearGradient(
              begin: Alignment(slide - 0.55, -0.3),
              end: Alignment(slide + 0.55, 0.3),
              colors: [
                Colors.transparent,
                Colors.white.withValues(alpha: isDark ? 0.12 : 0.18),
                Colors.transparent,
              ],
              stops: const [0.15, 0.5, 0.85],
            ),
          ),
        );
      },
    );
  }
}

/// Video-first minimal 16:9 camera card:
/// - Default state: pure video/snapshot card with ONLY a subtle top-left live
///   status indicator dot (green = live, amber = active motion/object, gray = idle)
/// - Tap card to toggle overlay controls (name, identical 32x32 Fullscreen &
///   overflow menu buttons, channel switcher, FPS); tap again to hide
/// - Only tapping the top-right Fullscreen button enters fullscreen playback
class _MinimalCameraCard extends ConsumerStatefulWidget {
  const _MinimalCameraCard({
    required this.card,
    required this.snapshotEpoch,
    required this.liveStreamInGrid,
    required this.preferredGridQuality,
    required this.isWanMode,
    required this.onOpenFullscreen,
    required this.onSelectChannel,
    required this.onToggleGroupMerge,
    required this.onToggleFeature,
  });

  final LiveCameraCardModel card;
  final int snapshotEpoch;
  final bool liveStreamInGrid;
  final StreamQuality preferredGridQuality;
  final bool isWanMode;
  final VoidCallback onOpenFullscreen;
  final ValueChanged<String> onSelectChannel;
  final VoidCallback onToggleGroupMerge;
  final Future<void> Function(FrigateCameraFeature feature, bool enabled)
      onToggleFeature;

  @override
  ConsumerState<_MinimalCameraCard> createState() => _MinimalCameraCardState();
}

class _MinimalCameraCardState extends ConsumerState<_MinimalCameraCard>
    with RouteAware {
  bool _controlsVisible = false;
  bool _wanPreviewStarted = false;
  bool _isRouteCurrent = true;
  ModalRoute<void>? _subscribedRoute;
  late final RouteObserver<ModalRoute<void>> _branchRouteObserver;
  late final ScreenWakelockController _wakelock;
  late final String _wakelockToken;

  @override
  void initState() {
    super.initState();
    _branchRouteObserver = ref.read(branchRouteObserverProvider);
    _wakelock = ref.read(screenWakelockProvider);
    _wakelockToken = 'live_card:${identityHashCode(this)}';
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
    if (_isRouteCurrent && mounted) {
      setState(() => _isRouteCurrent = false);
    }
  }

  @override
  void didPopNext() {
    if (!_isRouteCurrent && mounted) {
      setState(() => _isRouteCurrent = true);
    }
  }

  @override
  void dispose() {
    if (_subscribedRoute != null) {
      _branchRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    _wakelock.release(_wakelockToken);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _MinimalCameraCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reset to bandwidth-safe blurred standby when transitioning LAN -> WAN.
    if (!oldWidget.isWanMode && widget.isWanMode) {
      _wanPreviewStarted = false;
      _controlsVisible = false;
    }
  }

  bool get _isWanStandby => widget.isWanMode && !_wanPreviewStarted;

  void _startWanPreview() {
    setState(() {
      _wanPreviewStarted = true;
      _controlsVisible = false;
    });
  }

  void _toggleControls() {
    if (_isWanStandby) {
      _startWanPreview();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
  }

  Future<void> _openCameraControlsSheet(
    BuildContext context, {
    required LiveCameraCardModel card,
    required FrigateCameraSummary camera,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final l10n = ctx.l10n;
          final liveCameras =
              sheetRef.watch(systemPulseProvider).valueOrNull?.cameras ??
                  const <FrigateCameraSummary>[];
          final currentCam = liveCameras.firstWhere(
            (c) => c.name == camera.name,
            orElse: () => camera,
          );
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    currentCam.name,
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  CameraFeatureSwitchList(
                    camera: currentCam,
                    showMotion: true,
                    onToggle: (feature, enabled) {
                      widget.onToggleFeature(feature, enabled);
                    },
                  ),
                  if (card.canMergeWithSiblings) ...[
                    const Divider(height: 16),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: Icon(
                        card.isMerged
                            ? Icons.call_split_rounded
                            : Icons.layers_rounded,
                        size: 20,
                      ),
                      title: Text(
                        card.isMerged
                            ? l10n.menuSplitGroup
                            : l10n.menuMergeGroup,
                      ),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        widget.onToggleGroupMerge();
                      },
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final card = widget.card;
    final camera = card.activeCamera;
    final isStreaming = camera.enabled && camera.cameraFps > 0;
    // Highlight indicator dot in amber only for an actual recognized object,
    // never flickering on raw ambient motion or drawing a jarring card border.
    final hasLiveObject = camera.activeObjectLabel != null;
    final inWanStandby = _isWanStandby;
    final isLiveTabActive = ref.watch(activeShellBranchProvider) == 0;
    final isAppForeground = ref.watch(appForegroundProvider);
    final isShellOccluded = ref.watch(shellOccludedProvider);
    final isCardVisible = shouldLiveCameraCardBeActive(
      isAppForeground: isAppForeground,
      isLiveTabActive: isLiveTabActive,
      isShellOccluded: isShellOccluded,
      isRouteCurrent: _isRouteCurrent,
    );

    // Keep the screen awake ONLY when at least one live camera card on the
    // visible, foreground Live tab is actively playing.
    if (isCardVisible && !inWanStandby && isStreaming) {
      _wakelock.acquire(_wakelockToken);
    } else {
      _wakelock.release(_wakelockToken);
    }

    final statusDotColor = hasLiveObject
        ? const Color(0xFFE59B2C)
        : isStreaming
            ? const Color(0xFF2ECC71)
            : const Color(0xFF95A5A6);

    // Home overview cards use lightweight periodic snapshots by default (zero
    // multi-decoder battery/bandwidth overhead); HD full-FPS streaming is
    // reserved for Fullscreen view unless user explicitly opts in via Settings.
    // Whenever the Live tab is hidden, occluded (e.g. Fullscreen open), or the
    // app is backgrounded, pause snapshot polling and release live decoders.
    final useLiveStream =
        widget.liveStreamInGrid && !inWanStandby && isCardVisible;
    final snapshotAsync = !inWanStandby
        ? null
        : ref.watch(
            cameraSnapshotBytesProvider((
              camera.name,
              0,
              180,
              null,
              false,
            )),
          );
    final wanStandbyBytes = !inWanStandby
        ? null
        : (snapshotAsync?.valueOrNull ??
            CameraLastFrameCache.get(
              camera.name,
              profileId: ref.read(connectionControllerProvider).profile?.id,
            ));

    Widget mediaSurface = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colorScheme.surfaceContainerHighest,
            colorScheme.surfaceContainerHigh,
          ],
        ),
      ),
      child: useLiveStream
          ? AdaptiveCameraPlayer(
              camera: camera,
              preferredMode: LiveStreamMode.auto,
              quality: widget.preferredGridQuality,
              muted: true,
              fit: BoxFit.cover,
              snapshotHeight: 720,
            )
          : !inWanStandby
              ? LiveSnapshotStreamView(
                  key: ValueKey(
                    'grid_snap_${camera.name}_${widget.snapshotEpoch}',
                  ),
                  cameraName: camera.name,
                  preferHdFrame: false,
                  fit: BoxFit.cover,
                  snapshotHeight: 720,
                  enablePolling: isCardVisible,
                  interval: const Duration(milliseconds: 1500),
                )
              : wanStandbyBytes != null
                  ? Image.memory(
                      wanStandbyBytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) =>
                          _EmptyCameraBackdrop(colorScheme: colorScheme),
                    )
                  : _EmptyCameraBackdrop(colorScheme: colorScheme),
    );

    if (inWanStandby) {
      mediaSurface = ImageFiltered(
        key: ValueKey('wan_blur_${camera.name}'),
        imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: mediaSurface,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: [
            // Video / Snapshot surface (or Gaussian-blurred WAN standby backdrop)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              child: mediaSurface,
            ),

            // WAN bandwidth-safe standby overlay: dark frosted tint + Play button
            if (inWanStandby)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _startWanPreview,
                child: ColoredBox(
                  color: const Color(0x52000000),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          key: ValueKey('wan_play_btn_${camera.name}'),
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: const Color(0x99000000),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35),
                              width: 1.2,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            size: 30,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x73000000),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            camera.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Always-visible minimal top-left status dot when controls are hidden
            if (!_controlsVisible)
              Positioned(
                top: 10,
                left: 10,
                child: IgnorePointer(
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: const BoxDecoration(
                      color: Color(0x66000000),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: statusDotColor,
                      ),
                    ),
                  ),
                ),
              ),

            // Overlay scrims + controls (revealed on tap, hidden on second tap)
            IgnorePointer(
              ignoring: !_controlsVisible || inWanStandby,
              child: AnimatedOpacity(
                opacity: (_controlsVisible && !inWanStandby) ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Subtle top & bottom scrims for legible overlays
                    const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x99000000),
                              Color(0x00000000),
                              Color(0x00000000),
                              Color(0xA6000000),
                            ],
                            stops: [0.0, 0.36, 0.62, 1.0],
                          ),
                        ),
                      ),
                    ),

                    // Top-left status dot + camera name + optional WS alert
                    Positioned(
                      top: 10,
                      left: 10,
                      right: 88,
                      child: IgnorePointer(
                        child: Row(
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0x8A000000),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: statusDotColor,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        camera.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (hasLiveObject) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xD9E59B2C),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  camera.activeObjectLabel != null
                                      ? localizeFrigateLabel(
                                          camera.activeObjectLabel!,
                                          Localizations.localeOf(context),
                                        )
                                      : l10n.motionActiveBadge,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: Colors.black,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Top-right action cluster: identical 32x32 Fullscreen + Menu buttons
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: l10n.menuOpenFullscreen,
                            child: GestureDetector(
                              key: ValueKey('fullscreen_btn_${camera.name}'),
                              onTap: widget.onOpenFullscreen,
                              child: const _OverlayCircleIcon(
                                icon: Icons.fullscreen_rounded,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: l10n.navSettings,
                            child: GestureDetector(
                              key: ValueKey('menu_btn_${camera.name}'),
                              onTap: () => _openCameraControlsSheet(
                                context,
                                card: card,
                                camera: camera,
                              ),
                              child: const _OverlayCircleIcon(
                                icon: Icons.more_vert_rounded,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Bottom overlay: same-IP lens switcher OR micro status icons + FPS
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Row(
                        children: [
                          if (card.isMerged)
                            Expanded(
                              child: _InlineChannelSwitcher(
                                card: card,
                                onSelect: widget.onSelectChannel,
                              ),
                            )
                          else ...[
                            if (camera.detectEnabled)
                              const _MicroStatusIcon(
                                icon: Icons.person_search_rounded,
                              ),
                            if (camera.recordEnabled)
                              const _MicroStatusIcon(
                                icon: Icons.fiber_manual_record_rounded,
                                color: Color(0xFFFF6B6B),
                              ),
                            if (camera.snapshotsEnabled)
                              const _MicroStatusIcon(
                                icon: Icons.photo_camera_outlined,
                              ),
                            const Spacer(),
                          ],
                          const SizedBox(width: 8),
                          IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x8A000000),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${camera.cameraFps.toStringAsFixed(1)} fps',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color:
                                          Colors.white.withValues(alpha: 0.92),
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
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
        ),
      );
  }
}

/// Shared 32x32 frosted circular overlay button ensuring Fullscreen and Menu
/// buttons have 100% identical visual geometry and style.
class _OverlayCircleIcon extends StatelessWidget {
  const _OverlayCircleIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        color: Color(0x7A000000),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        size: 18,
        color: Colors.white,
      ),
    );
  }
}

/// Compact frosted pill switcher for dual-lens / multi-channel same-IP cameras.
class _InlineChannelSwitcher extends StatelessWidget {
  const _InlineChannelSwitcher({
    required this.card,
    required this.onSelect,
  });

  final LiveCameraCardModel card;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: const Color(0x99000000),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final cam in card.cameras)
                _ChannelPillItem(
                  label: card.channelChipLabel(cam),
                  selected: cam.name == card.activeCamera.name,
                  onTap: () => onSelect(cam.name),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChannelPillItem extends StatelessWidget {
  const _ChannelPillItem({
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
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: selected ? Colors.black : Colors.white.withValues(alpha: 0.85),
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
        ),
      ),
    );
  }
}

class _MicroStatusIcon extends StatelessWidget {
  const _MicroStatusIcon({
    required this.icon,
    this.color = Colors.white,
  });

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0x80000000),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Icon(icon, size: 13, color: color),
    );
  }
}

class _EmptyCameraBackdrop extends StatelessWidget {
  const _EmptyCameraBackdrop({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Icon(
        Icons.videocam_outlined,
        size: 36,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
      ),
    );
  }
}

class _CameraReorderSheet extends ConsumerWidget {
  const _CameraReorderSheet({required this.cameras});

  final List<FrigateCameraSummary> cameras;

  String _cardKey(LiveCameraCardModel card) {
    if (card.isMerged && card.groupIp != null) {
      return 'group:${card.groupIp}';
    }
    return 'cam:${card.activeCamera.name}';
  }

  String _cardTitle(LiveCameraCardModel card) {
    if (card.isMerged && card.cameras.length > 1) {
      return card.cameras.map((c) => c.name).join(' · ');
    }
    return card.activeCamera.name;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final layoutPrefs = ref.watch(cameraLayoutPreferencesProvider);
    final cards = buildLiveCameraCards(cameras, layoutPrefs);
    final hasCustomOrder = layoutPrefs.cameraOrder.isNotEmpty;

    final maxListHeight = (MediaQuery.sizeOf(context).height * 0.55)
        .clamp(220.0, 480.0);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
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
                        l10n.liveReorderCameras,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.liveReorderCamerasHint,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                if (hasCustomOrder)
                  TextButton(
                    onPressed: () => ref
                        .read(cameraLayoutPreferencesProvider.notifier)
                        .resetCameraOrder(),
                    child: Text(l10n.liveReorderReset),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxListHeight),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: cards.length,
                onReorderItem: (oldIndex, newIndex) {
                  if (oldIndex == newIndex) return;
                  final updated = List<LiveCameraCardModel>.from(cards);
                  final moved = updated.removeAt(oldIndex);
                  updated.insert(newIndex, moved);
                  final flattenedOrder = [
                    for (final card in updated)
                      for (final cam in card.cameras) cam.name,
                  ];
                  ref
                      .read(cameraLayoutPreferencesProvider.notifier)
                      .setCameraOrder(flattenedOrder);
                },
                itemBuilder: (context, index) {
                  final card = cards[index];
                  return Card(
                    key: ValueKey(_cardKey(card)),
                    elevation: 0,
                    margin: const EdgeInsets.only(bottom: 8),
                    color: colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: colorScheme.outlineVariant
                            .withValues(alpha: 0.45),
                      ),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.only(
                        left: 14,
                        right: 8,
                      ),
                      leading: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer
                              .withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          card.isMerged
                              ? Icons.view_carousel_outlined
                              : Icons.videocam_outlined,
                          size: 18,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                      title: Text(
                        _cardTitle(card),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .bodyLarge
                            ?.copyWith(fontWeight: FontWeight.w500),
                      ),
                      subtitle: card.isMerged
                          ? Text(
                              l10n.liveReorderMergedSubtitle(
                                card.cameras.length,
                              ),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                            )
                          : null,
                      trailing: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle_rounded,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.liveReorderDone),
            ),
          ],
        ),
      ),
    );
  }
}
