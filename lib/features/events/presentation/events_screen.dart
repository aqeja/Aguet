import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/window_size.dart';
import '../../../core/models/camera_grouping.dart';
import '../../../core/models/frigate_event_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../live/streaming/adaptive_camera_player.dart';
import '../../settings/presentation/server_profiles_screen.dart';
import '../../settings/presentation/widgets/connection_status_pill.dart';
import '../../system/application/system_pulse_controller.dart';
import '../application/events_controller.dart';
import 'event_detail_panel.dart';
import 'recording_timeline_view.dart';
import 'widgets/event_object_badge.dart';

class EventsScreen extends ConsumerStatefulWidget {
  const EventsScreen({super.key});

  @override
  ConsumerState<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends ConsumerState<EventsScreen> {
  static const _commonLabels = ['person', 'car', 'dog', 'cat', 'package'];

  String _timeRangeLabel(AppLocalizations l10n, EventTimeRangePreset p) {
    return switch (p) {
      EventTimeRangePreset.today => l10n.filterTimeToday,
      EventTimeRangePreset.last24h => l10n.filterTime24h,
      EventTimeRangePreset.last7d => l10n.filterTime7d,
      EventTimeRangePreset.all => l10n.filterTimeAll,
    };
  }

  Future<void> _refresh() async {
    final mode = ref.read(eventsTabModeProvider);
    if (mode == EventsTabMode.events) {
      await ref.read(frigateEventsProvider.notifier).refresh();
    }
  }

  void _openEvent(FrigateEventItem event, {required bool isExpanded}) {
    if (isExpanded) {
      ref.read(selectedEventIdProvider.notifier).state = event.id;
    } else {
      context.push('/events/detail/${Uri.encodeComponent(event.id)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionControllerProvider);
    final isExpanded = context.isExpanded;
    final mode = ref.watch(eventsTabModeProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.eventsTitle),
        actions: [
          const ConnectionStatusPill(),
          if (connection.isConnected && mode != EventsTabMode.timeline)
            IconButton(
              tooltip: l10n.actionRefresh,
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _refresh,
            ),
        ],
      ),
      body: !connection.isConnected
          ? _DisconnectedEventsState(
              hasProfile: connection.profile != null,
              onAddServer: () => showServerProfileEditorSheet(context),
              onReconnect: () =>
                  ref.read(connectionControllerProvider.notifier).reconnect(),
            )
          : Column(
              children: [
                // Top mode selector: Events / Timeline
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<EventsTabMode>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: [
                        ButtonSegment(
                          value: EventsTabMode.events,
                          icon: const Icon(Icons.event_note_outlined, size: 16),
                          label: Text(
                            l10n.eventsTabEvents,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                        ButtonSegment(
                          value: EventsTabMode.timeline,
                          icon: const Icon(
                            Icons.view_timeline_outlined,
                            size: 16,
                          ),
                          label: Text(
                            l10n.eventsTabTimeline,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (sel) {
                        if (sel.isNotEmpty) {
                          ref.read(eventsTabModeProvider.notifier).state =
                              sel.first;
                        }
                      },
                    ),
                  ),
                ),

                // Filter rail for Events mode
                if (mode == EventsTabMode.events)
                  _FilterRail(
                    commonLabels: _commonLabels,
                    timeRangeLabel: (p) => _timeRangeLabel(l10n, p),
                  ),

                // Body content
                Expanded(
                  child: switch (mode) {
                    EventsTabMode.timeline => const RecordingTimelineView(),
                    EventsTabMode.events => _EventsMasterDetail(
                        isExpanded: isExpanded,
                        onOpenEvent: (e) =>
                            _openEvent(e, isExpanded: isExpanded),
                      ),
                  },
                ),
              ],
            ),
    );
  }
}

class _FilterRail extends ConsumerWidget {
  const _FilterRail({
    required this.commonLabels,
    required this.timeRangeLabel,
  });

  final List<String> commonLabels;
  final String Function(EventTimeRangePreset) timeRangeLabel;

  Future<void> _pickTimeRange(
    BuildContext context,
    WidgetRef ref,
    EventsFilterState filter,
  ) async {
    final l10n = context.l10n;
    final picked = await showModalBottomSheet<EventTimeRangePreset>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                l10n.filterSelectTimeTitle,
                style: Theme.of(ctx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            for (final preset in EventTimeRangePreset.values)
              ListTile(
                leading: Icon(
                  preset == filter.timeRange
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: preset == filter.timeRange
                      ? Theme.of(ctx).colorScheme.primary
                      : Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
                title: Text(timeRangeLabel(preset)),
                onTap: () => Navigator.of(ctx).pop(preset),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) {
      ref.read(eventsFilterProvider.notifier).state =
          filter.copyWith(timeRange: picked);
    }
  }

  Future<void> _pickCamera(
    BuildContext context,
    WidgetRef ref,
    EventsFilterState filter,
    List<String> cameraNames,
  ) async {
    final l10n = context.l10n;
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                l10n.filterSelectCameraTitle,
                style: Theme.of(ctx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              leading: Icon(
                filter.camera == null
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: filter.camera == null
                    ? Theme.of(ctx).colorScheme.primary
                    : Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
              title: Text(l10n.filterAllCameras),
              onTap: () => Navigator.of(ctx).pop('__all__'),
            ),
            for (final name in cameraNames)
              ListTile(
                leading: Icon(
                  filter.camera == name
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: filter.camera == name
                      ? Theme.of(ctx).colorScheme.primary
                      : Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
                title: Text(name),
                onTap: () => Navigator.of(ctx).pop(name),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) {
      ref.read(eventsFilterProvider.notifier).state = picked == '__all__'
          ? filter.copyWith(clearCamera: true)
          : filter.copyWith(camera: picked);
    }
  }

  Future<void> _pickObjectLabels(
    BuildContext context,
    WidgetRef ref,
    EventsFilterState filter,
  ) async {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context);
    final selected = Set<String>.from(filter.labels);

    final confirmed = await showModalBottomSheet<Set<String>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      l10n.filterSelectLabelsTitle,
                      style: Theme.of(ctx)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    if (selected.isNotEmpty)
                      TextButton(
                        onPressed: () => setSheetState(selected.clear),
                        child: Text(l10n.filterResetAction),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (final lbl in commonLabels)
                  Builder(
                    builder: (itemCtx) {
                      final visual = resolveEventObjectVisual(
                        lbl,
                        Theme.of(itemCtx).brightness,
                      );
                      final isChecked = selected.contains(lbl);
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: isChecked,
                        secondary: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: visual.background,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            visual.icon,
                            size: 17,
                            color: visual.foreground,
                          ),
                        ),
                        title: Text(localizeFrigateLabel(lbl, locale)),
                        onChanged: (v) {
                          setSheetState(() {
                            if (v == true) {
                              selected.add(lbl);
                            } else {
                              selected.remove(lbl);
                            }
                          });
                        },
                      );
                    },
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(selected),
                  child: Text(l10n.filterApplyAction),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != null) {
      ref.read(eventsFilterProvider.notifier).state =
          filter.copyWith(labels: confirmed);
    }
  }

  String _formatSelectedLabels(
    BuildContext context,
    AppLocalizations l10n,
    Set<String> labels,
  ) {
    if (labels.isEmpty) return l10n.filterAllLabels;
    final locale = Localizations.localeOf(context);
    final localized = [
      for (final lbl in commonLabels)
        if (labels.contains(lbl)) localizeFrigateLabel(lbl, locale),
      for (final lbl in labels)
        if (!commonLabels.contains(lbl)) localizeFrigateLabel(lbl, locale),
    ];
    if (localized.length <= 2) return localized.join('、');
    return '${localized.take(2).join('、')} +${localized.length - 2}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final filter = ref.watch(eventsFilterProvider);
    final notifier = ref.read(eventsFilterProvider.notifier);
    final layoutPrefs = ref.watch(cameraLayoutPreferencesProvider);
    final rawCameras = ref.watch(systemPulseProvider).valueOrNull?.cameras ?? [];
    final cameras = sortCamerasByOrder(rawCameras, layoutPrefs.cameraOrder);

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        children: [
          _FilterDropdownPill(
            icon: Icons.videocam_outlined,
            label: filter.camera ?? l10n.filterAllCameras,
            selected: filter.camera != null,
            onTap: () => _pickCamera(
              context,
              ref,
              filter,
              cameras.map((c) => c.name).toList(),
            ),
          ),
          const SizedBox(width: 8),
          _FilterDropdownPill(
            icon: Icons.schedule_rounded,
            label: timeRangeLabel(filter.timeRange),
            selected: filter.timeRange != EventTimeRangePreset.last24h,
            onTap: () => _pickTimeRange(context, ref, filter),
          ),
          const SizedBox(width: 8),
          _FilterDropdownPill(
            icon: Icons.sell_outlined,
            label: _formatSelectedLabels(context, l10n, filter.labels),
            selected: filter.labels.isNotEmpty,
            onTap: () => _pickObjectLabels(context, ref, filter),
          ),
          const SizedBox(width: 8),
          _FilterCheckboxPill(
            label: l10n.filterRetainedOnly,
            selected: filter.onlyRetained,
            onTap: () => notifier.state =
                filter.copyWith(onlyRetained: !filter.onlyRetained),
          ),
        ],
      ),
    );
  }
}

class _FilterDropdownPill extends StatelessWidget {
  const _FilterDropdownPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fg =
        selected ? colorScheme.onPrimaryContainer : colorScheme.onSurfaceVariant;
    final bg =
        selected ? colorScheme.primaryContainer : colorScheme.surfaceContainerLow;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.only(left: 10, right: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? null
                : Border.all(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurface,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterCheckboxPill extends StatelessWidget {
  const _FilterCheckboxPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.only(left: 6, right: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? colorScheme.primary.withValues(alpha: 0.7)
                  : colorScheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: Checkbox(
                  value: selected,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: (_) {},
                ),
              ),
              const SizedBox(width: 2),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected
                          ? colorScheme.primary
                          : colorScheme.onSurface,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EventsMasterDetail extends ConsumerWidget {
  const _EventsMasterDetail({
    required this.isExpanded,
    required this.onOpenEvent,
  });

  final bool isExpanded;
  final ValueChanged<FrigateEventItem> onOpenEvent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final eventsAsync = ref.watch(frigateEventsProvider);
    final selectedId = ref.watch(selectedEventIdProvider);

    return eventsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$err', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: () =>
                    ref.read(frigateEventsProvider.notifier).refresh(),
                child: Text(l10n.actionRetry),
              ),
            ],
          ),
        ),
      ),
      data: (feed) {
        final events = feed.items;
        if (events.isEmpty) {
          return _EmptyFeedCard(
            icon: Icons.history_rounded,
            title: l10n.eventsNoMatchesTitle,
            description: l10n.eventsNoMatchesDesc,
          );
        }

        if (ref.read(enableNativeStreamEnginesProvider)) {
          prewarmTopEventClips(ref, events, maxCount: 2);
        }

        final selectedEvent = isExpanded
            ? events.firstWhere(
                (e) => e.id == selectedId,
                orElse: () => events.first,
              )
            : null;

        final listPane = RefreshIndicator(
          onRefresh: () => ref.read(frigateEventsProvider.notifier).refresh(),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if ((notification is ScrollUpdateNotification ||
                      notification is OverscrollNotification) &&
                  notification.metrics.axis == Axis.vertical &&
                  notification.metrics.extentAfter < 400 &&
                  feed.hasMore &&
                  !feed.isLoadingMore &&
                  feed.loadMoreError == null) {
                ref.read(frigateEventsProvider.notifier).loadMore();
              }
              return false;
            },
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              itemCount: events.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                if (idx == events.length) {
                  return _FeedPaginationFooter(
                    itemCount: events.length,
                    hasMore: feed.hasMore,
                    isLoadingMore: feed.isLoadingMore,
                    hasError: feed.loadMoreError != null,
                    onLoadMore: () =>
                        ref.read(frigateEventsProvider.notifier).loadMore(),
                  );
                }
                final item = events[idx];
                return _EventCard(
                  event: item,
                  selected: isExpanded && selectedEvent?.id == item.id,
                  onTap: () => onOpenEvent(item),
                );
              },
            ),
          ),
        );

        if (!isExpanded) return listPane;

        return AdaptiveTwoPane(
          primary: listPane,
          secondary: selectedEvent == null
              ? const SizedBox.shrink()
              : EventDetailPanel(event: selectedEvent),
        );
      },
    );
  }
}

