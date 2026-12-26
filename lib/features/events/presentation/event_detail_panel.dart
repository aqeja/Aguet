import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/frigate_event_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../application/events_controller.dart';
import 'widgets/clip_video_player.dart';
import 'widgets/event_object_badge.dart';

/// Standalone full-page Event Detail screen used on phones and when launched
/// from an external Deep Link (`aguet://event/<id>`).
class EventDetailScreen extends ConsumerWidget {
  const EventDetailScreen({super.key, required this.eventId});

  final String eventId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final eventAsync = ref.watch(eventDetailProvider(eventId));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.eventsTabEvents)),
      body: eventAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('$err'),
          ),
        ),
        data: (event) {
          if (event == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_busy_outlined,
                      size: 48,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(l10n.eventNotFound),
                  ],
                ),
              ),
            );
          }
          return EventDetailPanel(
            event: event,
            onDeleted: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/events');
              }
            },
          );
        },
      ),
    );
  }
}

/// Event detail inspector shared between Tablet right-hand pane and Phone
/// detail screen: switches between Clip playback & Annotated Snapshot, displays
/// metadata, retain/delete controls, live camera jump, and Deep Link copy.
class EventDetailPanel extends ConsumerStatefulWidget {
  const EventDetailPanel({
    super.key,
    required this.event,
    this.onDeleted,
  });

  final FrigateEventItem event;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<EventDetailPanel> createState() => _EventDetailPanelState();
}

