import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_info/app_updater.dart';
import '../../../../core/app_info/app_version_info.dart';
import '../../../../core/widgets/aguet_brand_icon.dart';
import '../../../../l10n/app_localizations.dart';

/// Presents Aguet's non-intrusive update prompt sheet where the user can review
/// release notes and manually trigger APK download & Android installation.
Future<void> showAppUpdateSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _AppUpdateSheet(),
  );
}

/// Dialog allowing users (especially self-hosted / open-source users) to set
/// a custom update manifest JSON or GitHub Releases API URL.
Future<void> showUpdateSourceDialog(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final currentCustom = ref.read(appUpdaterProvider).customManifestUrl;
  final controller = TextEditingController(text: currentCustom);

  final saved = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.updateSourceDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.updateSourceDialogDesc,
            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.updateSourceUrlLabel,
              hintText:
                  'https://github.com/<owner>/<repo>/releases/latest/download/latest.json',
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        if (currentCustom.isNotEmpty)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(''),
            child: Text(l10n.updateSourceReset),
          ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
          child: Text(l10n.actionSave),
        ),
      ],
    ),
  );
  controller.dispose();

  if (saved != null) {
    await ref.read(appUpdaterProvider.notifier).setCustomManifestUrl(saved);
  }
}

class _AppUpdateSheet extends ConsumerWidget {
  const _AppUpdateSheet();

  String _formatSizeMb(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final updateState = ref.watch(appUpdaterProvider);
    final notifier = ref.read(appUpdaterProvider.notifier);
    final currentVersion =
        ref.watch(appVersionInfoProvider).valueOrNull ?? kFallbackAppVersion;
    final release = updateState.latestRelease;

    if (release == null) {
      return const SizedBox.shrink();
    }

    final notes = release.notesFor(l10n.isZh);
    final sizeText = _formatSizeMb(release.apkSizeBytes);
    final isDownloading = updateState.status == AppUpdateStatus.downloading;
    final isReady = updateState.status == AppUpdateStatus.readyToInstall;
    final needsPerm = updateState.status == AppUpdateStatus.permissionRequired;
    final hasError = updateState.status == AppUpdateStatus.error;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AguetBrandIcon(size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.updateAvailableTitle,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${currentVersion.fullLabel}  →  ${release.fullLabel}',
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (sizeText.isNotEmpty)
                          Text(
                            sizeText,
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 210),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in notes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: colorScheme.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                line,
                                style: textTheme.bodySmall?.copyWith(
                                  height: 1.45,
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
          if (isDownloading) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: updateState.downloadProgress > 0
                    ? updateState.downloadProgress
                    : null,
                minHeight: 7,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  l10n.updateDownloadingLabel(
                    (updateState.downloadProgress * 100).round(),
                  ),
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                if (updateState.totalBytes > 0)
                  Text(
                    '${_formatSizeMb(updateState.receivedBytes)} / ${_formatSizeMb(updateState.totalBytes)}',
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ],
          if (needsPerm) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.tertiaryContainer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                l10n.updatePermissionHint,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onTertiaryContainer,
                  height: 1.4,
                ),
              ),
            ),
          ],
          if (hasError && updateState.errorMessage != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                updateState.errorMessage!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    if (isDownloading) {
                      notifier.cancelDownload();
                    } else {
                      notifier.dismissCurrentPrompt();
                      Navigator.of(context).pop();
                    }
                  },
                  child: Text(
                    isDownloading ? l10n.actionCancel : l10n.updateLaterAction,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: needsPerm
                    ? FilledButton.icon(
                        onPressed: () async {
                          await notifier.openInstallPermissionSettings();
                          if (context.mounted) {
                            await notifier.installDownloadedApk();
                          }
                        },
                        icon: const Icon(Icons.security_rounded, size: 18),
                        label: Text(l10n.updateGrantPermissionAction),
                      )
                    : FilledButton.icon(
                        onPressed: isDownloading
                            ? null
                            : () {
                                if (isReady) {
                                  notifier.installDownloadedApk();
                                } else {
                                  notifier.startDownloadAndInstall();
                                }
                              },
                        icon: Icon(
                          isReady
                              ? Icons.install_mobile_rounded
                              : Icons.system_update_rounded,
                          size: 18,
                        ),
                        label: Text(
                          isReady
                              ? l10n.updateInstallNowAction
                              : l10n.updateDownloadUpgradeAction,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
