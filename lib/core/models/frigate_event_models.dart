import 'package:flutter/foundation.dart';

/// Represents a Frigate detected event from `GET /api/events`.
@immutable
class FrigateEventItem {
  const FrigateEventItem({
    required this.id,
    required this.camera,
    required this.label,
    required this.startTime,
    this.endTime,
    this.subLabel,
    this.topScore = 0,
    this.hasClip = false,
    this.hasSnapshot = false,
    this.retainIndefinitely = false,
    this.zones = const [],
    this.thumbnailBase64,
    this.severity,
    this.reviewed = false,
  });

  final String id;
  final String camera;
  final String label;
  final double startTime;
  final double? endTime;
  final String? subLabel;
  final double topScore;
  final bool hasClip;
  final bool hasSnapshot;
  final bool retainIndefinitely;
  final List<String> zones;
  final String? thumbnailBase64;
  final String? severity;
  final bool reviewed;

  DateTime get startDateTime => DateTime.fromMillisecondsSinceEpoch(
        (startTime * 1000).round(),
      );

  DateTime? get endDateTime => endTime == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch((endTime! * 1000).round());

  Duration? get duration {
    if (endTime == null || endTime! < startTime) return null;
    return Duration(milliseconds: ((endTime! - startTime) * 1000).round());
  }

  FrigateEventItem copyWith({
    bool? retainIndefinitely,
    bool? reviewed,
    String? severity,
  }) {
    return FrigateEventItem(
      id: id,
      camera: camera,
      label: label,
      startTime: startTime,
      endTime: endTime,
      subLabel: subLabel,
      topScore: topScore,
      hasClip: hasClip,
      hasSnapshot: hasSnapshot,
      retainIndefinitely: retainIndefinitely ?? this.retainIndefinitely,
      zones: zones,
      thumbnailBase64: thumbnailBase64,
      severity: severity ?? this.severity,
      reviewed: reviewed ?? this.reviewed,
    );
  }

  factory FrigateEventItem.fromJson(Map<String, dynamic> json) {
    final data = json['data'];
    double topScore = _asDouble(json['top_score']);
    if (topScore <= 0 && data is Map) {
      topScore = _asDouble(data['top_score'] ?? data['score']);
    }

    String? subLabel;
    final rawSub = json['sub_label'];
    if (rawSub is String && rawSub.trim().isNotEmpty) {
      subLabel = rawSub.trim();
    } else if (rawSub is List && rawSub.isNotEmpty) {
      subLabel = rawSub.first?.toString();
    }

    final zones = <String>[];
    final rawZones = json['zones'];
    if (rawZones is List) {
      for (final z in rawZones) {
        final s = z?.toString().trim() ?? '';
        if (s.isNotEmpty) zones.add(s);
      }
    }

    return FrigateEventItem(
      id: json['id']?.toString() ?? '',
      camera: json['camera']?.toString() ?? '',
      label: json['label']?.toString() ?? 'object',
      startTime: _asDouble(json['start_time']),
      endTime: json['end_time'] == null ? null : _asDouble(json['end_time']),
      subLabel: subLabel,
      topScore: topScore,
      hasClip: json['has_clip'] == true,
      hasSnapshot: json['has_snapshot'] == true,
      retainIndefinitely: json['retain_indefinitely'] == true,
      zones: zones,
      thumbnailBase64: json['thumbnail']?.toString(),
    );
  }
}

/// Represents a Frigate Review item from `GET /api/review` (Frigate 0.14+).
@immutable
class FrigateReviewItem {
  const FrigateReviewItem({
    required this.id,
    required this.camera,
    required this.startTime,
    this.endTime,
    required this.severity,
    this.hasBeenReviewed = false,
    this.thumbPath,
    this.objects = const [],
    this.zones = const [],
    this.detections = const [],
  });

  final String id;
  final String camera;
  final double startTime;
  final double? endTime;
  final String severity; // 'alert' or 'detection'
  final bool hasBeenReviewed;
  final String? thumbPath;
  final List<String> objects;
  final List<String> zones;
  final List<String> detections;

