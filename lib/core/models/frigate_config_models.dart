import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Capabilities and presets returned by `GET /api/<camera>/ptz/info`.
@immutable
class FrigateCameraPtzInfo {
  const FrigateCameraPtzInfo({
    required this.cameraName,
    this.features = const [],
    this.presets = const [],
  });

  final String cameraName;
  final List<String> features;
  final List<String> presets;

  bool get supportsPanTilt => features.any(
        (f) => f == 'pt' || f == 'pt-r' || f == 'pt-r-fov',
      );

  bool get supportsZoom => features.any(
        (f) => f == 'zoom' || f == 'zoom-r',
      );

  bool get isSupported =>
      supportsPanTilt || supportsZoom || presets.isNotEmpty;

  factory FrigateCameraPtzInfo.fromJson(
    String cameraName,
    Map<String, dynamic> json,
  ) {
    final features = (json['features'] is List)
        ? (json['features'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final presets = (json['presets'] is List)
        ? (json['presets'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    return FrigateCameraPtzInfo(
      cameraName: json['name']?.toString().isNotEmpty == true
          ? json['name'].toString()
          : cameraName,
      features: features,
      presets: presets,
    );
  }
}

/// Result of Frigate's `GET /api/ffprobe?paths=<rtsp_url>` stream inspection.
@immutable
class FrigateFfprobeResult {
  const FrigateFfprobeResult({
    required this.reachable,
    this.videoCodec,
    this.audioCodec,
    this.width,
    this.height,
    this.fps,
    this.errorMessage,
  });

  final bool reachable;
  final String? videoCodec;
  final String? audioCodec;
  final int? width;
  final int? height;
  final double? fps;
  final String? errorMessage;

  String get summaryText {
    if (!reachable) return errorMessage ?? 'Stream unreachable';
    final parts = <String>[];
    if (videoCodec != null && videoCodec!.isNotEmpty) {
      parts.add(videoCodec!.toUpperCase());
    }
    if (width != null && height != null && width! > 0 && height! > 0) {
      parts.add('$width×$height');
    }
    if (fps != null && fps! > 0) {
      parts.add('${fps!.toStringAsFixed(0)} fps');
    }
    if (audioCodec != null && audioCodec!.isNotEmpty) {
      parts.add(audioCodec!.toUpperCase());
    }
    return parts.isEmpty ? 'OK' : parts.join(' · ');
  }

  factory FrigateFfprobeResult.fromApiResponse(dynamic raw) {
    // Frigate `/api/ffprobe` typically returns a list of probe objects:
    // `[{ "return_code": 0, "stderr": "", "stdout": { "streams": [...] } }]`
    Map<String, dynamic>? item;
    if (raw is List && raw.isNotEmpty && raw.first is Map) {
      item = (raw.first as Map).map((k, v) => MapEntry(k.toString(), v));
    } else if (raw is Map) {
      item = raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (item == null) {
      return const FrigateFfprobeResult(
        reachable: false,
        errorMessage: 'Unexpected ffprobe response',
      );
    }

    final rc = item['return_code'];
    final stdoutObj = item['stdout'];
    if (rc != null && rc != 0) {
      final stderrText = item['stderr']?.toString().trim();
      return FrigateFfprobeResult(
        reachable: false,
        errorMessage: (stderrText != null && stderrText.isNotEmpty)
            ? stderrText
            : 'ffprobe exited with code $rc',
      );
    }

    List<dynamic>? streams;
    if (stdoutObj is Map && stdoutObj['streams'] is List) {
      streams = stdoutObj['streams'] as List;
    } else if (stdoutObj is String) {
      try {
        final decoded = jsonDecode(stdoutObj);
        if (decoded is Map && decoded['streams'] is List) {
          streams = decoded['streams'] as List;
        }
      } catch (_) {}
    } else if (item['streams'] is List) {
      streams = item['streams'] as List;
    }

    if (streams == null || streams.isEmpty) {
      return const FrigateFfprobeResult(
        reachable: false,
        errorMessage: 'No media streams found',
      );
    }

    String? vCodec;
    String? aCodec;
    int? w;
    int? h;
    double? fps;

    for (final s in streams) {
      if (s is! Map) continue;
      final type = s['codec_type']?.toString();
      if (type == 'video' && vCodec == null) {
        vCodec = s['codec_name']?.toString();
        w = (s['width'] is num) ? (s['width'] as num).toInt() : null;
        h = (s['height'] is num) ? (s['height'] as num).toInt() : null;
        fps = _parseFractionFps(
          s['avg_frame_rate']?.toString() ?? s['r_frame_rate']?.toString(),
        );
      } else if (type == 'audio' && aCodec == null) {
        aCodec = s['codec_name']?.toString();
      }
    }

    return FrigateFfprobeResult(
      reachable: vCodec != null,
      videoCodec: vCodec,
      audioCodec: aCodec,
      width: w,
      height: h,
      fps: fps,
      errorMessage: vCodec == null ? 'No video track detected' : null,
    );
  }
}

double? _parseFractionFps(String? raw) {
  if (raw == null || raw.isEmpty || raw == '0/0') return null;
  if (raw.contains('/')) {
    final parts = raw.split('/');
    if (parts.length == 2) {
      final numVal = double.tryParse(parts[0]);
      final denVal = double.tryParse(parts[1]);
      if (numVal != null && denVal != null && denVal > 0) {
        return numVal / denVal;
      }
    }
  }
  return double.tryParse(raw);
}

/// Outcome of `POST /api/config/save` or `PUT /api/config/set`.
@immutable
class FrigateConfigSaveResult {
  const FrigateConfigSaveResult({
    required this.success,
    required this.message,
  });

  final bool success;
  final String message;
}

/// A camera discovered on the local LAN via ONVIF WS-Discovery (`239.255.255.250:3702`).
@immutable
class DiscoveredOnvifCamera {
  const DiscoveredOnvifCamera({
    required this.ip,
    required this.xAddr,
    this.name,
    this.hardware,
    this.manufacturer,
    this.onvifPort = 80,
  });

  final String ip;
  final String xAddr;
  final String? name;
  final String? hardware;
  final String? manufacturer;
  final int onvifPort;

  String get displayTitle {
    final parts = <String>[
      if (manufacturer != null && manufacturer!.isNotEmpty) manufacturer!,
      if (hardware != null && hardware!.isNotEmpty) hardware!,
      if (name != null &&
          name!.isNotEmpty &&
          name != hardware &&
          name != manufacturer)
        name!,
    ];
    return parts.isEmpty ? 'ONVIF Camera ($ip)' : parts.join(' ');
  }

  /// Suggested safe Frigate camera identifier derived from IP/model.
  String get suggestedCameraId {
    final octets = ip.split('.');
    final suffix = octets.isNotEmpty ? octets.last : 'cam';
    return 'cam_$suffix';
  }
}

/// Well-known RTSP path presets for popular LAN IP cameras.
enum CameraBrandPreset {
  custom,
  tplinkTapo,
  hikvision,
  dahua,
  reolink,
  ezviz,
}

extension CameraBrandPresetX on CameraBrandPreset {
  String get label => switch (this) {
        CameraBrandPreset.custom => 'Custom RTSP',
        CameraBrandPreset.tplinkTapo => 'TP-Link / Tapo',
        CameraBrandPreset.hikvision => 'Hikvision',
        CameraBrandPreset.dahua => 'Dahua / Imou',
        CameraBrandPreset.reolink => 'Reolink',
        CameraBrandPreset.ezviz => 'EZVIZ / 萤石',
      };

  String mainPathTemplate(String ip, String user, String pass) {
    final auth = user.isNotEmpty ? '$user:$pass@' : '';
    return switch (this) {
      CameraBrandPreset.tplinkTapo => 'rtsp://$auth$ip:554/stream1',
      CameraBrandPreset.hikvision =>
        'rtsp://$auth$ip:554/Streaming/Channels/101',
      CameraBrandPreset.dahua =>
        'rtsp://$auth$ip:554/cam/realmonitor?channel=1&subtype=0',
      CameraBrandPreset.reolink => 'rtsp://$auth$ip:554/h264Preview_01_main',
      CameraBrandPreset.ezviz => 'rtsp://$auth$ip:554/h264/ch1/main/av_stream',
      CameraBrandPreset.custom => 'rtsp://$auth$ip:554/stream1',
    };
  }

  String subPathTemplate(String ip, String user, String pass) {
    final auth = user.isNotEmpty ? '$user:$pass@' : '';
    return switch (this) {
      CameraBrandPreset.tplinkTapo => 'rtsp://$auth$ip:554/stream2',
      CameraBrandPreset.hikvision =>
        'rtsp://$auth$ip:554/Streaming/Channels/102',
      CameraBrandPreset.dahua =>
        'rtsp://$auth$ip:554/cam/realmonitor?channel=1&subtype=1',
      CameraBrandPreset.reolink => 'rtsp://$auth$ip:554/h264Preview_01_sub',
      CameraBrandPreset.ezviz => 'rtsp://$auth$ip:554/h264/ch1/sub/av_stream',
      CameraBrandPreset.custom => 'rtsp://$auth$ip:554/stream2',
    };
  }
}

/// Draft payload for adding/provisioning a LAN RTSP/ONVIF camera into Frigate.
@immutable
class CameraProvisionDraft {
  const CameraProvisionDraft({
    required this.cameraName,
    required this.mainRtspUrl,
    this.subRtspUrl,
    this.useGo2rtc = true,
    this.detectFps = 5,
    this.recordEnabled = true,
    this.snapshotsEnabled = true,
    this.trackLabels = const ['person', 'car', 'dog'],
    this.enableOnvifPtz = false,
    this.onvifHost,
    this.onvifPort = 80,
    this.onvifUser,
    this.onvifPassword,
  });

  final String cameraName;
  final String mainRtspUrl;
  final String? subRtspUrl;
  final bool useGo2rtc;
  final int detectFps;
  final bool recordEnabled;
  final bool snapshotsEnabled;
  final List<String> trackLabels;
  final bool enableOnvifPtz;
  final String? onvifHost;
  final int onvifPort;
  final String? onvifUser;
  final String? onvifPassword;

  /// Generates a clean Frigate `PUT /api/config/set` `config_data` patch that
  /// wires `go2rtc.streams` (default) + `cameras.<name>` + optional ONVIF PTZ.
  Map<String, dynamic> toFrigateConfigPatch() {
    final safeName = cameraName.trim();
    final mainUrl = mainRtspUrl.trim();
    final subUrl = subRtspUrl?.trim();
    final hasSub = subUrl != null && subUrl.isNotEmpty;

    final mainStreamKey = '${safeName}_main';
    final subStreamKey = '${safeName}_sub';

    final patch = <String, dynamic>{};

    final inputs = <Map<String, dynamic>>[];
    if (useGo2rtc) {
      patch['go2rtc'] = {
        'streams': {
          mainStreamKey: [mainUrl],
          if (hasSub) subStreamKey: [subUrl],
        },
      };
      if (hasSub) {
        inputs.add({
          'path': 'rtsp://127.0.0.1:8554/$subStreamKey',
          'input_args': 'preset-rtsp-restream',
          'roles': ['detect'],
        });
        inputs.add({
          'path': 'rtsp://127.0.0.1:8554/$mainStreamKey',
          'input_args': 'preset-rtsp-restream',
          'roles': ['record'],
        });
      } else {
        inputs.add({
          'path': 'rtsp://127.0.0.1:8554/$mainStreamKey',
          'input_args': 'preset-rtsp-restream',
          'roles': ['detect', 'record'],
        });
      }
    } else {
      if (hasSub) {
        inputs.add({
          'path': subUrl,
          'roles': ['detect'],
        });
        inputs.add({
          'path': mainUrl,
          'roles': ['record'],
        });
      } else {
        inputs.add({
          'path': mainUrl,
          'roles': ['detect', 'record'],
        });
      }
    }

    final cameraConfig = <String, dynamic>{
      'enabled': true,
      'ffmpeg': {'inputs': inputs},
      'detect': {
        'enabled': true,
        'fps': detectFps,
      },
      'record': {'enabled': recordEnabled},
      'snapshots': {'enabled': snapshotsEnabled},
      'objects': {'track': trackLabels},
      if (useGo2rtc)
        'live': {
          'streams': {
            '主码流': mainStreamKey,
            if (hasSub) '子码流': subStreamKey,
          },
        },
    };

    if (enableOnvifPtz &&
        onvifHost != null &&
        onvifHost!.trim().isNotEmpty) {
      cameraConfig['onvif'] = {
        'host': onvifHost!.trim(),
        'port': onvifPort,
        if (onvifUser != null && onvifUser!.trim().isNotEmpty)
          'user': onvifUser!.trim(),
        if (onvifPassword != null && onvifPassword!.isNotEmpty)
          'password': onvifPassword,
      };
    }

    patch['cameras'] = {safeName: cameraConfig};
    return patch;
  }
}

enum DiffLineKind { unchanged, added, removed }

@immutable
class ConfigDiffLine {
  const ConfigDiffLine({
    required this.kind,
    required this.text,
    this.lineNumber,
  });

  final DiffLineKind kind;
  final String text;
  final int? lineNumber;
}

/// Computes a clean line-by-line diff (LCS-based) for YAML diff confirmation
/// dialogs before saving Frigate configuration changes.
List<ConfigDiffLine> computeConfigLineDiff(String before, String after) {
  final a = before.replaceAll('\r\n', '\n').split('\n');
  final b = after.replaceAll('\r\n', '\n').split('\n');
  final n = a.length;
  final m = b.length;

  // Guard against huge configs: fall back to simple index comparison above 800 lines
  if (n * m > 400000) {
    final maxLen = n > m ? n : m;
    final out = <ConfigDiffLine>[];
    for (var i = 0; i < maxLen; i++) {
      final left = i < n ? a[i] : null;
      final right = i < m ? b[i] : null;
      if (left == right && left != null) {
        out.add(ConfigDiffLine(kind: DiffLineKind.unchanged, text: left, lineNumber: i + 1));
      } else {
        if (left != null) {
          out.add(ConfigDiffLine(kind: DiffLineKind.removed, text: left, lineNumber: i + 1));
        }
        if (right != null) {
          out.add(ConfigDiffLine(kind: DiffLineKind.added, text: right, lineNumber: i + 1));
        }
      }
    }
    return out;
  }

  final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      if (a[i] == b[j]) {
        dp[i][j] = dp[i + 1][j + 1] + 1;
      } else {
        dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
      }
    }
  }

  final result = <ConfigDiffLine>[];
  var i = 0;
  var j = 0;
  while (i < n && j < m) {
    if (a[i] == b[j]) {
      result.add(ConfigDiffLine(kind: DiffLineKind.unchanged, text: a[i], lineNumber: j + 1));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      result.add(ConfigDiffLine(kind: DiffLineKind.removed, text: a[i], lineNumber: i + 1));
      i++;
    } else {
      result.add(ConfigDiffLine(kind: DiffLineKind.added, text: b[j], lineNumber: j + 1));
      j++;
    }
  }
  while (i < n) {
    result.add(ConfigDiffLine(kind: DiffLineKind.removed, text: a[i], lineNumber: i + 1));
    i++;
  }
  while (j < m) {
    result.add(ConfigDiffLine(kind: DiffLineKind.added, text: b[j], lineNumber: j + 1));
    j++;
  }
  return result;
}
