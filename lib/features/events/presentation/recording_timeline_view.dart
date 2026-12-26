import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/layout/window_size.dart';
import '../../../core/models/frigate_event_models.dart';
import '../../../core/models/frigate_models.dart';
import '../../../core/network/connection_controller.dart';
import '../../../l10n/app_localizations.dart';
import '../../system/application/system_pulse_controller.dart';
import '../application/events_controller.dart';
import 'widgets/clip_video_player.dart';

enum _TimelineZoom {
  day24h(24 * 3600),
  span6h(6 * 3600),
  span1h(3600);

  const _TimelineZoom(this.spanSeconds);
  final int spanSeconds;
}

const String _kRolling24hKey = '__rolling_24h__';

/// Computes the continuous recording timeline window `(startEpoch, endEpoch)`.
///
/// - When [isRolling24h] is `true`, returns `[now - 24h, now]` so the ruler
///   always spans the real trailing 24 hours across yesterday and today with
///   zero empty future hours.
/// - When viewing a specific calendar day, returns `[day 00:00, min(day 24:00, now)]`.
(int start, int end) computeTimelineRangeBounds({
  required bool isRolling24h,
  required DateTime dayStartLocal,
  required DateTime nowLocal,
}) {
  final nowSec = nowLocal.millisecondsSinceEpoch ~/ 1000;
  if (isRolling24h) {
    return (nowSec - 24 * 3600, nowSec);
  }
  final startSec = dayStartLocal.millisecondsSinceEpoch ~/ 1000;
  final rawEndSec =
      dayStartLocal.add(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000;
  final clampedEnd = rawEndSec > nowSec && startSec < nowSec
      ? nowSec
      : rawEndSec;
  return (startSec, clampedEnd > startSec ? clampedEnd : startSec + 3600);
}

@immutable
class _HourBucketSlice {
  const _HourBucketSlice({
    required this.startEpoch,
    required this.endEpoch,
    required this.durationSeconds,
    required this.objects,
    required this.events,
  });

  final int startEpoch;
  final int endEpoch;
  final int durationSeconds;
  final int objects;
  final int events;
}

/// Interactive continuous recording timeline & VOD playback view:
/// - Defaults to a rolling trailing 24-hour window (`[now - 24h, now]`) when
///   recent recordings exist, seamlessly spanning yesterday and today with
///   zero wasted future hours.
/// - Also supports switching to any historical day from Frigate's summary.
/// - Sticky video player (top on phones, left pane on tablets), draggable
///   `24h / 6h / 1h` time ruler, `-30s / +30s / Prev / Next` step controls,
///   and one-tap jump from Event Detail.
class RecordingTimelineView extends ConsumerStatefulWidget {
  const RecordingTimelineView({super.key});

  @override
  ConsumerState<RecordingTimelineView> createState() =>
      _RecordingTimelineViewState();
}

class _RecordingTimelineViewState extends ConsumerState<RecordingTimelineView> {
  static const int _playbackChunkSec = 300; // 5-minute smooth VOD window

  String? _selectedCamera;
  String? _selectedDayKey; // `_kRolling24hKey` or ISO `YYYY-MM-DD`
  int? _cursorEpochSec;
  int? _draggingEpochSec;
  (int start, int end)? _activeWindow;
  _TimelineZoom _zoom = _TimelineZoom.day24h;
  bool _onlyActivity = false;
  int _lastConsumedJumpNonce = -1;

  DateTime? _parseIsoDay(String day) {
    final parts = day.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  String _formatIsoDay(DateTime dt) {
    final local = dt.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  String _hhmmss(int epochSec) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000).toLocal();
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  String _mmddHhmmss(int epochSec, {required bool includeDate}) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000).toLocal();
    final time = _hhmmss(epochSec);
    if (!includeDate) return time;
    final md =
        '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    return '$md $time';
  }

  String _hhmm(int epochSec) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000).toLocal();
    return '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }

  String _axisLabel(int epochSec, {required bool showDate}) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000).toLocal();
    final hhmm = _hhmm(epochSec);
    if (!showDate) return hhmm;
    final md =
        '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    return '$md $hhmm';
  }

  /// Collects all hour buckets from [days] that overlap `[rangeStart, rangeEnd]`.
  List<_HourBucketSlice> _collectHourSlices({
    required List<FrigateRecordingDaySummary> days,
    required int rangeStart,
    required int rangeEnd,
  }) {
    final slices = <_HourBucketSlice>[];
    for (final dayObj in days) {
      final base = _parseIsoDay(dayObj.day);
      if (base == null) continue;
      final dayStart = base.millisecondsSinceEpoch ~/ 1000;
      for (final hr in dayObj.hours) {
        if (hr.durationSeconds <= 0) continue;
        final hStart = dayStart + hr.hour * 3600;
        final hEnd = hStart + 3600;
        if (hEnd <= rangeStart || hStart >= rangeEnd) continue;
        slices.add(
          _HourBucketSlice(
            startEpoch: hStart,
            endEpoch: hEnd,
            durationSeconds: hr.durationSeconds,
            objects: hr.objects,
            events: hr.events,
          ),
        );
      }
    }
    slices.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
    return slices;
  }

  bool _hasRecordingsInLast24h(
    List<FrigateRecordingDaySummary> days,
    DateTime nowLocal,
  ) {
    final nowSec = nowLocal.millisecondsSinceEpoch ~/ 1000;
    final slices = _collectHourSlices(
      days: days,
      rangeStart: nowSec - 24 * 3600,
      rangeEnd: nowSec,
    );
    return slices.isNotEmpty;
  }

  (int start, int end) _buildPlaybackWindow({
    required int targetEpochSec,
    required int rangeStart,
    required int rangeEnd,
  }) {
    final maxStart = (rangeEnd - 15).clamp(rangeStart, rangeEnd);
    final safeStart = targetEpochSec.clamp(rangeStart, maxStart);
    final safeEnd = (safeStart + _playbackChunkSec).clamp(
      safeStart + 15,
      rangeEnd > safeStart ? rangeEnd : safeStart + 15,
    );
    return (safeStart, safeEnd);
  }

  void _seekToEpoch({
    required String dayKey,
    required int targetEpochSec,
    required (int start, int end) rangeBounds,
  }) {
    final win = _buildPlaybackWindow(
      targetEpochSec: targetEpochSec,
      rangeStart: rangeBounds.$1,
      rangeEnd: rangeBounds.$2,
    );
    setState(() {
      _selectedDayKey = dayKey;
      _cursorEpochSec = win.$1;
      _draggingEpochSec = null;
      _activeWindow = win;
    });
  }

  void _applyPendingJump(TimelineJumpRequest? jump) {
    if (jump == null || jump.nonce == _lastConsumedJumpNonce) return;
    _lastConsumedJumpNonce = jump.nonce;

    final nowLocal = DateTime.now();
    final nowSec = nowLocal.millisecondsSinceEpoch ~/ 1000;
    final inRolling24h = jump.targetEpochSeconds >= nowSec - 24 * 3600 &&
        jump.targetEpochSeconds <= nowSec;

    final targetDt = DateTime.fromMillisecondsSinceEpoch(
      jump.targetEpochSeconds * 1000,
    ).toLocal();
    final targetDay = _formatIsoDay(targetDt);
    final dayStartLocal = DateTime(targetDt.year, targetDt.month, targetDt.day);
    final rangeBounds = computeTimelineRangeBounds(
      isRolling24h: inRolling24h,
      dayStartLocal: dayStartLocal,
      nowLocal: nowLocal,
    );
    // Start 10 seconds before event trigger so context is immediately visible.
    final win = _buildPlaybackWindow(
      targetEpochSec: jump.targetEpochSeconds - 10,
      rangeStart: rangeBounds.$1,
      rangeEnd: rangeBounds.$2,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _selectedCamera = jump.cameraName;
        _selectedDayKey = inRolling24h ? _kRolling24hKey : targetDay;
        _cursorEpochSec = win.$1;
        _draggingEpochSec = null;
        _activeWindow = win;
        _zoom = _TimelineZoom.span1h;
      });
    });
  }

  int _resolveDefaultCursor({
    required List<_HourBucketSlice> slices,
    required (int start, int end) rangeBounds,
  }) {
    if (slices.isEmpty) return rangeBounds.$1;
    final latest = slices.last;
    final latestEnd = (latest.startEpoch + latest.durationSeconds)
        .clamp(latest.startEpoch, rangeBounds.$2);
    return (latestEnd - _playbackChunkSec).clamp(
      rangeBounds.$1,
      latestEnd > rangeBounds.$1 ? latestEnd : rangeBounds.$1,
    );
  }

  (int start, int end) _computeVisibleRange({
    required int rangeStart,
    required int rangeEnd,
    required int anchorEpoch,
  }) {
    final totalSpan = (rangeEnd - rangeStart).clamp(60, 24 * 3600);
    final span = _zoom.spanSeconds;
    if (span >= totalSpan) {
      return (rangeStart, rangeEnd);
    }
    var start = anchorEpoch - (span ~/ 2);
    if (start < rangeStart) start = rangeStart;
    if (start + span > rangeEnd) start = rangeEnd - span;
    return (start, start + span);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final connection = ref.watch(connectionControllerProvider);
    final baseUrl = connection.activeBaseUrl;
    final cameras = ref.watch(systemPulseProvider).valueOrNull?.cameras ?? [];
    final jumpReq = ref.watch(timelineJumpRequestProvider);

    _applyPendingJump(jumpReq);

    if (cameras.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.timelineNoRecordings),
        ),
      );
    }

    final activeCam =
        (_selectedCamera != null && cameras.any((c) => c.name == _selectedCamera))
            ? _selectedCamera!
            : cameras.first.name;

    final summaryAsync = ref.watch(recordingSummaryProvider(activeCam));

    return summaryAsync.when(
      loading: () => Column(
        children: [
          _buildTopSelectors(
            context: context,
            cameras: cameras,
            activeCam: activeCam,
            days: const [],
            hasRolling24h: false,
            activeDayKey: null,
          ),
          const Expanded(
            child: Center(child: CircularProgressIndicator()),
          ),
        ],
      ),
      error: (err, _) => Column(
        children: [
          _buildTopSelectors(
            context: context,
            cameras: cameras,
            activeCam: activeCam,
            days: const [],
            hasRolling24h: false,
            activeDayKey: null,
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, color: colorScheme.error),
                    const SizedBox(width: 12),
                    Expanded(child: Text('$err')),
                    IconButton(
                      tooltip: l10n.actionRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () =>
                          ref.invalidate(recordingSummaryProvider(activeCam)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      data: (days) {
        if (days.isEmpty) {
          return Column(
            children: [
              _buildTopSelectors(
                context: context,
                cameras: cameras,
                activeCam: activeCam,
                days: const [],
                hasRolling24h: false,
                activeDayKey: null,
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(l10n.timelineNoRecordings),
                  ),
                ),
              ),
            ],
          );
        }

        final nowLocal = DateTime.now();
        final hasRolling24h = _hasRecordingsInLast24h(days, nowLocal);

        // Determine active selection: default to Rolling 24h whenever recent
        // recordings exist; otherwise fall back to the newest historical day.
        final String activeDayKey;
        if (_selectedDayKey == _kRolling24hKey && hasRolling24h) {
          activeDayKey = _kRolling24hKey;
        } else if (_selectedDayKey != null &&
            _selectedDayKey != _kRolling24hKey &&
            days.any((d) => d.day == _selectedDayKey)) {
          activeDayKey = _selectedDayKey!;
        } else {
          activeDayKey = hasRolling24h ? _kRolling24hKey : days.first.day;
        }

        final isRolling24h = activeDayKey == _kRolling24hKey;
        final selectedDayDate = isRolling24h
            ? DateTime(nowLocal.year, nowLocal.month, nowLocal.day)
            : (_parseIsoDay(activeDayKey) ??
                DateTime(nowLocal.year, nowLocal.month, nowLocal.day));

        final rangeBounds = computeTimelineRangeBounds(
          isRolling24h: isRolling24h,
          dayStartLocal: selectedDayDate,
          nowLocal: nowLocal,
        );

        final hourSlices = _collectHourSlices(
          days: days,
          rangeStart: rangeBounds.$1,
          rangeEnd: rangeBounds.$2,
        );

        final defaultCursor = _resolveDefaultCursor(
          slices: hourSlices,
          rangeBounds: rangeBounds,
        );
        final effectiveCursor = (_cursorEpochSec != null &&
                _cursorEpochSec! >= rangeBounds.$1 &&
                _cursorEpochSec! <= rangeBounds.$2)
            ? _cursorEpochSec!
            : defaultCursor;
        final displayCursor = _draggingEpochSec ?? effectiveCursor;

        final effectiveWindow = (_activeWindow != null &&
                _activeWindow!.$1 >= rangeBounds.$1 &&
                _activeWindow!.$1 <= rangeBounds.$2)
            ? _activeWindow!
            : _buildPlaybackWindow(
                targetEpochSec: effectiveCursor,
                rangeStart: rangeBounds.$1,
                rangeEnd: rangeBounds.$2,
              );

        final visibleRange = _computeVisibleRange(
          rangeStart: rangeBounds.$1,
          rangeEnd: rangeBounds.$2,
          anchorEpoch: displayCursor,
        );

        // Floor displayCursor to the top of its local clock hour for segment list.
        final cursorDt =
            DateTime.fromMillisecondsSinceEpoch(displayCursor * 1000).toLocal();
        final hourStart =
            DateTime(cursorDt.year, cursorDt.month, cursorDt.day, cursorDt.hour)
                    .millisecondsSinceEpoch ~/
                1000;
        final hourEnd = (hourStart + 3600).clamp(hourStart, rangeBounds.$2);

        // Midnight divider epoch when rolling 24h spans yesterday -> today.
        final todayMidnightEpoch =
            DateTime(nowLocal.year, nowLocal.month, nowLocal.day)
                    .millisecondsSinceEpoch ~/
                1000;
        final midnightDivider = (isRolling24h &&
                todayMidnightEpoch > visibleRange.$1 &&
                todayMidnightEpoch < visibleRange.$2)
            ? todayMidnightEpoch
            : null;

        final totalRecordedMinutes = hourSlices.fold<int>(
              0,
              (sum, s) => sum + s.durationSeconds,
            ) ~/
            60;

        final playerSection = _buildPlayerPane(
          context: context,
          baseUrl: baseUrl,
          activeCam: activeCam,
          window: effectiveWindow,
          dayKey: activeDayKey,
          isRolling24h: isRolling24h,
          rangeBounds: rangeBounds,
          displayCursor: displayCursor,
          todayIso: _formatIsoDay(nowLocal),
        );

        final controlsSection = _buildTimelineControls(
          context: context,
          activeCam: activeCam,
          dayKey: activeDayKey,
          isRolling24h: isRolling24h,
          rangeBounds: rangeBounds,
          visibleRange: visibleRange,
          hourSlices: hourSlices,
          midnightDividerEpoch: midnightDivider,
          totalRecordedMinutes: totalRecordedMinutes,
          displayCursor: displayCursor,
          activeWindow: effectiveWindow,
          hourStart: hourStart,
          hourEnd: hourEnd,
        );

        final topBar = _buildTopSelectors(
          context: context,
          cameras: cameras,
          activeCam: activeCam,
          days: days,
          hasRolling24h: hasRolling24h,
          activeDayKey: activeDayKey,
        );

        return LayoutBuilder(
          builder: (layoutCtx, constraints) {
            final useSideBySide =
                context.isExpanded || constraints.maxWidth >= 700;
            if (useSideBySide) {
              return Column(
                children: [
                  topBar,
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 11,
                            child: SingleChildScrollView(child: playerSection),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 10,
                            child: ListView(
                              padding: EdgeInsets.zero,
                              children: [controlsSection],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            if (constraints.maxHeight < 480) {
              return ListView(
                padding: const EdgeInsets.only(bottom: 20),
                children: [
                  topBar,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                    child: playerSection,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: controlsSection,
                  ),
                ],
              );
            }

            return Column(
              children: [
                topBar,
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: playerSection,
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    children: [controlsSection],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTopSelectors({
    required BuildContext context,
    required List<FrigateCameraSummary> cameras,
    required String activeCam,
    required List<FrigateRecordingDaySummary> days,
    required bool hasRolling24h,
    required String? activeDayKey,
  }) {
    final l10n = context.l10n;
    final optionKeys = <String>[
      if (hasRolling24h) _kRolling24hKey,
      for (final d in days) d.day,
    ];
    final currentIdx =
        activeDayKey == null ? -1 : optionKeys.indexOf(activeDayKey);
    // List is newest-first: older is `currentIdx + 1`, newer is `currentIdx - 1`.
    final canGoOlder = currentIdx >= 0 && currentIdx + 1 < optionKeys.length;
    final canGoNewer = currentIdx > 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: DropdownButtonFormField<String>(
              key: ValueKey('timeline_cam_$activeCam'),
              initialValue: activeCam,
              isExpanded: true,
              isDense: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.videocam_outlined, size: 18),
                prefixIconConstraints: const BoxConstraints(minWidth: 36),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 9,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              items: [
                for (final cam in cameras)
                  DropdownMenuItem<String>(
                    value: cam.name,
                    child: Text(
                      cam.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
              ],
              onChanged: (nextCam) {
                if (nextCam == null || nextCam == activeCam) return;
                setState(() {
                  _selectedCamera = nextCam;
                  _selectedDayKey = null;
                  _cursorEpochSec = null;
                  _draggingEpochSec = null;
                  _activeWindow = null;
                });
              },
            ),
          ),
          if (optionKeys.isNotEmpty && activeDayKey != null) ...[
            const SizedBox(width: 8),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.chevron_left_rounded, size: 20),
              onPressed: canGoOlder
                  ? () => setState(() {
                        _selectedDayKey = optionKeys[currentIdx + 1];
                        _cursorEpochSec = null;
                        _draggingEpochSec = null;
                        _activeWindow = null;
                      })
                  : null,
            ),
            Expanded(
              flex: 5,
              child: DropdownButtonFormField<String>(
                key: ValueKey('timeline_day_${activeCam}_$activeDayKey'),
                initialValue: activeDayKey,
                isExpanded: true,
                isDense: true,
                decoration: InputDecoration(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                items: [
                  for (final key in optionKeys)
                    DropdownMenuItem<String>(
                      value: key,
                      child: Text(
                        key == _kRolling24hKey ? l10n.timelineRolling24h : key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
                onChanged: (nextKey) {
                  if (nextKey == null || nextKey == activeDayKey) return;
                  setState(() {
                    _selectedDayKey = nextKey;
                    _cursorEpochSec = null;
                    _draggingEpochSec = null;
                    _activeWindow = null;
                  });
                },
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: canGoNewer
                  ? () => setState(() {
                        _selectedDayKey = optionKeys[currentIdx - 1];
                        _cursorEpochSec = null;
                        _draggingEpochSec = null;
                        _activeWindow = null;
                      })
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPlayerPane({
    required BuildContext context,
    required String? baseUrl,
    required String activeCam,
    required (int start, int end) window,
    required String dayKey,
    required bool isRolling24h,
    required (int start, int end) rangeBounds,
    required int displayCursor,
    required String todayIso,
  }) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final cursorDayIso = _formatIsoDay(
      DateTime.fromMillisecondsSinceEpoch(displayCursor * 1000),
    );
    final showDateInPill = isRolling24h && cursorDayIso != todayIso;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (baseUrl != null)
          ClipVideoPlayer(
            key: ValueKey('rec_${activeCam}_${window.$1}_${window.$2}'),
            vodBaseUrl: buildRecordingVodBaseUrl(
              baseUrl: baseUrl,
              cameraName: activeCam,
              startEpochSeconds: window.$1,
              endEpochSeconds: window.$2,
            ),
            clipUrl: buildRecordingClipUrl(
              baseUrl: baseUrl,
              cameraName: activeCam,
              startEpochSeconds: window.$1,
              endEpochSeconds: window.$2,
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            _StepChip(
              icon: Icons.skip_previous_rounded,
              tooltip: l10n.timelinePrevChunk,
              onTap: () => _seekToEpoch(
                dayKey: dayKey,
                targetEpochSec: window.$1 - _playbackChunkSec,
                rangeBounds: rangeBounds,
              ),
            ),
            const SizedBox(width: 6),
            _StepChip(
              label: '-30s',
              onTap: () => _seekToEpoch(
                dayKey: dayKey,
                targetEpochSec: window.$1 - 30,
                rangeBounds: rangeBounds,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color:
                          colorScheme.primaryContainer.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${_mmddHhmmss(displayCursor, includeDate: showDateInPill)} · ${((window.$2 - window.$1) / 60).ceil()}m',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _StepChip(
              label: '+30s',
              onTap: () => _seekToEpoch(
                dayKey: dayKey,
                targetEpochSec: window.$1 + 30,
                rangeBounds: rangeBounds,
              ),
            ),
            const SizedBox(width: 6),
            _StepChip(
              icon: Icons.skip_next_rounded,
              tooltip: l10n.timelineNextChunk,
              onTap: () => _seekToEpoch(
                dayKey: dayKey,
                targetEpochSec: window.$2,
                rangeBounds: rangeBounds,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimelineControls({
    required BuildContext context,
    required String activeCam,
    required String dayKey,
    required bool isRolling24h,
    required (int start, int end) rangeBounds,
    required (int start, int end) visibleRange,
    required List<_HourBucketSlice> hourSlices,
    required int? midnightDividerEpoch,
    required int totalRecordedMinutes,
    required int displayCursor,
    required (int start, int end) activeWindow,
    required int hourStart,
    required int hourEnd,
  }) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final segsAsync = ref.watch(
      recordingSegmentsProvider((activeCam, hourStart, hourEnd)),
    );
    final recordedColor = colorScheme.primary.withValues(alpha: 0.55);
    const activityColor = Color(0xFFE59B2C);

    final spansTwoDays = _formatIsoDay(
          DateTime.fromMillisecondsSinceEpoch(visibleRange.$1 * 1000),
        ) !=
        _formatIsoDay(
          DateTime.fromMillisecondsSinceEpoch((visibleRange.$2 - 1) * 1000),
        );
    final rightEdgeIsNow =
        isRolling24h && (rangeBounds.$2 - visibleRange.$2).abs() <= 60;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.timelineScrubHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SegmentedButton<_TimelineZoom>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        ),
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      segments: [
                        ButtonSegment(
                          value: _TimelineZoom.day24h,
                          label: Text(
                            l10n.timelineZoom24h,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: _TimelineZoom.span6h,
                          label: Text(
                            l10n.timelineZoom6h,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        ButtonSegment(
                          value: _TimelineZoom.span1h,
                          label: Text(
                            l10n.timelineZoom1h,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                      selected: {_zoom},
                      onSelectionChanged: (sel) {
                        if (sel.isNotEmpty) {
                          setState(() => _zoom = sel.first);
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _InteractiveTimelineRuler(
                  hourSlices: hourSlices,
                  visibleStartEpoch: visibleRange.$1,
                  visibleEndEpoch: visibleRange.$2,
                  midnightDividerEpoch: midnightDividerEpoch,
                  cursorEpoch: displayCursor,
                  activeWindow: activeWindow,
                  detailedSegments: segsAsync.valueOrNull ?? const [],
                  recordedColor: recordedColor,
                  activityColor: activityColor,
                  onScrubUpdate: (epoch) {
                    setState(() => _draggingEpochSec = epoch);
                  },
                  onScrubEnd: (epoch) {
                    _seekToEpoch(
                      dayKey: dayKey,
                      targetEpochSec: epoch,
                      rangeBounds: rangeBounds,
                    );
                  },
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _axisLabel(visibleRange.$1, showDate: spansTwoDays),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    Text(
                      midnightDividerEpoch != null
                          ? _axisLabel(midnightDividerEpoch, showDate: true)
                          : _hhmm((visibleRange.$1 + visibleRange.$2) ~/ 2),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    Text(
                      rightEdgeIsNow
                          ? '${l10n.timelineNowLabel} ${_hhmm(visibleRange.$2)}'
                          : _hhmm(visibleRange.$2 - 1),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: rightEdgeIsNow
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                            fontWeight: rightEdgeIsNow
                                ? FontWeight.w600
                                : FontWeight.normal,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${isRolling24h ? l10n.timelineRolling24h : dayKey} · $totalRecordedMinutes min',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    _LegendDot(
                      color: recordedColor,
                      label: l10n.timelineLegendRecorded,
                    ),
                    _LegendDot(
                      color: activityColor,
                      label: l10n.timelineLegendActivity,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Hour segments quick-jump card with "Activity only" toggle
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${l10n.timelineHourSegments} (${_axisLabel(hourStart, showDate: isRolling24h)}–${_hhmm(hourEnd > hourStart ? hourEnd - 1 : hourEnd)})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                      ),
                    ),
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      selected: _onlyActivity,
                      label: Text(
                        l10n.timelineOnlyActivity,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onSelected: (v) => setState(() => _onlyActivity = v),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                segsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(14),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (err, _) => Text('$err'),
                  data: (segments) {
                    if (segments.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(l10n.timelineNoRecordings),
                      );
                    }

                    final chunks =
                        <(int start, int end, int objects, int motion)>[];
                    for (final seg in segments) {
                      final s = seg.startTime.floor();
                      final e = seg.endTime.ceil();
                      if (chunks.isEmpty ||
                          (s - chunks.last.$1) >= _playbackChunkSec ||
                          (s - chunks.last.$2) > 45) {
                        chunks.add((s, e, seg.objects, seg.motion));
                      } else {
                        final prev = chunks.removeLast();
                        chunks.add((
                          prev.$1,
                          e > prev.$2 ? e : prev.$2,
                          prev.$3 + seg.objects,
                          prev.$4 + seg.motion,
                        ));
                      }
                    }

                    final filtered = _onlyActivity
                        ? chunks.where((c) => c.$3 > 0 || c.$4 > 0).toList()
                        : chunks;

                    if (filtered.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          l10n.timelineNoActivityInHour,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                        ),
                      );
                    }

                    final borderColor =
                        colorScheme.outlineVariant.withValues(alpha: 0.55);
                    return Container(
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: borderColor),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (int i = 0; i < filtered.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: borderColor,
                              ),
                            Builder(
                              builder: (rowCtx) {
                                final c = filtered[i];
                                final isSelected =
                                    activeWindow.$1 >= c.$1 - 5 &&
                                        activeWindow.$1 < c.$2;
                                return InkWell(
                                  onTap: () => _seekToEpoch(
                                    dayKey: dayKey,
                                    targetEpochSec: c.$1,
                                    rangeBounds: rangeBounds,
                                  ),
                                  child: Container(
                                    color: isSelected
                                        ? colorScheme.primaryContainer
                                            .withValues(alpha: 0.35)
                                        : null,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          isSelected
                                              ? Icons
                                                  .radio_button_checked_rounded
                                              : Icons.radio_button_off_rounded,
                                          size: 17,
                                          color: isSelected
                                              ? colorScheme.primary
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            '${_hhmmss(c.$1)} – ${_hhmmss(c.$2)}',
                                            style: Theme.of(rowCtx)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(
                                                  fontWeight: isSelected
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ),
                                        if (c.$3 > 0) ...[
                                          const Icon(
                                            Icons.person_search_rounded,
                                            size: 16,
                                            color: activityColor,
                                          ),
                                          const SizedBox(width: 6),
                                        ] else if (c.$4 > 0) ...[
                                          Icon(
                                            Icons.directions_run_rounded,
                                            size: 15,
                                            color: colorScheme.primary,
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        Text(
                                          '${((c.$2 - c.$1) / 60).ceil()}m',
                                          style: Theme.of(rowCtx)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(
                                                color:
                                                    colorScheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.play_arrow_rounded,
                                          size: 18,
                                          color: isSelected
                                              ? colorScheme.primary
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class _StepChip extends StatelessWidget {
  const _StepChip({
    required this.onTap,
    this.label,
    this.icon,
    this.tooltip,
  });

  final VoidCallback onTap;
  final String? label;
  final IconData? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final chip = Material(
      color: colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 9 : 7,
            vertical: 6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null)
                Icon(icon, size: 16, color: colorScheme.onSurface),
              if (icon != null && label != null) const SizedBox(width: 3),
              if (label != null)
                Text(
                  label!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
            ],
          ),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: chip);
    }
    return chip;
  }
}

/// Interactive continuous time ruler supporting tap and horizontal drag
/// scrubbing across the visible range (`24h`, `6h`, or `1h`).
class _InteractiveTimelineRuler extends StatelessWidget {
  const _InteractiveTimelineRuler({
    required this.hourSlices,
    required this.visibleStartEpoch,
    required this.visibleEndEpoch,
    required this.midnightDividerEpoch,
    required this.cursorEpoch,
    required this.activeWindow,
    required this.detailedSegments,
    required this.recordedColor,
    required this.activityColor,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  final List<_HourBucketSlice> hourSlices;
  final int visibleStartEpoch;
  final int visibleEndEpoch;
  final int? midnightDividerEpoch;
  final int cursorEpoch;
  final (int start, int end) activeWindow;
  final List<FrigateRecordingSegment> detailedSegments;
  final Color recordedColor;
  final Color activityColor;
  final ValueChanged<int> onScrubUpdate;
  final ValueChanged<int> onScrubEnd;

  int _dxToEpoch(double dx, double width) {
    if (width <= 0) return visibleStartEpoch;
    final ratio = (dx / width).clamp(0.0, 1.0);
    final span = (visibleEndEpoch - visibleStartEpoch).clamp(1, 86400);
    return visibleStartEpoch + (span * ratio).round();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            onScrubEnd(_dxToEpoch(details.localPosition.dx, width));
          },
          onHorizontalDragStart: (details) {
            onScrubUpdate(_dxToEpoch(details.localPosition.dx, width));
          },
          onHorizontalDragUpdate: (details) {
            onScrubUpdate(_dxToEpoch(details.localPosition.dx, width));
          },
          onHorizontalDragEnd: (_) {
            onScrubEnd(cursorEpoch);
          },
          child: SizedBox(
            height: 64,
            width: double.infinity,
            child: CustomPaint(
              painter: _TimelineRulerPainter(
                hourSlices: hourSlices,
                visibleStartEpoch: visibleStartEpoch,
                visibleEndEpoch: visibleEndEpoch,
                midnightDividerEpoch: midnightDividerEpoch,
                cursorEpoch: cursorEpoch,
                activeWindow: activeWindow,
                detailedSegments: detailedSegments,
                trackColor: colorScheme.surfaceContainerHighest,
                recordedColor: recordedColor,
                activityColor: activityColor,
                windowColor: colorScheme.primary.withValues(alpha: 0.28),
                cursorColor: colorScheme.error,
                tickColor: colorScheme.outlineVariant,
                midnightColor: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TimelineRulerPainter extends CustomPainter {
  const _TimelineRulerPainter({
    required this.hourSlices,
    required this.visibleStartEpoch,
    required this.visibleEndEpoch,
    required this.midnightDividerEpoch,
    required this.cursorEpoch,
    required this.activeWindow,
    required this.detailedSegments,
    required this.trackColor,
    required this.recordedColor,
    required this.activityColor,
    required this.windowColor,
    required this.cursorColor,
    required this.tickColor,
    required this.midnightColor,
  });

  final List<_HourBucketSlice> hourSlices;
  final int visibleStartEpoch;
  final int visibleEndEpoch;
  final int? midnightDividerEpoch;
  final int cursorEpoch;
  final (int start, int end) activeWindow;
  final List<FrigateRecordingSegment> detailedSegments;
  final Color trackColor;
  final Color recordedColor;
  final Color activityColor;
  final Color windowColor;
  final Color cursorColor;
  final Color tickColor;
  final Color midnightColor;

  double _epochToX(num epoch, double width) {
    final span = (visibleEndEpoch - visibleStartEpoch).clamp(1, 86400);
    return ((epoch - visibleStartEpoch) / span).clamp(0.0, 1.0) * width;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final barTop = 10.0;
    final barHeight = h - 22.0;

    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, barTop, w, barHeight),
      const Radius.circular(10),
    );
    canvas.drawRRect(trackRect, Paint()..color = trackColor);

    canvas.save();
    canvas.clipRRect(trackRect);

    final recPaint = Paint()..color = recordedColor;
    final actPaint = Paint()..color = activityColor;

    // 1. Hour-level recording coverage across the visible range (supports
    //    cross-day rolling 24h windows seamlessly).
    for (final hr in hourSlices) {
      if (hr.endEpoch <= visibleStartEpoch ||
          hr.startEpoch >= visibleEndEpoch) {
        continue;
      }
      final x1 = _epochToX(hr.startEpoch, w);
      final x2 = _epochToX(hr.endEpoch, w);
      final rectW = (x2 - x1).clamp(2.0, w);
      final fillFrac = (hr.durationSeconds / 3600).clamp(0.25, 1.0);
      final segH = barHeight * fillFrac;
      canvas.drawRect(
        Rect.fromLTWH(x1, barTop + (barHeight - segH), rectW, segH),
        recPaint,
      );

      if (hr.objects > 0 || hr.events > 0) {
        canvas.drawRect(
          Rect.fromLTWH(x1, barTop, rectW, 7),
          actPaint,
        );
      }
    }

    // 2. High-precision 10s segment overlays for the active clock hour
    for (final seg in detailedSegments) {
      if (seg.endTime <= visibleStartEpoch ||
          seg.startTime >= visibleEndEpoch) {
        continue;
      }
      final x1 = _epochToX(seg.startTime, w);
      final x2 = _epochToX(seg.endTime, w);
      final segW = (x2 - x1).clamp(1.5, w);
      if (seg.objects > 0) {
        canvas.drawRect(
          Rect.fromLTWH(x1, barTop, segW, barHeight * 0.55),
          actPaint,
        );
      }
    }

    // 3. Active playback window highlight
    if (activeWindow.$2 > visibleStartEpoch &&
        activeWindow.$1 < visibleEndEpoch) {
      final wx1 = _epochToX(activeWindow.$1, w);
      final wx2 = _epochToX(activeWindow.$2, w);
      canvas.drawRect(
        Rect.fromLTWH(wx1, barTop, (wx2 - wx1).clamp(4.0, w), barHeight),
        Paint()..color = windowColor,
      );
    }

    // 4. Subtle grid ticks
    final tickPaint = Paint()
      ..color = tickColor.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    const tickCount = 6;
    for (var i = 1; i < tickCount; i++) {
      final tx = w * (i / tickCount);
      canvas.drawLine(
        Offset(tx, barTop),
        Offset(tx, barTop + barHeight),
        tickPaint,
      );
    }

    // 5. Cross-midnight day boundary divider (when rolling 24h spans 2 days)
    if (midnightDividerEpoch != null) {
      final mx = _epochToX(midnightDividerEpoch!, w);
      final midPaint = Paint()
        ..color = midnightColor.withValues(alpha: 0.7)
        ..strokeWidth = 1.4;
      for (double y = barTop + 2; y < barTop + barHeight - 2; y += 6) {
        canvas.drawLine(Offset(mx, y), Offset(mx, (y + 3).clamp(barTop, barTop + barHeight)), midPaint);
      }
    }

    canvas.restore();

    // 6. Precision cursor playhead line + top dot
    final cx = _epochToX(cursorEpoch, w);
    final cursorPaint = Paint()
      ..color = cursorColor
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, 4), Offset(cx, h - 6), cursorPaint);
    canvas.drawCircle(Offset(cx, 5), 4.2, Paint()..color = cursorColor);
  }

  @override
  bool shouldRepaint(covariant _TimelineRulerPainter oldDelegate) {
    return oldDelegate.cursorEpoch != cursorEpoch ||
        oldDelegate.visibleStartEpoch != visibleStartEpoch ||
        oldDelegate.visibleEndEpoch != visibleEndEpoch ||
        oldDelegate.midnightDividerEpoch != midnightDividerEpoch ||
        oldDelegate.activeWindow != activeWindow ||
        oldDelegate.hourSlices.length != hourSlices.length ||
        oldDelegate.detailedSegments.length != detailedSegments.length;
  }
}