  bool get isAlert => severity.toLowerCase() == 'alert';

  DateTime get startDateTime => DateTime.fromMillisecondsSinceEpoch(
        (startTime * 1000).round(),
      );

  Duration? get duration {
    if (endTime == null || endTime! < startTime) return null;
    return Duration(milliseconds: ((endTime! - startTime) * 1000).round());
  }

  /// Primary associated event ID (for jumping straight into clip playback).
  String? get primaryEventId => detections.isNotEmpty ? detections.first : null;

  FrigateReviewItem copyWith({bool? hasBeenReviewed}) {
    return FrigateReviewItem(
      id: id,
      camera: camera,
      startTime: startTime,
      endTime: endTime,
      severity: severity,
      hasBeenReviewed: hasBeenReviewed ?? this.hasBeenReviewed,
      thumbPath: thumbPath,
      objects: objects,
      zones: zones,
      detections: detections,
    );
  }

  factory FrigateReviewItem.fromJson(Map<String, dynamic> json) {
    final data = json['data'];
    final objects = <String>[];
    final zones = <String>[];
    final detections = <String>[];

    if (data is Map) {
      if (data['objects'] is List) {
        for (final o in data['objects'] as List) {
          final s = o?.toString().trim() ?? '';
          if (s.isNotEmpty && !objects.contains(s)) objects.add(s);
        }
      }
      if (data['zones'] is List) {
        for (final z in data['zones'] as List) {
          final s = z?.toString().trim() ?? '';
          if (s.isNotEmpty && !zones.contains(s)) zones.add(s);
        }
      }
      if (data['detections'] is List) {
        for (final d in data['detections'] as List) {
          final s = d?.toString().trim() ?? '';
          if (s.isNotEmpty) detections.add(s);
        }
      }
    }

    return FrigateReviewItem(
      id: json['id']?.toString() ?? '',
      camera: json['camera']?.toString() ?? '',
      startTime: _asDouble(json['start_time']),
      endTime: json['end_time'] == null ? null : _asDouble(json['end_time']),
      severity: json['severity']?.toString() ?? 'detection',
      hasBeenReviewed: json['has_been_reviewed'] == true,
      thumbPath: json['thumb_path']?.toString(),
      objects: objects,
      zones: zones,
      detections: detections,
    );
  }
}

/// Hourly recording activity bucket from `GET /api/<camera>/recording/summary`.
@immutable
class FrigateRecordingHourSummary {
  const FrigateRecordingHourSummary({
    required this.hour,
    this.durationSeconds = 0,
    this.motion = 0,
    this.objects = 0,
    this.events = 0,
  });

  final int hour; // 0..23
  final int durationSeconds;
  final int motion;
  final int objects;
  final int events;

  factory FrigateRecordingHourSummary.fromJson(Map<String, dynamic> json) {
    final rawHour = json['hour']?.toString() ?? '0';
    return FrigateRecordingHourSummary(
      hour: int.tryParse(rawHour) ?? 0,
      durationSeconds: _asInt(json['duration']),
      motion: _asInt(json['motion']),
      objects: _asInt(json['objects']),
      events: _asInt(json['events']),
    );
  }
}

/// Daily recording summary from `GET /api/<camera>/recording/summary`.
@immutable
class FrigateRecordingDaySummary {
  const FrigateRecordingDaySummary({
    required this.day,
    this.events = 0,
    this.hours = const [],
  });

  /// ISO day string `YYYY-MM-DD`.
  final String day;
  final int events;
  final List<FrigateRecordingHourSummary> hours;

  int get totalDurationSeconds =>
      hours.fold(0, (sum, h) => sum + h.durationSeconds);

  FrigateRecordingHourSummary? hourAt(int h) {
    for (final item in hours) {
      if (item.hour == h) return item;
    }
    return null;
  }

