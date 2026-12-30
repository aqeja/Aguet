import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/connection_state.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/network/frigate_api_client.dart';
import '../../../core/network/tls_tofu.dart';
import '../../../core/storage/secure_credential_store.dart';
import '../../../core/storage/server_profile_store.dart';
import '../../../l10n/app_localizations.dart';
import 'widgets/tofu_cert_dialog.dart';

Future<void> showServerProfileEditorSheet(
  BuildContext context, {
  ServerProfile? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _ServerProfileFormSheet(existing: existing),
  );
}

class ServerProfilesScreen extends ConsumerWidget {
  const ServerProfilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final profilesState = ref.watch(serverProfilesProvider);
    final connection = ref.watch(connectionControllerProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final isEmpty = profilesState.profiles.isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.serversTitle),
        actions: [
          if (profilesState.activeProfile != null)
            IconButton(
              tooltip: l10n.actionRefresh,
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () =>
                  ref.read(connectionControllerProvider.notifier).reconnect(),
            ),
        ],
      ),
      floatingActionButton: isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openProfileEditor(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.actionAdd),
            ),
      body: isEmpty
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.dns_outlined,
                        size: 56,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.serversEmptyTitle,
                        style: Theme.of(context).textTheme.titleLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.serversEmptyDesc,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () => _openProfileEditor(context, ref),
                        icon: const Icon(Icons.add_rounded),
                        label: Text(l10n.liveAddServerCta),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              itemCount: profilesState.profiles.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final profile = profilesState.profiles[index];
                final isActive =
                    profilesState.activeProfile?.id == profile.id;
                return _ServerProfileCard(
                  profile: profile,
                  isActive: isActive,
                  connection: isActive ? connection : null,
                  onSelect: () => ref
                      .read(serverProfilesProvider.notifier)
                      .setActiveProfile(profile.id),
                  onReconnect: isActive
                      ? () => ref
                          .read(connectionControllerProvider.notifier)
                          .reconnect()
                      : null,
                  onEdit: () =>
                      _openProfileEditor(context, ref, existing: profile),
                  onDelete: () => _confirmDelete(context, ref, profile),
                  onVerifyCert: isActive && connection.pendingCert != null
                      ? () async {
                          final approved = await showTofuCertificateDialog(
                            context,
                            certificate: connection.pendingCert!,
                          );
                          if (approved == true) {
                            await ref
                                .read(connectionControllerProvider.notifier)
                                .trustPendingCertificate();
                          }
                        }
                      : null,
                );
              },
            ),
    );
  }

  Future<void> _openProfileEditor(
    BuildContext context,
    WidgetRef ref, {
    ServerProfile? existing,
  }) {
    return showServerProfileEditorSheet(context, existing: existing);
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ServerProfile profile,
  ) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.serverDeleteConfirmTitle),
        content: Text(l10n.serverDeleteConfirmDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.actionDelete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(serverProfilesProvider.notifier).deleteProfile(profile.id);
    }
  }
}

enum _ServerCardMenuAction { reconnect, delete }

class _ServerProfileCard extends StatelessWidget {
  const _ServerProfileCard({
    required this.profile,
    required this.isActive,
    required this.connection,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
    this.onReconnect,
    this.onVerifyCert,
  });

  final ServerProfile profile;
  final bool isActive;
  final ActiveConnectionState? connection;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onReconnect;
  final VoidCallback? onVerifyCert;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final isConnected = isActive && (connection?.isConnected ?? false);
    final isUntrusted =
        isActive && connection?.authStatus == AuthStatus.untrustedCert;
    final hasError = isActive &&
        connection?.errorMessage != null &&
        connection!.authStatus != AuthStatus.authenticated &&
        !isUntrusted;

    final Color statusColor;
    final String statusSummary;
    if (isConnected) {
      statusColor = isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
      final routeText = connection!.routeMode == ActiveRouteMode.lan
          ? l10n.statusLan
          : l10n.statusWan;
      final latency = connection!.probeLatencyMs != null
          ? ' ${connection!.probeLatencyMs}ms'
          : '';
      final ver = connection!.frigateVersion != null
          ? ' · Frigate ${connection!.frigateVersion}'
          : '';
      statusSummary = '${l10n.serverConnectedLabel} · $routeText$latency$ver';
    } else if (isUntrusted) {
      statusColor = isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
      statusSummary = l10n.statusUntrustedCert;
    } else if (hasError) {
      statusColor = colorScheme.error;
      statusSummary = l10n.statusOffline;
    } else if (isActive) {
      statusColor = colorScheme.primary;
      statusSummary = l10n.statusProbing;
    } else {
      statusColor = colorScheme.onSurfaceVariant;
      statusSummary = l10n.serverStandbyLabel;
    }

