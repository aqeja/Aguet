import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_info/app_changelog.dart';
import '../../../core/app_info/app_updater.dart';
import '../../../core/app_info/app_version_info.dart';
import '../../../core/layout/window_size.dart';
import '../../../core/models/app_preferences.dart';
import '../../../core/models/camera_grouping.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/storage/notification_channel_store.dart';
import '../../../core/storage/server_profile_store.dart';
import '../../../core/widgets/aguet_brand_icon.dart';
import '../../../l10n/app_localizations.dart';
import '../../system/application/system_pulse_controller.dart';
import 'widgets/app_update_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final prefs = ref.watch(appPreferencesProvider);
    final notifier = ref.read(appPreferencesProvider.notifier);
    final profilesCount = ref.watch(serverProfilesProvider).profiles.length;
    final channelsCount = ref.watch(notificationChannelsProvider).length;
    final camerasCount =
        ref.watch(systemPulseProvider).valueOrNull?.cameras.length ?? 0;
    final connection = ref.watch(connectionControllerProvider);
    final cameraLayoutPrefs = ref.watch(cameraLayoutPreferencesProvider);
    final cameraLayoutNotifier =
        ref.read(cameraLayoutPreferencesProvider.notifier);
    final versionInfo =
        ref.watch(appVersionInfoProvider).valueOrNull ?? kFallbackAppVersion;
    final updateState = ref.watch(appUpdaterProvider);

    Future<void> handleCheckUpdate() async {
      if (!updateState.isConfigured) {
        await showUpdateSourceDialog(context, ref);
        if (!context.mounted) return;
        if (!ref.read(appUpdaterProvider).isConfigured) return;
      }
      final status = await ref
          .read(appUpdaterProvider.notifier)
          .checkForUpdates(silent: false);
      if (!context.mounted) return;
      final latestState = ref.read(appUpdaterProvider);
      if (latestState.hasUpdate) {
        await showAppUpdateSheet(context);
      } else if (status == AppUpdateStatus.upToDate) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(l10n.updateUpToDateHint),
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else if (status == AppUpdateStatus.error &&
          latestState.errorMessage != null) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(latestState.errorMessage!),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }

    final appearanceCard = _AppearanceCard(
      prefs: prefs,
      cameraLayoutPrefs: cameraLayoutPrefs,
      onThemeModeChanged: notifier.setThemeMode,
      onDynamicColorChanged: notifier.setUseDynamicColor,
      onLanguageChanged: notifier.setLanguage,
      onMergeSameIpChanged: cameraLayoutNotifier.setMergeSameIpCameras,
      onGridLiveChanged: cameraLayoutNotifier.setGridLiveStreaming,
    );

    final infrastructureCard = _InfrastructureCard(
      l10n: l10n,
      profilesCount: profilesCount,
      camerasCount: camerasCount,
      channelsCount: channelsCount,
      isConnected: connection.isConnected,
      onOpenServers: () => context.push('/settings/servers'),
      onOpenCameras: () => context.push('/settings/cameras'),
      onOpenSystemPulse: () => context.push('/settings/system'),
      onOpenNotifications: () => context.push('/settings/notifications'),
      onOpenConfigStudio: () => context.push('/settings/config'),
    );

    final aboutCard = _AboutCard(
      l10n: l10n,
      versionInfo: versionInfo,
      updateState: updateState,
      onAutoCheckChanged: (enabled) =>
          ref.read(appUpdaterProvider.notifier).setAutoCheckEnabled(enabled),
      onCheckUpdate: handleCheckUpdate,
      onOpenUpdateSheet: () => showAppUpdateSheet(context),
      onEditUpdateSource: () => showUpdateSourceDialog(context, ref),
      onOpenChangelog: () => context.push('/settings/changelog'),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settingsTitle),
      ),
      body: context.isExpanded
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: AdaptiveTwoPane(
                primary: SingleChildScrollView(
                  child: Column(
                    children: [
                      appearanceCard,
                      const SizedBox(height: 16),
                      aboutCard,
                    ],
                  ),
                ),
                secondary: SingleChildScrollView(child: infrastructureCard),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                appearanceCard,
                const SizedBox(height: 16),
                infrastructureCard,
                const SizedBox(height: 16),
                aboutCard,
              ],
            ),
    );
  }
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({
    required this.prefs,
    required this.cameraLayoutPrefs,
    required this.onThemeModeChanged,
    required this.onDynamicColorChanged,
    required this.onLanguageChanged,
    required this.onMergeSameIpChanged,
    required this.onGridLiveChanged,
  });

  final AppPreferences prefs;
  final CameraLayoutPreferences cameraLayoutPrefs;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<bool> onDynamicColorChanged;
  final ValueChanged<AppLanguagePreference> onLanguageChanged;
  final ValueChanged<bool> onMergeSameIpChanged;
  final ValueChanged<bool> onGridLiveChanged;

  static const _compactSegmentStyle = ButtonStyle(
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    ),
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.settingsAppearanceSection,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            Text(
              l10n.settingsThemeMode,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                style: _compactSegmentStyle,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: const Icon(Icons.brightness_auto_rounded, size: 16),
                    label: Text(
                      l10n.settingsThemeSystem,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: const Icon(Icons.light_mode_rounded, size: 16),
                    label: Text(
                      l10n.settingsThemeLight,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: const Icon(Icons.dark_mode_rounded, size: 16),
                    label: Text(
                      l10n.settingsThemeDark,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {prefs.themeMode},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    onThemeModeChanged(selection.first);
                  }
                },
              ),
            ),
            const SizedBox(height: 14),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.settingsDynamicColor),
              subtitle: Text(l10n.settingsDynamicColorDesc),
              value: prefs.useDynamicColor,
              onChanged: onDynamicColorChanged,
            ),
            const Divider(height: 24),
            Text(
              l10n.settingsLanguage,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<AppLanguagePreference>(
                showSelectedIcon: false,
                style: _compactSegmentStyle,
                segments: [
                  ButtonSegment(
                    value: AppLanguagePreference.system,
                    label: Text(
                      l10n.settingsLanguageSystem,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: AppLanguagePreference.zh,
                    label: Text(
                      l10n.settingsLanguageZh,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: AppLanguagePreference.en,
                    label: Text(
                      l10n.settingsLanguageEn,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {prefs.language},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    onLanguageChanged(selection.first);
                  }
                },
              ),
            ),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.mergeSameIpTitle),
              subtitle: Text(l10n.mergeSameIpDesc),
              value: cameraLayoutPrefs.mergeSameIpCameras,
              onChanged: onMergeSameIpChanged,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.liveGridLiveMode),
              subtitle: Text(l10n.liveGridLiveModeDesc),
              value: cameraLayoutPrefs.gridLiveStreaming,
              onChanged: onGridLiveChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _InfrastructureCard extends StatelessWidget {
  const _InfrastructureCard({
    required this.l10n,
    required this.profilesCount,
    required this.camerasCount,
    required this.channelsCount,
    required this.isConnected,
    required this.onOpenServers,
    required this.onOpenCameras,
    required this.onOpenSystemPulse,
    required this.onOpenNotifications,
    required this.onOpenConfigStudio,
  });

  final AppLocalizations l10n;
  final int profilesCount;
  final int camerasCount;
  final int channelsCount;
  final bool isConnected;
  final VoidCallback onOpenServers;
  final VoidCallback onOpenCameras;
  final VoidCallback onOpenSystemPulse;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenConfigStudio;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Text(
              l10n.settingsFrigateSection,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          _InfraItemTile(
            icon: Icons.dns_outlined,
            title: l10n.settingsServersTitle,
            subtitle: l10n.settingsServersDesc,
            statusLabel: profilesCount > 0 ? '$profilesCount' : null,
            highlightedStatus: profilesCount > 0,
            onTap: onOpenServers,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          _InfraItemTile(
            icon: Icons.linked_camera_outlined,
            title: l10n.settingsCamerasTitle,
            subtitle: l10n.settingsCamerasDesc,
            statusLabel: camerasCount > 0 ? '$camerasCount' : null,
            highlightedStatus: camerasCount > 0,
            onTap: onOpenCameras,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          _InfraItemTile(
            icon: Icons.monitor_heart_outlined,
            title: l10n.settingsSystemPulseTitle,
            subtitle: l10n.settingsSystemPulseDesc,
            statusLabel: isConnected ? l10n.activeBadge : null,
            highlightedStatus: isConnected,
            onTap: onOpenSystemPulse,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          _InfraItemTile(
            icon: Icons.notifications_active_outlined,
            title: l10n.settingsNotificationsTitle,
            subtitle: l10n.settingsNotificationsDesc,
            statusLabel: channelsCount > 0 ? '$channelsCount' : null,
            highlightedStatus: channelsCount > 0,
            onTap: onOpenNotifications,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          _InfraItemTile(
            icon: Icons.code_rounded,
            title: l10n.settingsConfigStudioTitle,
            subtitle: l10n.settingsConfigStudioDesc,
            statusLabel: isConnected ? l10n.activeBadge : null,
            highlightedStatus: isConnected,
            onTap: onOpenConfigStudio,
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({
    required this.l10n,
    required this.versionInfo,
    required this.updateState,
    required this.onAutoCheckChanged,
    required this.onCheckUpdate,
    required this.onOpenUpdateSheet,
    required this.onEditUpdateSource,
    required this.onOpenChangelog,
  });

  final AppLocalizations l10n;
  final AppVersionInfo versionInfo;
  final AppUpdateState updateState;
  final ValueChanged<bool> onAutoCheckChanged;
  final VoidCallback onCheckUpdate;
  final VoidCallback onOpenUpdateSheet;
  final VoidCallback onEditUpdateSource;
  final VoidCallback onOpenChangelog;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final latestEntry = kAppChangelogEntries.first;
    final isChecking = updateState.status == AppUpdateStatus.checking;
    final hasUpdate = updateState.hasUpdate && updateState.latestRelease != null;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child: Row(
              children: [
                const AguetBrandIcon(size: 44),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.appName,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.aboutTagline,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    versionInfo.fullLabel,
                    style: textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (kBuildEnableInAppUpdater) ...[
            if (hasUpdate) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
                child: Material(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onOpenUpdateSheet,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.system_update_rounded,
                            size: 18,
                            color: colorScheme.onPrimaryContainer,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.updateAvailableBanner(
                                updateState.latestRelease!.fullLabel,
                              ),
                              style: textTheme.labelMedium?.copyWith(
                                color: colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                            ),
                            onPressed: onOpenUpdateSheet,
                            child: Text(l10n.updateDownloadUpgradeAction),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            Divider(
              height: 1,
              indent: 18,
              endIndent: 18,
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
            InkWell(
              onTap: isChecking
                  ? null
                  : (hasUpdate ? onOpenUpdateSheet : onCheckUpdate),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: colorScheme.primaryContainer
                                .withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: isChecking
                              ? Padding(
                                  padding: const EdgeInsets.all(9),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colorScheme.onPrimaryContainer,
                                  ),
                                )
                              : Icon(
                                  Icons.system_update_rounded,
                                  size: 18,
                                  color: colorScheme.onPrimaryContainer,
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l10n.checkUpdateTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (hasUpdate) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              updateState.latestRelease!.fullLabel,
                              style: textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: l10n.updateSourceTooltip,
                          icon: Icon(
                            Icons.link_rounded,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          onPressed: onEditUpdateSource,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isChecking
                          ? l10n.updateCheckingHint
                          : (!updateState.isConfigured
                              ? l10n.updateNotConfiguredHint
                              : l10n.checkUpdateSubtitle),
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(
              height: 1,
              indent: 18,
              endIndent: 18,
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
            SwitchListTile.adaptive(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 4,
              ),
              title: Text(
                l10n.updateAutoCheckTitle,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  l10n.updateAutoCheckSubtitle,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ),
              value: updateState.autoCheckEnabled,
              onChanged: onAutoCheckChanged,
            ),
          ],
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
          _InfraItemTile(
            icon: Icons.history_edu_rounded,
            title: l10n.changelogTitle,
            subtitle:
                'v${latestEntry.version} · ${latestEntry.titleFor(l10n.isZh)}',
            onTap: onOpenChangelog,
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

/// Clean two-part vertical hierarchy for setting rows:
/// Header row (icon badge + title + optional single status pill or chevron)
/// followed by full-width description text so copy never gets squeezed.
class _InfraItemTile extends StatelessWidget {
  const _InfraItemTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.statusLabel,
    this.highlightedStatus = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? statusLabel;
  final bool highlightedStatus;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isNavigable = onTap != null;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: isNavigable
                        ? colorScheme.primaryContainer.withValues(alpha: 0.7)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: isNavigable
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isNavigable
                          ? colorScheme.onSurface
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (statusLabel != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: highlightedStatus
                          ? colorScheme.primaryContainer
                          : colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      statusLabel!,
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: highlightedStatus
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                if (isNavigable) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