  factory FrigateRecordingDaySummary.fromJson(Map<String, dynamic> json) {
    final hours = <FrigateRecordingHourSummary>[];
    final rawHours = json['hours'];
    if (rawHours is List) {
      for (final h in rawHours) {
        if (h is Map) {
          hours.add(
            FrigateRecordingHourSummary.fromJson(
              h.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    hours.sort((a, b) => a.hour.compareTo(b.hour));

    return FrigateRecordingDaySummary(
      day: json['day']?.toString() ?? '',
      events: _asInt(json['events']),
      hours: hours,
    );
  }
}

/// Concrete recording segment from `GET /api/<camera>/recordings`.
@immutable
class FrigateRecordingSegment {
  const FrigateRecordingSegment({
    required this.id,
    required this.startTime,
    required this.endTime,
    this.duration = 0,
    this.motion = 0,
    this.objects = 0,
  });

  final String id;
  final double startTime;
  final double endTime;
  final double duration;
  final int motion;
  final int objects;

  DateTime get startDateTime => DateTime.fromMillisecondsSinceEpoch(
        (startTime * 1000).round(),
      );

  DateTime get endDateTime => DateTime.fromMillisecondsSinceEpoch(
        (endTime * 1000).round(),
      );

  factory FrigateRecordingSegment.fromJson(Map<String, dynamic> json) {
    return FrigateRecordingSegment(
      id: json['id']?.toString() ?? '',
      startTime: _asDouble(json['start_time']),
      endTime: _asDouble(json['end_time']),
      duration: _asDouble(json['duration']),
      motion: _asInt(json['motion']),
      objects: _asInt(json['objects']),
    );
  }
}

enum EventTimeRangePreset {
  today,
  last24h,
  last7d,
  all,
}

@immutable
class EventsFilterState {
  const EventsFilterState({
    this.camera,
    this.labels = const {},
    this.timeRange = EventTimeRangePreset.last24h,
    this.onlyUnreviewed = false,
    this.onlyRetained = false,
    this.alertsOnly = false,
  });

  final String? camera;
  final Set<String> labels;
  final EventTimeRangePreset timeRange;
  final bool onlyUnreviewed;
  final bool onlyRetained;
  final bool alertsOnly;

  /// Comma-separated Frigate `labels` query parameter (`null` means all objects).
  String? get labelsQueryParam {
    if (labels.isEmpty) return null;
    final sorted = labels.toList()..sort();
    return sorted.join(',');
  }

  int? resolveAfterEpochSeconds({DateTime? now}) {
    final current = now ?? DateTime.now();
    return switch (timeRange) {
      EventTimeRangePreset.today =>
        DateTime(current.year, current.month, current.day)
                .millisecondsSinceEpoch ~/
            1000,
      EventTimeRangePreset.last24h =>
        current.subtract(const Duration(hours: 24)).millisecondsSinceEpoch ~/
            1000,
      EventTimeRangePreset.last7d =>
        current.subtract(const Duration(days: 7)).millisecondsSinceEpoch ~/
            1000,
      EventTimeRangePreset.all => null,
    };
  }

  EventsFilterState toggleLabel(String label) {
    final next = Set<String>.from(labels);
    if (!next.add(label)) {
      next.remove(label);
    }
    return copyWith(labels: next);
  }

  EventsFilterState copyWith({
    String? camera,
    bool clearCamera = false,
    Set<String>? labels,
    bool clearLabels = false,
    EventTimeRangePreset? timeRange,
    bool? onlyUnreviewed,
    bool? onlyRetained,
    bool? alertsOnly,
  }) {
    return EventsFilterState(
      camera: clearCamera ? null : (camera ?? this.camera),
      labels: clearLabels ? const {} : (labels ?? this.labels),
      timeRange: timeRange ?? this.timeRange,
      onlyUnreviewed: onlyUnreviewed ?? this.onlyUnreviewed,
      onlyRetained: onlyRetained ?? this.onlyRetained,
      alertsOnly: alertsOnly ?? this.alertsOnly,
    );
  }
}

double _asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