    final routeLabel = switch (profile.routePreference) {
      RoutePreference.auto =>
        '${l10n.routeAuto} (${profile.lanProbeTimeoutMs}ms)',
      RoutePreference.forceLan => l10n.routeForceLan,
      RoutePreference.forceWan => l10n.routeForceWan,
    };

    return Card(
      elevation: 0,
      color: isActive
          ? colorScheme.primaryContainer.withValues(alpha: isDark ? 0.22 : 0.28)
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isActive
              ? colorScheme.primary.withValues(alpha: 0.45)
              : colorScheme.outlineVariant.withValues(alpha: 0.55),
          width: isActive ? 1.4 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Hero header: Emoji avatar + Name + Live colored status + Active pill + safe ⋯ menu
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: isActive
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    profile.iconEmoji,
                    style: const TextStyle(fontSize: 21),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              profile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (isActive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primary,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                l10n.serverActiveBadge,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: colorScheme.onPrimary,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 10.5,
                                    ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: statusColor,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              statusSummary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: isConnected || isUntrusted || hasError
                                        ? statusColor
                                        : colorScheme.onSurfaceVariant,
                                    fontWeight: isConnected || isUntrusted
                                        ? FontWeight.w500
                                        : FontWeight.w400,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<_ServerCardMenuAction>(
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  onSelected: (action) {
                    switch (action) {
                      case _ServerCardMenuAction.reconnect:
                        onReconnect?.call();
                      case _ServerCardMenuAction.delete:
                        onDelete();
                    }
                  },
                  itemBuilder: (ctx) => [
                    if (isActive && onReconnect != null)
                      PopupMenuItem(
                        value: _ServerCardMenuAction.reconnect,
                        child: Row(
                          children: [
                            const Icon(Icons.refresh_rounded, size: 18),
                            const SizedBox(width: 10),
                            Text(l10n.serverReconnectAction),
                          ],
                        ),
                      ),
                    PopupMenuItem(
                      value: _ServerCardMenuAction.delete,
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colorScheme.error,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            l10n.actionDelete,
                            style: TextStyle(color: colorScheme.error),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 12),

            // 2. Clean tonal endpoint inset box (LAN / WAN)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: isDark ? 0.45 : 0.78),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _UrlLine(
                    badgeLabel: l10n.statusLan,
                    badgeBg: colorScheme.secondaryContainer,
                    badgeFg: colorScheme.onSecondaryContainer,
                    url: profile.normalizedLanUrl,
                  ),
                  if (profile.hasWanUrl) ...[
                    const SizedBox(height: 7),
                    _UrlLine(
                      badgeLabel: l10n.statusWan,
                      badgeBg: colorScheme.tertiaryContainer,
                      badgeFg: colorScheme.onTertiaryContainer,
                      url: profile.normalizedWanUrl!,
                    ),
                  ],
                  if (profile.hasFallbackWanUrl) ...[
                    const SizedBox(height: 7),
                    _UrlLine(
                      badgeLabel: l10n.statusWanFallback,
                      badgeBg: colorScheme.surfaceContainerHighest,
                      badgeFg: colorScheme.onSurfaceVariant,
                      url: profile.normalizedFallbackWanUrl!,
                    ),
                  ],
                ],
              ),
            ),

