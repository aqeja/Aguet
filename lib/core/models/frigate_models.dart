import 'package:flutter/foundation.dart';

import 'camera_grouping.dart';

enum FrigateCameraFeature {
  detect,
  recordings,
  snapshots,
  motion,
  enabled;

  String get apiName => name;
}

@immutable
class FrigateCameraSummary {
  const FrigateCameraSummary({
    required this.name,
    this.enabled = true,
    this.detectEnabled = false,
    this.recordEnabled = false,
    this.snapshotsEnabled = false,
    this.motionEnabled = true,
    this.cameraFps = 0,
    this.processFps = 0,
    this.detectionFps = 0,
    this.skippedFps = 0,
    this.width,
    this.height,
    this.sourceIp,
    this.go2rtcStreamName,
    this.hdStreamName,
    this.subStreamName,
    this.channelLabel,
    this.directRtspUrl,
    this.hdRtspUrl,
    this.subRtspUrl,
    this.hdIsHevc = false,
    this.subIsHevc = false,
    this.motionActive = false,
    this.activeObjectLabel,
  });

  final String name;
  final bool enabled;
  final bool detectEnabled;
  final bool recordEnabled;
  final bool snapshotsEnabled;
  final bool motionEnabled;
  final double cameraFps;
  final double processFps;
  final double detectionFps;
  final double skippedFps;
  final int? width;
  final int? height;

  /// Resolved upstream device IP/host (tracing through go2rtc restreams).
  final String? sourceIp;

  /// Primary go2rtc stream name (prefers HD main stream).
  final String? go2rtcStreamName;

  /// High-resolution main/record stream name in go2rtc.
  final String? hdStreamName;

  /// Low-resolution sub/detect stream name in go2rtc (if distinct from HD).
  final String? subStreamName;

  /// Concise channel/stream hint extracted from the stream URL (e.g. `CH 1`).
  final String? channelLabel;

  /// Direct RTSP fallback URL (prefers HD main stream).
  final String? directRtspUrl;
  final String? hdRtspUrl;
  final String? subRtspUrl;

  /// Whether the HD / Sub go2rtc stream uses H.265 (HEVC), detected from `/api/go2rtc/streams`.
  final bool hdIsHevc;
  final bool subIsHevc;

  /// Live motion state pushed by Frigate `/ws`.
  final bool motionActive;

  /// Active detected object label (e.g. `person`, `car`) pushed by `/ws`.
  final String? activeObjectLabel;

  String get effectiveStreamName => hdStreamName ?? go2rtcStreamName ?? name;

  bool get hasDualQualityStreams =>
      hdStreamName != null &&
      subStreamName != null &&
      hdStreamName != subStreamName;

  bool isHevcForQuality(StreamQuality quality) {
    return switch (quality) {
      StreamQuality.hd => hdIsHevc,
      StreamQuality.sub => subIsHevc,
    };
  }

  String streamNameForQuality(StreamQuality quality) {
    return switch (quality) {
      StreamQuality.hd => hdStreamName ?? go2rtcStreamName ?? subStreamName ?? name,
      StreamQuality.sub => subStreamName ?? hdStreamName ?? go2rtcStreamName ?? name,
    };
  }

  String? rtspUrlForQuality(StreamQuality quality) {
    return switch (quality) {
      StreamQuality.hd => hdRtspUrl ?? directRtspUrl ?? subRtspUrl,
      StreamQuality.sub => subRtspUrl ?? directRtspUrl ?? hdRtspUrl,
    };
  }

  bool featureValue(FrigateCameraFeature feature) => switch (feature) {
        FrigateCameraFeature.detect => detectEnabled,
        FrigateCameraFeature.recordings => recordEnabled,
        FrigateCameraFeature.snapshots => snapshotsEnabled,
        FrigateCameraFeature.motion => motionEnabled,
        FrigateCameraFeature.enabled => enabled,
      };

  FrigateCameraSummary withFeature(
    FrigateCameraFeature feature,
    bool value,
  ) {
    return switch (feature) {
      FrigateCameraFeature.detect => copyWith(detectEnabled: value),
      FrigateCameraFeature.recordings => copyWith(recordEnabled: value),
      FrigateCameraFeature.snapshots => copyWith(snapshotsEnabled: value),
      FrigateCameraFeature.motion => copyWith(motionEnabled: value),
      FrigateCameraFeature.enabled => copyWith(enabled: value),
    };
  }

