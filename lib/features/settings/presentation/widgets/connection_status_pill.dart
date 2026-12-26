import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/models/connection_state.dart';
import '../../../../core/network/connection_controller.dart';
import '../../../../l10n/app_localizations.dart';
import '../server_profiles_screen.dart';
import 'tofu_cert_dialog.dart';

class ConnectionStatusPill extends ConsumerWidget {
  const ConnectionStatusPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(connectionControllerProvider);
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    final ({IconData icon, String label, Color bg, Color fg}) visual =
        switch (connection.authStatus) {
      AuthStatus.untrustedCert => (
          icon: Icons.gpp_maybe_outlined,
          label: l10n.statusUntrustedCert,
          bg: colorScheme.tertiaryContainer,
          fg: colorScheme.onTertiaryContainer,
        ),
      AuthStatus.unauthenticated => (
          icon: Icons.lock_outline_rounded,
          label: l10n.statusAuthRequired,
          bg: colorScheme.errorContainer,
          fg: colorScheme.onErrorContainer,
        ),
      _ => switch (connection.routeMode) {
          ActiveRouteMode.unconfigured => (
              icon: Icons.cloud_off_rounded,
              label: l10n.statusUnconfigured,
              bg: colorScheme.surfaceContainerHighest,
              fg: colorScheme.onSurfaceVariant,
            ),
          ActiveRouteMode.probing => (
              icon: Icons.sync_rounded,
              label: l10n.statusProbing,
              bg: colorScheme.secondaryContainer,
              fg: colorScheme.onSecondaryContainer,
            ),
          ActiveRouteMode.lan => (
              icon: Icons.lan_outlined,
              label: connection.probeLatencyMs != null
                  ? '${l10n.statusLan} · ${connection.probeLatencyMs}ms'
                  : l10n.statusLan,
              bg: colorScheme.primaryContainer,
              fg: colorScheme.onPrimaryContainer,
            ),
          ActiveRouteMode.wan => (
              icon: Icons.public_rounded,
              label: connection.probeLatencyMs != null
                  ? '${l10n.statusWan} · ${connection.probeLatencyMs}ms'
                  : l10n.statusWan,
              bg: colorScheme.secondaryContainer,
              fg: colorScheme.onSecondaryContainer,
            ),
          ActiveRouteMode.offline => (
              icon: Icons.wifi_off_rounded,
              label: l10n.statusOffline,
              bg: colorScheme.errorContainer,
              fg: colorScheme.onErrorContainer,
            ),
        },
    };

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: visual.bg,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            if (connection.authStatus == AuthStatus.untrustedCert &&
                connection.pendingCert != null) {
              final approved = await showTofuCertificateDialog(
                context,
                certificate: connection.pendingCert!,
              );
              if (approved == true) {
                await ref
                    .read(connectionControllerProvider.notifier)
                    .trustPendingCertificate();
              }
              return;
            }
            if (connection.profile == null) {
              if (context.mounted) {
                await showServerProfileEditorSheet(context);
              }
              return;
            }
            if (context.mounted) {
              context.push('/settings/servers');
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(visual.icon, size: 16, color: visual.fg),
                const SizedBox(width: 6),
                Text(
                  visual.label,
                  maxLines: 1,
                  softWrap: false,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: visual.fg,
                        fontWeight: FontWeight.w600,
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
