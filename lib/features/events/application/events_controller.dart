import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/connection_state.dart';
import '../../../core/models/frigate_event_models.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/connection_controller.dart';
import '../../../core/network/frigate_api_client.dart';

/// Paginated state for time-ordered Frigate feeds (Events & Reviews).
@immutable
class PagedFeedState<T> {
  const PagedFeedState({
    this.items = const [],
    this.hasMore = false,
    this.isLoadingMore = false,
    this.loadMoreError,
    this.afterEpochSeconds,
    this.oldestStartTime,
  });

  final List<T> items;
  final bool hasMore;
  final bool isLoadingMore;
  final Object? loadMoreError;

  /// Lower time bound anchored when page 1 was loaded so subsequent `loadMore`
  /// requests stay aligned with the exact same query window.
  final int? afterEpochSeconds;

  /// Oldest `startTime` cursor seen so far, passed as `before` on next page.
  final double? oldestStartTime;

  PagedFeedState<T> copyWith({
    List<T>? items,
    bool? hasMore,
    bool? isLoadingMore,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
    int? afterEpochSeconds,
    double? oldestStartTime,
  }) {
    return PagedFeedState<T>(
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      loadMoreError:
          clearLoadMoreError ? null : (loadMoreError ?? this.loadMoreError),
      afterEpochSeconds: afterEpochSeconds ?? this.afterEpochSeconds,
      oldestStartTime: oldestStartTime ?? this.oldestStartTime,
    );
  }
}

/// Top-level sub-mode inside the Events & Playback tab.
enum EventsTabMode { events, timeline }

/// Active sub-mode inside EventsScreen (shared so Event Detail can jump
/// straight into the Recording Timeline at the exact event timestamp).
final eventsTabModeProvider = StateProvider<EventsTabMode>(
  (ref) => EventsTabMode.events,
);

@immutable
class TimelineJumpRequest {
  const TimelineJumpRequest({
    required this.cameraName,
    required this.targetEpochSeconds,
    required this.nonce,
  });

  final String cameraName;
  final int targetEpochSeconds;
  final int nonce;
}

final timelineJumpRequestProvider = StateProvider<TimelineJumpRequest?>(
  (ref) => null,
);

/// Active filter criteria shared across Events & Review feeds.
final eventsFilterProvider = StateProvider<EventsFilterState>(
  (ref) => const EventsFilterState(),
);

/// Currently selected event ID for tablet two-pane detail view.
final selectedEventIdProvider = StateProvider<String?>((ref) => null);

/// Fetches & manages the paginated Frigate events list (`GET /api/events`).
final frigateEventsProvider = AsyncNotifierProvider<FrigateEventsNotifier,
    PagedFeedState<FrigateEventItem>>(
  FrigateEventsNotifier.new,
);