  FrigateCameraSummary copyWith({
    bool? enabled,
    bool? detectEnabled,
    bool? recordEnabled,
    bool? snapshotsEnabled,
    bool? motionEnabled,
    double? cameraFps,
    double? processFps,
    double? detectionFps,
    double? skippedFps,
    int? width,
    int? height,
    String? sourceIp,
    String? go2rtcStreamName,
    String? hdStreamName,
    String? subStreamName,
    String? channelLabel,
    String? directRtspUrl,
    String? hdRtspUrl,
    String? subRtspUrl,
    bool? hdIsHevc,
    bool? subIsHevc,
    bool? motionActive,
    String? activeObjectLabel,
    bool clearActiveObjectLabel = false,
  }) {
    return FrigateCameraSummary(
      name: name,
      enabled: enabled ?? this.enabled,
      detectEnabled: detectEnabled ?? this.detectEnabled,
      recordEnabled: recordEnabled ?? this.recordEnabled,
      snapshotsEnabled: snapshotsEnabled ?? this.snapshotsEnabled,
      motionEnabled: motionEnabled ?? this.motionEnabled,
      cameraFps: cameraFps ?? this.cameraFps,
      processFps: processFps ?? this.processFps,
      detectionFps: detectionFps ?? this.detectionFps,
      skippedFps: skippedFps ?? this.skippedFps,
      width: width ?? this.width,
      height: height ?? this.height,
      sourceIp: sourceIp ?? this.sourceIp,
      go2rtcStreamName: go2rtcStreamName ?? this.go2rtcStreamName,
      hdStreamName: hdStreamName ?? this.hdStreamName,
      subStreamName: subStreamName ?? this.subStreamName,
      channelLabel: channelLabel ?? this.channelLabel,
      directRtspUrl: directRtspUrl ?? this.directRtspUrl,
      hdRtspUrl: hdRtspUrl ?? this.hdRtspUrl,
      subRtspUrl: subRtspUrl ?? this.subRtspUrl,
      hdIsHevc: hdIsHevc ?? this.hdIsHevc,
      subIsHevc: subIsHevc ?? this.subIsHevc,
      motionActive: motionActive ?? this.motionActive,
      activeObjectLabel: clearActiveObjectLabel
          ? null
          : (activeObjectLabel ?? this.activeObjectLabel),
    );
  }
}

@immutable
class FrigateDetectorStat {
  const FrigateDetectorStat({
    required this.name,
    required this.inferenceSpeedMs,
    this.pid,
  });

  final String name;
  final double inferenceSpeedMs;
  final int? pid;
}

@immutable
class FrigateStorageStat {
  const FrigateStorageStat({
    required this.mount,
    required this.totalMb,
    required this.usedMb,
    required this.freeMb,
    this.mountType,
  });

  final String mount;
  final double totalMb;
  final double usedMb;
  final double freeMb;
  final String? mountType;

  double get usedRatio => totalMb <= 0 ? 0 : (usedMb / totalMb).clamp(0.0, 1.0);
}

@immutable
class FrigateSystemSnapshot {
  const FrigateSystemSnapshot({
    required this.version,
    required this.uptimeSeconds,
    this.systemCpuPercent,
    this.systemMemPercent,
    this.detectors = const [],
    this.storage = const [],
    this.cameras = const [],
    required this.fetchedAt,
  });

  final String version;
  final int uptimeSeconds;
  final double? systemCpuPercent;
  final double? systemMemPercent;
  final List<FrigateDetectorStat> detectors;
  final List<FrigateStorageStat> storage;
  final List<FrigateCameraSummary> cameras;
  final DateTime fetchedAt;

  FrigateSystemSnapshot copyWith({
    String? version,
    int? uptimeSeconds,
    double? systemCpuPercent,
    double? systemMemPercent,
    List<FrigateDetectorStat>? detectors,
    List<FrigateStorageStat>? storage,
    List<FrigateCameraSummary>? cameras,
    DateTime? fetchedAt,
  }) {
    return FrigateSystemSnapshot(
      version: version ?? this.version,
      uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
      systemCpuPercent: systemCpuPercent ?? this.systemCpuPercent,
      systemMemPercent: systemMemPercent ?? this.systemMemPercent,
      detectors: detectors ?? this.detectors,
      storage: storage ?? this.storage,
      cameras: cameras ?? this.cameras,
      fetchedAt: fetchedAt ?? this.fetchedAt,
    );
  }