class _EventDetailPanelState extends ConsumerState<EventDetailPanel> {
  bool _showClip = true;
  bool _showBbox = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _showClip = widget.event.hasClip;
  }

  @override
  void didUpdateWidget(covariant EventDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.id != widget.event.id) {
      _showClip = widget.event.hasClip;
    }
  }

  String _formatDateTime(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi:$s';
  }

  Future<void> _confirmDelete(FrigateEventItem event) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.eventDeleteTitle),
        content: Text(l10n.eventDeleteDesc),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.actionDelete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final ok =
        await ref.read(frigateEventsProvider.notifier).deleteEvent(event.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.onDeleted?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final connection = ref.watch(connectionControllerProvider);
    final baseUrl = connection.activeBaseUrl;

    // Pick live state from list if retained status was toggled optimistically
    final liveList = ref.watch(frigateEventsProvider).valueOrNull?.items;
    final event = liveList?.firstWhere(
          (e) => e.id == widget.event.id,
          orElse: () => widget.event,
        ) ??
        widget.event;

    final snapshotAsync = ref.watch(eventSnapshotProvider((event.id, _showBbox)));
    final deepLink = 'aguet://event/${Uri.encodeComponent(event.id)}';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Media mode switcher: Clip vs Annotated Snapshot
        Row(
          children: [
            Expanded(
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment<bool>(
                    value: true,
                    enabled: event.hasClip,
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
                    label: Text(l10n.eventClipTab, maxLines: 1),
                  ),
                  ButtonSegment<bool>(
                    value: false,
                    icon: const Icon(Icons.photo_camera_outlined, size: 17),
                    label: Text(l10n.eventSnapshotTab, maxLines: 1),
                  ),
                ],
                selected: {_showClip && event.hasClip},
                onSelectionChanged: (sel) {
                  if (sel.isNotEmpty) {
                    setState(() => _showClip = sel.first);
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Clip player OR annotated snapshot (strictly server-side 20s window:
        // [startTime - 10s, startTime + 10s]: LAN defaults to ~0.2s zero-reencode
        // 3K faststart remux MP4, WAN defaults to VAAPI 1080p faststart MP4)
        if (_showClip && event.hasClip && baseUrl != null)
          ClipVideoPlayer(
            key: ValueKey('event_clip_${event.id}'),
            vodBaseUrl: buildPaddedEventVodBaseUrl(baseUrl, event),
            remuxClipUrl: buildPaddedEventRemuxClipUrl(baseUrl, event),
            compressedClipUrl: buildPaddedEventCompressedClipUrl(baseUrl, event),
            clipUrl: buildPaddedEventClipUrl(baseUrl, event),
            preferStandardClip: true,
            posterBytes: snapshotAsync.valueOrNull,
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ColoredBox(
                    color: Colors.black,
                    child: snapshotAsync.when(
                      loading: () => const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      ),
                      error: (_, _) => const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 40,
                        ),
                      ),
                      data: (bytes) => bytes == null
                          ? Center(
                              child: Text(
                                l10n.eventNoClipHint,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            )
                          : InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 4.0,
                              child: Image.memory(
                                bytes,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                secondary: Icon(
                  Icons.crop_free_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                title: Text(
                  l10n.eventShowBbox,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                value: _showBbox,
                onChanged: (v) => setState(() => _showBbox = v),
              ),
            ],
          ),

        const SizedBox(height: 16),

        // Structured summary card: Hero subject -> 2-column facts -> optional zones
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Row 1: Subject badge + confidence
                Row(
                  children: [
                    EventObjectBadge(
                      label: event.label,
                      subLabel: event.subLabel,
                      compact: false,
                    ),
                    if (event.topScore > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${(event.topScore * 100).round()}%',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),

                // Row 2: Balanced 2-column info tiles (Camera | Timestamp)
                Row(
                  children: [
                    Expanded(
                      child: _EventFactTile(
                        icon: Icons.videocam_outlined,
                        label: l10n.eventMetaCamera,
                        value: event.camera,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _EventFactTile(
                        icon: Icons.schedule_rounded,
                        label: l10n.eventMetaTime,
                        value: _formatDateTime(event.startDateTime)
                            .substring(5), // MM-DD HH:mm:ss
                      ),
                    ),
                  ],
                ),

                if (event.zones.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.layers_outlined,
                        size: 15,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        l10n.eventMetaZones,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final z in event.zones)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  z,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 14),

        // Primary Action Row: Jump to Timeline context + Live Camera + Retain
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
                onPressed: event.camera.trim().isEmpty
                    ? null
                    : () {
                        ref.read(timelineJumpRequestProvider.notifier).state =
                            TimelineJumpRequest(
                          cameraName: event.camera,
                          targetEpochSeconds: event.startTime.round(),
                          nonce: DateTime.now().microsecondsSinceEpoch,
                        );
                        ref.read(eventsTabModeProvider.notifier).state =
                            EventsTabMode.timeline;
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/events');
                        }
                      },
                icon: const Icon(Icons.view_timeline_rounded, size: 18),
                label: Text(
                  l10n.eventViewInTimeline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
                onPressed: () => context.push(
                  '/live/player/${Uri.encodeComponent(event.camera)}',
                ),
                icon: const Icon(Icons.live_tv_rounded, size: 18),
                label: Text(
                  l10n.eventOpenCamera,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        // Secondary Action Row: Retain + Copy Deep Link + Delete
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  backgroundColor: event.retainIndefinitely
                      ? colorScheme.tertiaryContainer.withValues(alpha: 0.45)
                      : null,
                  foregroundColor: event.retainIndefinitely
                      ? colorScheme.onTertiaryContainer
                      : null,
                ),
                onPressed: _busy
                    ? null
                    : () => ref
                        .read(frigateEventsProvider.notifier)
                        .toggleRetain(event),
                icon: Icon(
                  event.retainIndefinitely
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  size: 18,
                ),
                label: Text(
                  event.retainIndefinitely
                      ? l10n.eventRetained
                      : l10n.eventRetain,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  foregroundColor: colorScheme.onSurfaceVariant,
                ),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: deepLink));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.eventDeepLinkCopied)),
                  );
                },
                icon: const Icon(Icons.link_rounded, size: 18),
                label: Text(
                  l10n.eventCopyDeepLink,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 8),

        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.error,
            ),
            onPressed: _busy ? null : () => _confirmDelete(event),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text(l10n.actionDelete),
          ),
        ),
      ],
    );
  }
}

class _EventFactTile extends StatelessWidget {
  const _EventFactTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
      ),
    );
  }
}