class FrigateEventsNotifier
    extends AsyncNotifier<PagedFeedState<FrigateEventItem>> {
  static const int pageSize = 60;
  int _generation = 0;

  double? _minStartTime(Iterable<FrigateEventItem> items, [double? seed]) {
    var minTs = seed;
    for (final item in items) {
      if (item.startTime <= 0) continue;
      if (minTs == null || item.startTime < minTs) {
        minTs = item.startTime;
      }
    }
    return minTs;
  }

  @override
  Future<PagedFeedState<FrigateEventItem>> build() async {
    _generation++;
    final connection = ref.watch(connectionControllerProvider);
    final filter = ref.watch(eventsFilterProvider);
    if (!connection.isConnected) return const PagedFeedState();

    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return const PagedFeedState();

    final afterEpoch = filter.resolveAfterEpochSeconds();
    final batch = await client.fetchEvents(
      camera: filter.camera,
      label: filter.labelsQueryParam,
      afterEpochSeconds: afterEpoch,
      isRetained: filter.onlyRetained ? true : null,
      limit: pageSize,
    );

    final oldest = _minStartTime(batch);
    final reachedLowerBound =
        afterEpoch != null && oldest != null && oldest <= afterEpoch;
    return PagedFeedState<FrigateEventItem>(
      items: batch,
      hasMore: batch.length >= pageSize && !reachedLowerBound,
      afterEpochSeconds: afterEpoch,
      oldestStartTime: oldest,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(build);
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (current == null ||
        current.isLoadingMore ||
        !current.hasMore ||
        current.oldestStartTime == null) {
      return;
    }

    final connection = ref.read(connectionControllerProvider);
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (!connection.isConnected || client == null) return;

    final gen = _generation;
    final filter = ref.read(eventsFilterProvider);
    state = AsyncData(
      current.copyWith(isLoadingMore: true, clearLoadMoreError: true),
    );

    try {
      final batch = await client.fetchEvents(
        camera: filter.camera,
        label: filter.labelsQueryParam,
        afterEpochSeconds: current.afterEpochSeconds,
        beforeEpochSeconds: current.oldestStartTime,
        isRetained: filter.onlyRetained ? true : null,
        limit: pageSize,
      );
      if (gen != _generation) return;

      final latest = state.valueOrNull;
      if (latest == null) return;

      final seenIds = latest.items.map((e) => e.id).toSet();
      final added = <FrigateEventItem>[];
      for (final item in batch) {
        if (seenIds.add(item.id)) {
          added.add(item);
        }
      }

      final nextOldest = _minStartTime(batch, latest.oldestStartTime);
      final reachedLowerBound = latest.afterEpochSeconds != null &&
          nextOldest != null &&
          nextOldest <= latest.afterEpochSeconds!;
      final hasMore = batch.length >= pageSize &&
          added.isNotEmpty &&
          !reachedLowerBound;

      state = AsyncData(
        latest.copyWith(
          items: [...latest.items, ...added],
          hasMore: hasMore,
          isLoadingMore: false,
          oldestStartTime: nextOldest,
          clearLoadMoreError: true,
        ),
      );
    } catch (err) {
      if (gen != _generation) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      state = AsyncData(
        latest.copyWith(isLoadingMore: false, loadMoreError: err),
      );
    }
  }

  Future<bool> toggleRetain(FrigateEventItem event) async {
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    final previous = state.valueOrNull;
    if (client == null || previous == null) return false;

    final nextRetain = !event.retainIndefinitely;
    state = AsyncData(
      previous.copyWith(
        items: [
          for (final item in previous.items)
            if (item.id == event.id)
              item.copyWith(retainIndefinitely: nextRetain)
            else
              item,
        ],
      ),
    );

    try {
      await client.setEventRetain(event.id, nextRetain);
      return true;
    } catch (_) {
      state = AsyncData(previous);
      return false;
    }
  }

  Future<bool> deleteEvent(String eventId) async {
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    final previous = state.valueOrNull;
    if (client == null || previous == null) return false;

    state = AsyncData(
      previous.copyWith(
        items: previous.items.where((e) => e.id != eventId).toList(),
      ),
    );
    if (ref.read(selectedEventIdProvider) == eventId) {
      ref.read(selectedEventIdProvider.notifier).state = null;
    }

    try {
      await client.deleteEvent(eventId);
      return true;
    } catch (_) {
      state = AsyncData(previous);
      return false;
    }
  }
}

/// Fetches & manages paginated Frigate Review items (`GET /api/review`).
final frigateReviewsProvider = AsyncNotifierProvider<FrigateReviewsNotifier,
    PagedFeedState<FrigateReviewItem>>(
  FrigateReviewsNotifier.new,
);

class FrigateReviewsNotifier
    extends AsyncNotifier<PagedFeedState<FrigateReviewItem>> {
  static const int pageSize = 60;
  int _generation = 0;

  double? _minStartTime(Iterable<FrigateReviewItem> items, [double? seed]) {
    var minTs = seed;
    for (final item in items) {
      if (item.startTime <= 0) continue;
      if (minTs == null || item.startTime < minTs) {
        minTs = item.startTime;
      }
    }
    return minTs;
  }

  @override
  Future<PagedFeedState<FrigateReviewItem>> build() async {
    _generation++;
    final connection = ref.watch(connectionControllerProvider);
    final filter = ref.watch(eventsFilterProvider);
    if (!connection.isConnected) return const PagedFeedState();

    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return const PagedFeedState();

    // Frigate `/api/review` defaults omitted `after` to `now - 24h`, so pass
    // explicit `0` when the user selects "All" to allow paginating older items.
    final afterEpoch = filter.resolveAfterEpochSeconds() ?? 0;
    final batch = await client.fetchReviews(
      camera: filter.camera,
      label: filter.labelsQueryParam,
      severity: filter.alertsOnly ? 'alert' : null,
      afterEpochSeconds: afterEpoch,
      reviewed: filter.onlyUnreviewed ? false : null,
      limit: pageSize,
    );

    final oldest = _minStartTime(batch);
    final reachedLowerBound =
        afterEpoch > 0 && oldest != null && oldest <= afterEpoch;
    return PagedFeedState<FrigateReviewItem>(
      items: batch,
      hasMore: batch.length >= pageSize && !reachedLowerBound,
      afterEpochSeconds: afterEpoch,
      oldestStartTime: oldest,
    );
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(build);
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (current == null ||
        current.isLoadingMore ||
        !current.hasMore ||
        current.oldestStartTime == null) {
      return;
    }

    final connection = ref.read(connectionControllerProvider);
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (!connection.isConnected || client == null) return;

    final gen = _generation;
    final filter = ref.read(eventsFilterProvider);
    state = AsyncData(
      current.copyWith(isLoadingMore: true, clearLoadMoreError: true),
    );

    try {
      final batch = await client.fetchReviews(
        camera: filter.camera,
        label: filter.labelsQueryParam,
        severity: filter.alertsOnly ? 'alert' : null,
        afterEpochSeconds: current.afterEpochSeconds,
        beforeEpochSeconds: current.oldestStartTime,
        reviewed: filter.onlyUnreviewed ? false : null,
        limit: pageSize,
      );
      if (gen != _generation) return;

      final latest = state.valueOrNull;
      if (latest == null) return;

      final seenIds = latest.items.map((r) => r.id).toSet();
      final added = <FrigateReviewItem>[];
      for (final item in batch) {
        if (seenIds.add(item.id)) {
          added.add(item);
        }
      }

      final nextOldest = _minStartTime(batch, latest.oldestStartTime);
      final after = latest.afterEpochSeconds;
      final reachedLowerBound =
          after != null && after > 0 && nextOldest != null && nextOldest <= after;
      final hasMore = batch.length >= pageSize &&
          added.isNotEmpty &&
          !reachedLowerBound;

      state = AsyncData(
        latest.copyWith(
          items: [...latest.items, ...added],
          hasMore: hasMore,
          isLoadingMore: false,
          oldestStartTime: nextOldest,
          clearLoadMoreError: true,
        ),
      );
    } catch (err) {
      if (gen != _generation) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      state = AsyncData(
        latest.copyWith(isLoadingMore: false, loadMoreError: err),
      );
    }
  }

  Future<bool> markReviewed(
    List<String> reviewIds, {
    bool reviewed = true,
  }) async {
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    final previous = state.valueOrNull;
    if (client == null || previous == null || reviewIds.isEmpty) return false;

    final idSet = reviewIds.toSet();
    final filter = ref.read(eventsFilterProvider);
    state = AsyncData(
      previous.copyWith(
        items: [
          for (final item in previous.items)
            if (idSet.contains(item.id))
              if (filter.onlyUnreviewed && reviewed)
                ...const <FrigateReviewItem>[]
              else
                item.copyWith(hasBeenReviewed: reviewed)
            else
              item,
        ],
      ),
    );

    try {
      await client.markReviewsViewed(reviewIds, reviewed: reviewed);
      return true;
    } catch (_) {
      state = AsyncData(previous);
      return false;
    }
  }
}

/// Loads a single event by ID (used by Deep Links `aguet://event/<id>` and
/// phone event detail screen).
final eventDetailProvider =
    FutureProvider.autoDispose.family<FrigateEventItem?, String>(
  (ref, eventId) async {
    final cachedList = ref.read(frigateEventsProvider).valueOrNull?.items;
    if (cachedList != null) {
      for (final e in cachedList) {
        if (e.id == eventId) return e;
      }
    }
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null) return null;
    return client.fetchEventById(eventId);
  },
);