  /// Combines `GET /api/stats`, `GET /api/config`, and optional
  /// `GET /api/go2rtc/streams` into a unified snapshot.
  factory FrigateSystemSnapshot.fromApi({
    required Map<String, dynamic> statsJson,
    Map<String, dynamic>? configJson,
    Map<String, dynamic>? go2rtcStreamsStatusJson,
    String? fallbackVersion,
  }) {
    final service = _asMap(statsJson['service']);
    final version =
        (service['version'] as String?) ?? fallbackVersion ?? 'unknown';
    final uptimeSeconds = _asInt(service['uptime']) ?? 0;

    final cpuUsages = _asMap(statsJson['cpu_usages']);
    final fullSystem = _asMap(cpuUsages['frigate.full_system']);
    final systemCpu = _asDouble(fullSystem['cpu']);
    final systemMem = _asDouble(fullSystem['mem']);

    final detectorsMap = _asMap(statsJson['detectors']);
    final detectors = <FrigateDetectorStat>[];
    for (final entry in detectorsMap.entries) {
      final data = _asMap(entry.value);
      detectors.add(
        FrigateDetectorStat(
          name: entry.key,
          inferenceSpeedMs: _asDouble(data['inference_speed']) ?? 0,
          pid: _asInt(data['pid']),
        ),
      );
    }

    final storageMap = _asMap(service['storage']);
    final storage = <FrigateStorageStat>[];
    for (final entry in storageMap.entries) {
      final data = _asMap(entry.value);
      storage.add(
        FrigateStorageStat(
          mount: entry.key,
          totalMb: _asDouble(data['total']) ?? 0,
          usedMb: _asDouble(data['used']) ?? 0,
          freeMb: _asDouble(data['free']) ?? 0,
          mountType: data['mount_type'] as String?,
        ),
      );
    }

    // Parse go2rtc streams map for upstream IP tracing & WebRTC/MSE stream names
    final go2rtcMap = _asMap(configJson?['go2rtc']);
    final go2rtcStreamsRaw = _asMap(go2rtcMap['streams']);
    final go2rtcStreams = <String, List<String>>{};
    for (final entry in go2rtcStreamsRaw.entries) {
      final val = entry.value;
      if (val is String && val.trim().isNotEmpty) {
        go2rtcStreams[entry.key] = [val.trim()];
      } else if (val is List) {
        go2rtcStreams[entry.key] =
            val.whereType<String>().map((s) => s.trim()).toList();
      }
    }

    // Detect which go2rtc streams are H.265 / HEVC from `/api/go2rtc/streams`
    final hevcStreamNames = <String>{};
    if (go2rtcStreamsStatusJson != null) {
      for (final entry in go2rtcStreamsStatusJson.entries) {
        final info = _asMap(entry.value);
        final producers = info['producers'];
        if (producers is List) {
          for (final prod in producers) {
            final prodMap = _asMap(prod);
            final medias = prodMap['medias'];
            if (medias is List) {
              for (final m in medias) {
                final text = m.toString().toUpperCase();
                if (text.contains('H265') || text.contains('HEVC')) {
                  hevcStreamNames.add(entry.key);
                }
              }
            }
          }
        }
      }
    }

    final statsCameras = _asMap(statsJson['cameras']);
    final configCameras = _asMap(configJson?['cameras']);
    final cameraNames = <String>{
      ...configCameras.keys,
      ...statsCameras.keys,
    }.toList()
      ..sort();

    final cameras = <FrigateCameraSummary>[];
    for (final name in cameraNames) {
      final stat = _asMap(statsCameras[name]);
      final cfg = _asMap(configCameras[name]);
      final detectCfg = _asMap(cfg['detect']);
      final recordCfg = _asMap(cfg['record']);
      final snapCfg = _asMap(cfg['snapshots']);
      final motionCfg = _asMap(cfg['motion']);

      final sourceInfo = resolveCameraSourceInfo(
        cameraName: name,
        cameraConfig: cfg,
        go2rtcStreams: go2rtcStreams,
      );

      cameras.add(
        FrigateCameraSummary(
          name: name,
          enabled: (cfg['enabled'] as bool?) ?? true,
          detectEnabled: (stat['detection_enabled'] as bool?) ??
              (detectCfg['enabled'] as bool?) ??
              false,
          recordEnabled: (recordCfg['enabled'] as bool?) ?? false,
          snapshotsEnabled: (snapCfg['enabled'] as bool?) ?? false,
          motionEnabled: (motionCfg['enabled'] as bool?) ?? true,
          cameraFps: _asDouble(stat['camera_fps']) ?? 0,
          processFps: _asDouble(stat['process_fps']) ?? 0,
          detectionFps: _asDouble(stat['detection_fps']) ?? 0,
          skippedFps: _asDouble(stat['skipped_fps']) ?? 0,
          width: _asInt(detectCfg['width']),
          height: _asInt(detectCfg['height']),
          sourceIp: sourceInfo.sourceIp,
          go2rtcStreamName: sourceInfo.go2rtcStreamName,
          hdStreamName: sourceInfo.hdStreamName,
          subStreamName: sourceInfo.subStreamName,
          channelLabel: sourceInfo.channelLabel,
          directRtspUrl: sourceInfo.directRtspUrl,
          hdRtspUrl: sourceInfo.hdRtspUrl,
          subRtspUrl: sourceInfo.subRtspUrl,
          hdIsHevc: sourceInfo.hdStreamName != null &&
              hevcStreamNames.contains(sourceInfo.hdStreamName),
          subIsHevc: sourceInfo.subStreamName != null &&
              hevcStreamNames.contains(sourceInfo.subStreamName),
        ),
      );
    }

    return FrigateSystemSnapshot(
      version: version,
      uptimeSeconds: uptimeSeconds,
      systemCpuPercent: systemCpu,
      systemMemPercent: systemMem,
      detectors: detectors,
      storage: storage,
      cameras: cameras,
      fetchedAt: DateTime.now(),
    );
  }
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  return const {};
}

double? _asDouble(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  if (value is String) {
    final cleaned = value.replaceAll('%', '').trim();
    return double.tryParse(cleaned);
  }
  return null;
}

int? _asInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
