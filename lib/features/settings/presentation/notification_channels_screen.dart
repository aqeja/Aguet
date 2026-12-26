import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/notification_channel.dart';
import '../../../core/storage/notification_channel_store.dart';
import '../../../l10n/app_localizations.dart';

class NotificationChannelsScreen extends ConsumerWidget {
  const NotificationChannelsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final channels = ref.watch(notificationChannelsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.notificationsTitle)),
      floatingActionButton: channels.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _showChannelEditorSheet(context, ref),
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.notificationsAddChannel),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Card(
            color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.notifications_active_outlined,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.notificationsIntro,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            height: 1.45,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (channels.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.hub_outlined,
                      size: 44,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.notificationsEmptyTitle,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.notificationsEmptyDesc,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () => _showChannelEditorSheet(context, ref),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(l10n.notificationsAddChannel),
                    ),
                  ],
                ),
              ),
            )
          else
            for (final channel in channels) ...[
              _ChannelCard(
                channel: channel,
                onEdit: () => _showChannelEditorSheet(
                  context,
                  ref,
                  existing: channel,
                ),
              ),
              const SizedBox(height: 12),
            ],
        ],
      ),
    );
  }

  Future<void> _showChannelEditorSheet(
    BuildContext context,
    WidgetRef ref, {
    NotificationChannelConfig? existing,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _ChannelEditorSheet(existing: existing),
    );
  }
}

class _ChannelCard extends ConsumerStatefulWidget {
  const _ChannelCard({
    required this.channel,
    required this.onEdit,
  });

  final NotificationChannelConfig channel;
  final VoidCallback onEdit;

  @override
  ConsumerState<_ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends ConsumerState<_ChannelCard> {
  bool _testing = false;

  Future<void> _sendTest() async {
    final l10n = context.l10n;
    setState(() => _testing = true);
    final err = await ref
        .read(notificationChannelsProvider.notifier)
        .sendTestPush(widget.channel);
    if (!mounted) return;
    setState(() => _testing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          err == null ? l10n.channelTestSuccess : '${l10n.channelTestFailed}: $err',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final c = widget.channel;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    c.type == NotificationChannelType.feishuBot
                        ? Icons.send_rounded
                        : Icons.webhook_rounded,
                    size: 18,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.type == NotificationChannelType.feishuBot
                            ? l10n.channelTypeFeishu
                            : l10n.channelTypeWebhook,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: c.enabled,
                  onChanged: (v) => ref
                      .read(notificationChannelsProvider.notifier)
                      .toggleEnabled(c.id, v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              c.webhookUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontFamily: 'monospace',
                  ),
            ),
            if (c.cameraFilters.isNotEmpty || c.labelFilters.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in [...c.cameraFilters, ...c.labelFilters])
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        tag,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                ],
              ),
            ],
            const Divider(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _testing ? null : _sendTest,
                  icon: _testing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt_rounded, size: 17),
                  label: Text(l10n.channelSendTest),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final jsonStr = exportBridgeConfigJson(c);
                    await Clipboard.setData(ClipboardData(text: jsonStr));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.channelBridgeCopied)),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text(l10n.channelCopyBridgeJson),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text(l10n.actionEdit),
                ),
                IconButton(
                  tooltip: l10n.actionDelete,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: colorScheme.error,
                  ),
                  onPressed: () => ref
                      .read(notificationChannelsProvider.notifier)
                      .deleteChannel(c.id),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelEditorSheet extends ConsumerStatefulWidget {
  const _ChannelEditorSheet({this.existing});

  final NotificationChannelConfig? existing;

  @override
  ConsumerState<_ChannelEditorSheet> createState() =>
      _ChannelEditorSheetState();
}