/// Authenticated event thumbnail bytes (`GET /api/events/<id>/thumbnail.jpg`).
final eventThumbnailProvider =
    FutureProvider.autoDispose.family<Uint8List?, String>((ref, eventId) async {
  final client = ref.read(connectionControllerProvider.notifier).activeClient;
  if (client == null || eventId.isEmpty) return null;
  try {
    final raw = await client.fetchEventThumbnail(eventId);
    if (raw == null || raw.isEmpty) return null;
    return Uint8List.fromList(raw);
  } catch (_) {
    return null;
  }
});

/// Authenticated annotated snapshot bytes (`GET /api/events/<id>/snapshot.jpg`).
final eventSnapshotProvider =
    FutureProvider.autoDispose.family<Uint8List?, (String eventId, bool bbox)>(
  (ref, key) async {
    final client = ref.read(connectionControllerProvider.notifier).activeClient;
    if (client == null || key.$1.isEmpty) return null;
    try {
      final raw = await client.fetchEventSnapshot(
        key.$1,
        showBoundingBox: key.$2,
      );
      if (raw == null || raw.isEmpty) return null;
      return Uint8List.fromList(raw);
    } catch (_) {
      return null;
    }
  },
);

/// Recording daily/hourly summary for a given camera.
final recordingSummaryProvider = FutureProvider.autoDispose
    .family<List<FrigateRecordingDaySummary>, String>((ref, cameraName) async {
  final connection = ref.watch(connectionControllerProvider);
  if (!connection.isConnected || cameraName.isEmpty) return const [];
  final client = ref.read(connectionControllerProvider.notifier).activeClient;
  if (client == null) return const [];
  return client.fetchRecordingSummary(cameraName);
});