class _EventCard extends ConsumerWidget {
  const _EventCard({
    required this.event,
    required this.selected,
    required this.onTap,
  });

  final FrigateEventItem event;
  final bool selected;
  final VoidCallback onTap;

  String _formatTime(DateTime dt) {
    final l = dt.toLocal();
    final mo = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final h = l.hour.toString().padLeft(2, '0');
    final m = l.minute.toString().padLeft(2, '0');
    final s = l.second.toString().padLeft(2, '0');
    return '$mo-$d $h:$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final thumbAsync = ref.watch(eventThumbnailProvider(event.id));

    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected
          ? colorScheme.primaryContainer.withValues(alpha: 0.45)
          : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              // Clean unobstructed event thumbnail (clips are uniform 10s highlights)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 112,
                  height: 70,
                  child: ColoredBox(
                    color: colorScheme.surfaceContainerHighest,
                    child: thumbAsync.when(
                      loading: () => const Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                      error: (_, _) => Icon(
                        Icons.image_not_supported_outlined,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      data: (bytes) => bytes == null
                          ? Icon(
                              Icons.videocam_outlined,
                              color: colorScheme.onSurfaceVariant,
                            )
                          : Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EventObjectBadge(
                          label: event.label,
                          subLabel: event.subLabel,
                        ),
                        if (event.topScore > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            '${(event.topScore * 100).round()}%',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      event.camera,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatTime(event.startDateTime),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedPaginationFooter extends StatelessWidget {
  const _FeedPaginationFooter({
    required this.itemCount,
    required this.hasMore,
    required this.isLoadingMore,
    required this.hasError,
    required this.onLoadMore,
  });

  final int itemCount;
  final bool hasMore;
  final bool isLoadingMore;
  final bool hasError;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;

    if (isLoadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              l10n.eventsLoadingMore,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      );
    }

    if (hasError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              l10n.eventsLoadMoreFailed,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: onLoadMore,
              child: Text(l10n.actionRetry),
            ),
          ],
        ),
      );
    }

    if (hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: TextButton.icon(
            onPressed: onLoadMore,
            icon: const Icon(Icons.expand_more_rounded, size: 18),
            label: Text(l10n.eventsLoadMoreAction),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          l10n.eventsAllLoadedCount(itemCount),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
      ),
    );
  }
}

class _EmptyFeedCard extends StatelessWidget {
  const _EmptyFeedCard({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: colorScheme.primary),
              const SizedBox(height: 12),
              Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DisconnectedEventsState extends StatelessWidget {
  const _DisconnectedEventsState({
    required this.hasProfile,
    required this.onAddServer,
    required this.onReconnect,
  });

  final bool hasProfile;
  final VoidCallback onAddServer;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.history_rounded,
                size: 48,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.eventsEmptyTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.eventsEmptyDesc,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: hasProfile ? onReconnect : onAddServer,
                icon: Icon(
                  hasProfile ? Icons.refresh_rounded : Icons.add_rounded,
                  size: 18,
                ),
                label: Text(
                  hasProfile ? l10n.actionRetry : l10n.liveAddServerCta,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