class _ChannelEditorSheetState extends ConsumerState<_ChannelEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late NotificationChannelType _type;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _secretCtrl;
  late final TextEditingController _camerasCtrl;
  late final TextEditingController _labelsCtrl;
  late final TextEditingController _deepLinkCtrl;
  bool _secretDirty = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? NotificationChannelType.feishuBot;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _urlCtrl = TextEditingController(text: e?.webhookUrl ?? '');
    _secretCtrl = TextEditingController();
    _camerasCtrl = TextEditingController(text: e?.cameraFilters.join(', ') ?? '');
    _labelsCtrl = TextEditingController(text: e?.labelFilters.join(', ') ?? '');
    _deepLinkCtrl = TextEditingController(
      text: e?.deepLinkTemplate ?? 'aguet://event/{event_id}',
    );
    if (e != null && e.hasSigningSecret) {
      _loadExistingSecret(e.id);
    }
  }

  Future<void> _loadExistingSecret(String id) async {
    final s = await ref
        .read(notificationChannelsProvider.notifier)
        .readSigningSecret(id);
    if (mounted && s != null && s.isNotEmpty) {
      _secretCtrl.text = s;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _secretCtrl.dispose();
    _camerasCtrl.dispose();
    _labelsCtrl.dispose();
    _deepLinkCtrl.dispose();
    super.dispose();
  }

  List<String> _parseCsv(String raw) {
    return raw
        .split(RegExp(r'[,，]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final id = widget.existing?.id ??
        'ch_${DateTime.now().millisecondsSinceEpoch}';
    final channel = NotificationChannelConfig(
      id: id,
      name: _nameCtrl.text.trim(),
      type: _type,
      webhookUrl: _urlCtrl.text.trim(),
      enabled: widget.existing?.enabled ?? true,
      cameraFilters: _parseCsv(_camerasCtrl.text),
      labelFilters: _parseCsv(_labelsCtrl.text),
      deepLinkTemplate: _deepLinkCtrl.text.trim().isEmpty
          ? 'aguet://event/{event_id}'
          : _deepLinkCtrl.text.trim(),
      hasSigningSecret: widget.existing?.hasSigningSecret ?? false,
    );

    await ref.read(notificationChannelsProvider.notifier).saveChannel(
          channel,
          signingSecret:
              (_secretDirty || widget.existing == null) ? _secretCtrl.text : null,
        );

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.existing == null
                    ? l10n.notificationsAddChannel
                    : l10n.actionEdit,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              SegmentedButton<NotificationChannelType>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: NotificationChannelType.feishuBot,
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: Text(l10n.channelTypeFeishu, maxLines: 1),
                  ),
                  ButtonSegment(
                    value: NotificationChannelType.genericWebhook,
                    icon: const Icon(Icons.webhook_rounded, size: 16),
                    label: Text(l10n.channelTypeWebhook, maxLines: 1),
                  ),
                ],
                selected: {_type},
                onSelectionChanged: (sel) {
                  if (sel.isNotEmpty) setState(() => _type = sel.first);
                },
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.channelNameLabel,
                  hintText: '家庭安防飞书群',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? l10n.fieldRequired : null,
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.channelWebhookUrlLabel,
                  hintText:
                      'https://open.feishu.cn/open-apis/bot/v2/hook/...',
                ),
                validator: (v) {
                  final raw = v?.trim() ?? '';
                  final uri = Uri.tryParse(raw);
                  if (uri == null ||
                      (uri.scheme != 'http' && uri.scheme != 'https') ||
                      uri.host.isEmpty) {
                    return l10n.fieldInvalidUrl;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _secretCtrl,
                obscureText: true,
                onChanged: (_) => _secretDirty = true,
                decoration: InputDecoration(
                  labelText: l10n.channelSigningSecretLabel,
                ),
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _camerasCtrl,
                decoration: InputDecoration(
                  labelText: l10n.channelCameraFilterLabel,
                  hintText: 'front_door, backyard',
                ),
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _labelsCtrl,
                decoration: InputDecoration(
                  labelText: l10n.channelLabelFilterLabel,
                  hintText: 'person, car',
                ),
              ),
              const SizedBox(height: 26),
              TextFormField(
                controller: _deepLinkCtrl,
                decoration: InputDecoration(
                  labelText: l10n.channelDeepLinkTemplateLabel,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                    child: Text(l10n.actionCancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(l10n.actionSave),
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