/// Recording segments for a given camera & hour window.
final recordingSegmentsProvider = FutureProvider.autoDispose.family<
    List<FrigateRecordingSegment>,
    (String cameraName, int afterEpoch, int beforeEpoch)>((ref, key) async {
  final connection = ref.watch(connectionControllerProvider);
  if (!connection.isConnected || key.$1.isEmpty) return const [];
  final client = ref.read(connectionControllerProvider.notifier).activeClient;
  if (client == null) return const [];
  return client.fetchRecordingSegments(
    key.$1,
    afterEpochSeconds: key.$2,
    beforeEpochSeconds: key.$3,
  );
});

/// Builds Frigate's `nginx-vod-module` HLS base URL for an event
/// (`/vod/event/<id>`, append `/master.m3u8` for streaming playback).
String buildEventVodBaseUrl(String baseUrl, String eventId) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final encoded = Uri.encodeComponent(eventId);
  return '$clean/vod/event/$encoded';
}

/// Builds Frigate's `nginx-vod-module` HLS base URL for a recording time range
/// (`/vod/<camera>/start/<start>/end/<end>`).
String buildRecordingVodBaseUrl({
  required String baseUrl,
  required String cameraName,
  required int startEpochSeconds,
  required int endEpochSeconds,
}) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final encodedCam = Uri.encodeComponent(cameraName);
  return '$clean/vod/$encodedCam/start/$startEpochSeconds/end/$endEpochSeconds';
}

/// Builds a padded range VOD HLS base URL centered on `event.startTime`
/// (`[startTime - 10s, startTime + 10s]` = 20s total by default).
String buildPaddedEventVodBaseUrl(
  String baseUrl,
  FrigateEventItem event, {
  int preSeconds = 10,
  int postSeconds = 10,
  DateTime? now,
}) {
  if (event.camera.trim().isEmpty || event.startTime <= 0) {
    return buildEventVodBaseUrl(baseUrl, event.id);
  }
  final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  final triggerSec = event.startTime.round();
  final rawStart = triggerSec - preSeconds;
  final startSec = rawStart > 0 ? rawStart : 0;
  final rawEnd = triggerSec + postSeconds;
  final endSec = rawEnd > nowSec ? nowSec : rawEnd;
  if (endSec <= startSec) {
    return buildEventVodBaseUrl(baseUrl, event.id);
  }
  return buildRecordingVodBaseUrl(
    baseUrl: baseUrl,
    cameraName: event.camera,
    startEpochSeconds: startSec,
    endEpochSeconds: endSec,
  );
}

/// Builds Aguet's optional on-demand faststart MP4 clip endpoint
/// (`/api/aguet/clip`) served through Frigate's JWT-authenticated nginx.
///
/// - `mode == 'remux'`: zero-reencode stream copy (~0.2s, lossless 3K).
/// - `mode == 'transcode'` (default): Intel VAAPI 1080p H.264 (~2.5-3MB).
String buildAguetCompressedClipUrl({
  required String baseUrl,
  required String cameraName,
  int? startEpochSeconds,
  int? endEpochSeconds,
  String? eventId,
  int? maxDurationSeconds,
  int height = 1080,
  String? mode,
}) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final params = <String, String>{
    'camera': cameraName,
    if (mode != 'remux') 'height': '$height',
  };
  if (mode != null && mode.trim().isNotEmpty) {
    params['mode'] = mode.trim();
  }
  if (startEpochSeconds != null) params['start'] = '$startEpochSeconds';
  if (endEpochSeconds != null) params['end'] = '$endEpochSeconds';
  if (eventId != null && eventId.trim().isNotEmpty) {
    params['event_id'] = eventId.trim();
  }
  if (maxDurationSeconds != null && maxDurationSeconds > 0) {
    params['max_duration'] = '$maxDurationSeconds';
  }
  return Uri.parse('$clean/api/aguet/clip')
      .replace(queryParameters: params)
      .toString();
}