            // 3. Quiet single-line metadata row (zero bulky Chips)
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.alt_route_rounded,
                  size: 14,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    routeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                if (profile.trustedCertSha256 != null) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '·',
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                  Icon(
                    Icons.verified_user_outlined,
                    size: 14,
                    color: isDark
                        ? const Color(0xFF4ADE80)
                        : const Color(0xFF15803D),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    l10n.serverCertVerifiedShort,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: isDark
                              ? const Color(0xFF4ADE80)
                              : const Color(0xFF15803D),
                          fontWeight: FontWeight.w500,
                        ),
                  ),
                ],
              ],
            ),

            if (hasError) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        connection!.errorMessage!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colorScheme.onErrorContainer,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),

            // 4. Purposeful, strictly aligned action bar (Primary vs Secondary)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                children: [
                  if (onVerifyCert != null) ...[
                    Expanded(
                      flex: 3,
                      child: FilledButton.icon(
                        onPressed: onVerifyCert,
                        icon: const Icon(Icons.shield_outlined, size: 17),
                        label: Text(
                          l10n.statusUntrustedCert,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: OutlinedButton.icon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: Text(l10n.actionEdit),
                      ),
                    ),
                  ] else if (!isActive) ...[
                    Expanded(
                      flex: 3,
                      child: FilledButton.icon(
                        onPressed: onSelect,
                        icon: const Icon(Icons.check_circle_outline, size: 17),
                        label: Text(
                          l10n.serverSetActive,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: OutlinedButton.icon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: Text(l10n.actionEdit),
                      ),
                    ),
                  ] else ...[
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: Text(l10n.actionEdit),
                      ),
                    ),
                    if (onReconnect != null) ...[
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: onReconnect,
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: Text(l10n.serverReconnectAction),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UrlLine extends StatelessWidget {
  const _UrlLine({
    required this.badgeLabel,
    required this.badgeBg,
    required this.badgeFg,
    required this.url,
  });

  final String badgeLabel;
  final Color badgeBg;
  final Color badgeFg;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            badgeLabel,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: badgeFg,
                  fontWeight: FontWeight.w600,
                  fontSize: 10.5,
                ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
          ),
        ),
      ],
    );
  }
}

class _TestResultBanner {
  const _TestResultBanner({
    required this.success,
    required this.message,
  });

  final bool success;
  final String message;
}

class _ServerProfileFormSheet extends ConsumerStatefulWidget {
  const _ServerProfileFormSheet({this.existing});

  final ServerProfile? existing;

  @override
  ConsumerState<_ServerProfileFormSheet> createState() =>
      _ServerProfileFormSheetState();
}

class _ServerProfileFormSheetState
    extends ConsumerState<_ServerProfileFormSheet> {
  static const _presetEmojis = <String>[
    '🏠',
    '🏡',
    '🏢',
    '🏬',
    '🏭',
    '🏕️',
    '🚗',
    '🚪',
    '🛡️',
    '🐾',
    '🌿',
    '📡',
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _lanUrlController;
  late final TextEditingController _wanUrlController;
  late final TextEditingController _fallbackWanUrlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _ssidsController;
  late final TextEditingController _timeoutController;

  late String _selectedEmoji;
  late RoutePreference _routePreference;
  late bool _enableSsidHint;
  String? _trustedCertSha256;
  bool _obscurePassword = true;
  bool _saving = false;
  bool _testing = false;
  _TestResultBanner? _testResult;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    _selectedEmoji = p?.iconEmoji ?? '🏠';
    _nameController = TextEditingController(text: p?.name ?? '');
    _lanUrlController = TextEditingController(text: p?.lanUrl ?? '');
    _wanUrlController = TextEditingController(text: p?.wanUrl ?? '');
    _fallbackWanUrlController =
        TextEditingController(text: p?.fallbackWanUrl ?? '');
    _usernameController = TextEditingController(text: p?.username ?? 'admin');
    _passwordController = TextEditingController();
    _ssidsController =
        TextEditingController(text: p?.lanSsids.join(', ') ?? '');
    _timeoutController = TextEditingController(
      text: (p?.lanProbeTimeoutMs ?? 300).toString(),
    );
    _routePreference = p?.routePreference ?? RoutePreference.auto;
    _enableSsidHint = p?.enableSsidHint ?? false;
    _trustedCertSha256 = p?.trustedCertSha256;

    if (p != null) {
      _loadSavedPassword(p.id);
    }
  }

  Future<void> _loadSavedPassword(String profileId) async {
    final saved = await ref.read(credentialStoreProvider).readPassword(profileId);
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty && _passwordController.text.isEmpty) {
      setState(() {
        _passwordController.text = saved;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _lanUrlController.dispose();
    _wanUrlController.dispose();
    _fallbackWanUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _ssidsController.dispose();
    _timeoutController.dispose();
    super.dispose();
  }

  ServerProfile _buildDraftProfile() {
    final id = widget.existing?.id ??
        'srv_${DateTime.now().microsecondsSinceEpoch}';
    final ssids = _ssidsController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final timeout =
        (int.tryParse(_timeoutController.text.trim()) ?? 300).clamp(150, 2000);
    final wanText = _wanUrlController.text.trim();
    final fallbackWanText = _fallbackWanUrlController.text.trim();

    return ServerProfile(
      id: id,
      name: _nameController.text.trim().isEmpty
          ? 'Frigate'
          : _nameController.text.trim(),
      iconEmoji: _selectedEmoji,
      lanUrl: ServerProfile.normalizeBaseUrl(_lanUrlController.text),
      wanUrl: wanText.isEmpty ? null : ServerProfile.normalizeBaseUrl(wanText),
      fallbackWanUrl: fallbackWanText.isEmpty
          ? null
          : ServerProfile.normalizeBaseUrl(fallbackWanText),
      username: _usernameController.text.trim(),
      trustedCertSha256: _trustedCertSha256,
      lanSsids: ssids,
      enableSsidHint: _enableSsidHint,
      lanProbeTimeoutMs: timeout,
      routePreference: _routePreference,
    );
  }

  Future<void> _testConnection() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _testing = true;
      _testResult = null;
    });

    final l10n = context.l10n;
    try {
      var draft = _buildDraftProfile();
      final router = ref.read(lanWanRouterProvider);
      var resolution = await router.resolve(draft);

      if (!mounted) return;

      // Prompt TOFU certificate verification inline during connection test.
      if (resolution.untrustedCert != null) {
        setState(() => _testing = false);
        final approved = await showTofuCertificateDialog(
          context,
          certificate: resolution.untrustedCert!,
        );
        if (!mounted) return;

        if (approved != true) {
          setState(() {
            _testResult = _TestResultBanner(
              success: false,
              message: l10n.testCertDeclined,
            );
          });
          return;
        }

        setState(() => _testing = true);
        _trustedCertSha256 = resolution.untrustedCert!.sha256Fingerprint;
        draft = draft.copyWith(trustedCertSha256: _trustedCertSha256);
        resolution = await router.resolve(draft);
        if (!mounted) return;
      }

      if (resolution.mode == ActiveRouteMode.offline ||
          resolution.baseUrl == null) {
        setState(() {
          _testResult = _TestResultBanner(
            success: false,
            message: resolution.errorMessage ?? l10n.testUnreachable,
          );
        });
        return;
      }

      // Test Frigate API + JWT authentication using a temporary credential store.
      final tempStore = InMemoryCredentialStore();
      if (_passwordController.text.isNotEmpty) {
        await tempStore.writePassword(draft.id, _passwordController.text);
      }

      final client = ref.read(frigateClientFactoryProvider)(
        profile: draft,
        baseUrl: resolution.baseUrl!,
        credentialStore: tempStore,
      );

      try {
        final version = await client.getVersion();
        if (!mounted) return;
        final routeLabel = resolution.mode == ActiveRouteMode.lan
            ? l10n.statusLan
            : l10n.statusWan;
        final latencyPart = resolution.latencyMs != null
            ? ' (${resolution.latencyMs}ms)'
            : '';
        setState(() {
          _testResult = _TestResultBanner(
            success: true,
            message:
                '${l10n.testSuccessPrefix} · $routeLabel$latencyPart · Frigate $version',
          );
        });
      } on UntrustedCertificateException catch (e) {
        if (!mounted) return;
        final approved = await showTofuCertificateDialog(
          context,
          certificate: e.certificate,
        );
        if (approved == true && mounted) {
          setState(() {
            _trustedCertSha256 = e.certificate.sha256Fingerprint;
          });
          await _testConnection();
          return;
        }
        if (mounted) {
          setState(() {
            _testResult = _TestResultBanner(
              success: false,
              message: l10n.testCertDeclined,
            );
          });
        }
      } on FrigateAuthException {
        if (!mounted) return;
        setState(() {
          _testResult = _TestResultBanner(
            success: false,
            message: l10n.testAuthFailed,
          );
        });
      } finally {
        client.close();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testResult = _TestResultBanner(
          success: false,
          message: e.toString(),
        );
      });
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final profile = _buildDraftProfile();

    await ref.read(serverProfilesProvider.notifier).upsertProfile(
          profile,
          password: _passwordController.text.isEmpty
              ? null
              : _passwordController.text,
          setActive: widget.existing == null,
        );

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 24),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.existing == null
                    ? l10n.serverFormAddTitle
                    : l10n.serverFormEditTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 20),
              Text(
                l10n.serverEmojiLabel,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _presetEmojis.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final emoji = _presetEmojis[index];
                    final selected = emoji == _selectedEmoji;
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => _selectedEmoji = emoji),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: selected
                              ? colorScheme.primaryContainer
                              : colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: selected ? 1.6 : 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          emoji,
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: l10n.serverNameLabel,
                  hintText: l10n.serverNameHint,
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? l10n.serverFieldRequired
                    : null,
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _lanUrlController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.serverLanUrlLabel,
                  hintText: l10n.serverLanUrlHint,
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return l10n.serverFieldRequired;
                  }
                  return ServerProfile.isValidHttpUrl(v)
                      ? null
                      : l10n.serverInvalidUrl;
                },
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _wanUrlController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.serverWanUrlLabel,
                  hintText: l10n.serverWanUrlHint,
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  return ServerProfile.isValidHttpUrl(v)
                      ? null
                      : l10n.serverInvalidUrl;
                },
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _fallbackWanUrlController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.serverFallbackWanUrlLabel,
                  hintText: l10n.serverFallbackWanUrlHint,
                  helperText: l10n.serverFallbackWanUrlHelper,
                  helperMaxLines: 2,
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  return ServerProfile.isValidHttpUrl(v)
                      ? null
                      : l10n.serverInvalidUrl;
                },
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _usernameController,
                decoration: InputDecoration(
                  labelText: l10n.serverUsernameLabel,
                  hintText: l10n.serverUsernameHint,
                ),
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                obscuringCharacter: '*',
                decoration: InputDecoration(
                  labelText: l10n.serverPasswordLabel,
                  hintText: widget.existing != null
                      ? l10n.serverPasswordHint
                      : null,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () => setState(
                      () => _obscurePassword = !_obscurePassword,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                l10n.serverRoutePrefLabel,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<RoutePreference>(
                  segments: [
                    ButtonSegment(
                      value: RoutePreference.auto,
                      label: Text(l10n.routeAuto),
                    ),
                    ButtonSegment(
                      value: RoutePreference.forceLan,
                      label: Text(l10n.routeForceLan),
                    ),
                    ButtonSegment(
                      value: RoutePreference.forceWan,
                      label: Text(l10n.routeForceWan),
                    ),
                  ],
                  selected: {_routePreference},
                  onSelectionChanged: (s) {
                    if (s.isNotEmpty) {
                      setState(() => _routePreference = s.first);
                    }
                  },
                ),
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _timeoutController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.serverProbeTimeoutLabel,
                ),
              ),
              const SizedBox(height: 18),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.serverEnableSsidHint),
                subtitle: Text(l10n.serverEnableSsidHintDesc),
                value: _enableSsidHint,
                onChanged: (v) => setState(() => _enableSsidHint = v),
              ),
              if (_enableSsidHint) ...[
                const SizedBox(height: 18),
                TextFormField(
                  controller: _ssidsController,
                  decoration: InputDecoration(
                    labelText: l10n.serverLanSsidsLabel,
                    hintText: 'HomeWiFi, HomeWiFi_5G',
                  ),
                ),
              ],
              if (_trustedCertSha256 != null) ...[
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(l10n.serverTrustedCertLabel),
                  subtitle: Text(
                    _trustedCertSha256!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  trailing: TextButton(
                    onPressed: () => setState(() => _trustedCertSha256 = null),
                    child: Text(l10n.serverClearCert),
                  ),
                ),
              ],
              if (_testResult != null) ...[
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _testResult!.success
                        ? colorScheme.primaryContainer.withValues(alpha: 0.6)
                        : colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _testResult!.success
                            ? Icons.check_circle_rounded
                            : Icons.error_outline_rounded,
                        size: 20,
                        color: _testResult!.success
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _testResult!.message,
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: _testResult!.success
                                        ? colorScheme.onPrimaryContainer
                                        : colorScheme.onErrorContainer,
                                  ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: (_testing || _saving) ? null : _testConnection,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering_rounded, size: 18),
                      label: Text(
                        _testing
                            ? l10n.testingConnection
                            : l10n.actionTestConnection,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (_saving || _testing) ? null : _submit,
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(l10n.actionSave),
                    ),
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