/// Builds a strict 20-second (`[startTime - 10, startTime + 10]`) on-demand
/// 1080p standard `+faststart` MP4 event clip URL for fast WAN playback.
String buildPaddedEventCompressedClipUrl(
  String baseUrl,
  FrigateEventItem event, {
  int preSeconds = 10,
  int postSeconds = 10,
  int height = 1080,
  String? mode,
  DateTime? now,
}) {
  final maxDur = preSeconds + postSeconds;
  if (event.camera.trim().isEmpty || event.startTime <= 0) {
    return buildAguetCompressedClipUrl(
      baseUrl: baseUrl,
      cameraName: event.camera,
      eventId: event.id,
      maxDurationSeconds: maxDur,
      height: height,
      mode: mode,
    );
  }
  final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  final triggerSec = event.startTime.round();
  final rawStart = triggerSec - preSeconds;
  final startSec = rawStart > 0 ? rawStart : 0;
  final rawEnd = triggerSec + postSeconds;
  final endSec = rawEnd > nowSec ? nowSec : rawEnd;
  return buildAguetCompressedClipUrl(
    baseUrl: baseUrl,
    cameraName: event.camera,
    startEpochSeconds: endSec > startSec ? startSec : null,
    endEpochSeconds: endSec > startSec ? endSec : null,
    eventId: event.id,
    maxDurationSeconds: maxDur,
    height: height,
    mode: mode,
  );
}

/// Builds a zero-reencode (`mode=remux`) lossless 20s `+faststart` MP4 event
/// clip URL (~0.2s on server, ideal for instant LAN playback).
String buildPaddedEventRemuxClipUrl(
  String baseUrl,
  FrigateEventItem event, {
  int preSeconds = 10,
  int postSeconds = 10,
  DateTime? now,
}) {
  return buildPaddedEventCompressedClipUrl(
    baseUrl,
    event,
    preSeconds: preSeconds,
    postSeconds: postSeconds,
    mode: 'remux',
    now: now,
  );
}

final Set<String> _prewarmedEventClipKeys = <String>{};

/// Per-server capability cache for the optional `/api/aguet/clip` endpoint,
/// keyed by normalized `activeBaseUrl`.
///
/// - `null` (absent): not probed yet for this base URL
/// - `true`: optional `clip-proxy` responded `200`/`206`
/// - `false`: standard Frigate responded `404`/`405`/`501`; skip future
///   `/api/aguet/clip` probes/prewarms and stream Frigate `/vod/...` directly.
final clipProxySupportProvider =
    StateProvider<Map<String, bool>>((ref) => const <String, bool>{});

bool? readClipProxySupport(Map<String, bool> map, String? baseUrl) {
  if (baseUrl == null || baseUrl.trim().isEmpty) return null;
  return map[ServerProfile.normalizeBaseUrl(baseUrl)];
}

bool? resolveClipProxyCapabilityFromStatus(int? statusCode) {
  if (statusCode == null) return null;
  if (statusCode == 200 || statusCode == 206) return true;
  if (statusCode == 404 || statusCode == 405 || statusCode == 501) return false;
  return null;
}

void recordClipProxyProbeResult(
  StateController<Map<String, bool>> notifier, {
  required String? baseUrl,
  required int? statusCode,
}) {
  if (baseUrl == null || baseUrl.trim().isEmpty) return;
  final supported = resolveClipProxyCapabilityFromStatus(statusCode);
  if (supported == null) return;
  final key = ServerProfile.normalizeBaseUrl(baseUrl);
  final current = notifier.state;
  if (current[key] == supported) return;
  notifier.state = <String, bool>{
    ...current,
    key: supported,
  };
}

/// Silently triggers `HEAD` pre-warming on `clip-proxy` for the newest 2
/// visible events matching the active LAN (`remux`) or WAN (`transcode`) route.
///
/// Automatically becomes a no-op on standard Frigate servers once the first
/// probe observes HTTP 404.
void prewarmTopEventClips(
  WidgetRef ref,
  List<FrigateEventItem> events, {
  int maxCount = 2,
}) {
  if (kIsWeb || events.isEmpty) return;
  final connection = ref.read(connectionControllerProvider);
  final baseUrl = connection.activeBaseUrl;
  final client = ref.read(connectionControllerProvider.notifier).activeClient;
  if (!connection.isConnected || baseUrl == null || client is! FrigateApiClient) {
    return;
  }

  final supportMap = ref.read(clipProxySupportProvider);
  final clipProxySupported = readClipProxySupport(supportMap, baseUrl);
  if (clipProxySupported == false) return;

  final supportNotifier = ref.read(clipProxySupportProvider.notifier);
  // Before capability is confirmed, probe at most 1 event to avoid issuing
  // redundant 404s against standard Frigate servers.
  final effectiveMaxCount = clipProxySupported == true ? maxCount : 1;

  final isLan = connection.routeMode == ActiveRouteMode.lan;
  final modeTag = isLan ? 'remux' : 'transcode';
  final now = DateTime.now();
  var triggered = 0;

  for (final event in events) {
    if (!event.hasClip || event.id.isEmpty) continue;
    // Wait for +10s post window plus Frigate's ~18s 10s-segment flush margin
    // so client-side prewarm never races an incomplete trailing recording segment.
    final ageSec = (now.millisecondsSinceEpoch ~/ 1000) - event.startTime.round();
    if (ageSec < 28) continue;

    final dedupeKey = '${connection.profile?.id ?? ''}::${event.id}::$modeTag';
    if (_prewarmedEventClipKeys.contains(dedupeKey)) {
      triggered++;
      if (triggered >= effectiveMaxCount) break;
      continue;
    }

    if (_prewarmedEventClipKeys.length > 120) {
      _prewarmedEventClipKeys.clear();
    }
    _prewarmedEventClipKeys.add(dedupeKey);

    final url = isLan
        ? buildPaddedEventRemuxClipUrl(baseUrl, event, now: now)
        : buildPaddedEventCompressedClipUrl(baseUrl, event, now: now);
    unawaited(
      client.prewarmMediaUrl(url).then((statusCode) {
        recordClipProxyProbeResult(
          supportNotifier,
          baseUrl: baseUrl,
          statusCode: statusCode,
        );
      }),
    );

    triggered++;
    if (triggered >= effectiveMaxCount) break;
  }
}

/// Builds Frigate's event clip MP4 URL (`GET /api/events/<id>/clip.mp4`).
String buildEventClipUrl(String baseUrl, String eventId) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final encoded = Uri.encodeComponent(eventId);
  return '$clean/api/events/$encoded/clip.mp4';
}

/// Builds Frigate's recording clip MP4 URL for a specific time window
/// (`GET /api/<camera>/start/<start>/end/<end>/clip.mp4`).
String buildRecordingClipUrl({
  required String baseUrl,
  required String cameraName,
  required int startEpochSeconds,
  required int endEpochSeconds,
}) {
  final clean = ServerProfile.normalizeBaseUrl(baseUrl);
  final encodedCam = Uri.encodeComponent(cameraName);
  return '$clean/api/$encodedCam/start/$startEpochSeconds/end/$endEpochSeconds/clip.mp4';
}

/// Builds a fixed-window event highlight clip URL centered on `event.startTime`
/// (`[startTime - preSeconds, startTime + postSeconds]`, default 10s before +
/// 10s after = 20s total, clamped to `now` if the event just occurred).
///
/// Anchoring strictly to `startTime` (rather than stretching to `endTime` or
/// `now` on lingering/ongoing events) guarantees every event clip stays crisp
/// (~20s, fast download) instead of ballooning into multi-minute MP4 files.
String buildPaddedEventClipUrl(
  String baseUrl,
  FrigateEventItem event, {
  int preSeconds = 10,
  int postSeconds = 10,
  DateTime? now,
}) {
  if (event.camera.trim().isEmpty || event.startTime <= 0) {
    return buildEventClipUrl(baseUrl, event.id);
  }
  final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  final triggerSec = event.startTime.round();
  final rawStart = triggerSec - preSeconds;
  final startSec = rawStart > 0 ? rawStart : 0;
  final rawEnd = triggerSec + postSeconds;
  final endSec = rawEnd > nowSec ? nowSec : rawEnd;
  if (endSec <= startSec) {
    return buildEventClipUrl(baseUrl, event.id);
  }
  return buildRecordingClipUrl(
    baseUrl: baseUrl,
    cameraName: event.camera,
    startEpochSeconds: startSec,
    endEpochSeconds: endSec,
  );
}
