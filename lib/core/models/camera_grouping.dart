import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_preferences.dart';
import 'frigate_models.dart';

enum StreamQuality { hd, sub }

@immutable
class CameraSourceInfo {
  const CameraSourceInfo({
    this.sourceIp,
    this.go2rtcStreamName,
    this.hdStreamName,
    this.subStreamName,
    this.channelLabel,
    this.directRtspUrl,
    this.hdRtspUrl,
    this.subRtspUrl,
  });

  final String? sourceIp;

  /// Primary go2rtc stream name (prefers main/HD stream).
  final String? go2rtcStreamName;

  /// High-resolution main/record stream name in go2rtc.
  final String? hdStreamName;

  /// Low-resolution sub/detect stream name in go2rtc (if distinct from HD).
  final String? subStreamName;

  final String? channelLabel;
  final String? directRtspUrl;
  final String? hdRtspUrl;
  final String? subRtspUrl;
}

/// Extracts upstream device IP, main/HD and sub/SD go2rtc stream names, and
/// channel label from a Frigate camera config block, tracing through
/// `go2rtc.streams` whenever `ffmpeg.inputs` points to loopback (`127.0.0.1`).
CameraSourceInfo resolveCameraSourceInfo({
  required String cameraName,
  required Map<String, dynamic> cameraConfig,
  required Map<String, List<String>> go2rtcStreams,
}) {
  String? hdStreamName;
  String? subStreamName;
  String? hdRtspUrl;
  String? subRtspUrl;

  bool looksLikeSubName(String value) {
    final lower = value.toLowerCase();
    return RegExp(r'(^|[_\-\s])(sub|sd|low|detect|minor|fluent)([_\-\s]|$)')
            .hasMatch(lower) ||
        lower.endsWith('_sub') ||
        lower.endsWith('-sub');
  }

  bool looksLikeHdName(String value) {
    final lower = value.toLowerCase();
    return RegExp(r'(^|[_\-\s])(main|hd|high|hi|record|major|4k|uhd)([_\-\s]|$)')
            .hasMatch(lower) ||
        lower.endsWith('_main') ||
        lower.endsWith('_hd');
  }

  // 1. Inspect Frigate 0.15+ `live.streams` map (e.g. {"Main": "cam", "Sub": "cam_sub"})
  final liveCfg = cameraConfig['live'];
  if (liveCfg is Map) {
    final streams = liveCfg['streams'];
    if (streams is Map && streams.isNotEmpty) {
      for (final entry in streams.entries) {
        final label = entry.key.toString().trim();
        final stream = entry.value?.toString().trim() ?? '';
        if (stream.isEmpty) continue;

        if (looksLikeSubName(label) || looksLikeSubName(stream)) {
          subStreamName ??= stream;
        } else if (looksLikeHdName(label) || looksLikeHdName(stream)) {
          hdStreamName ??= stream;
        }
      }
      // If none matched explicit keywords, first non-sub entry is HD
      if (hdStreamName == null) {
        for (final val in streams.values) {
          final s = val?.toString().trim() ?? '';
          if (s.isNotEmpty && s != subStreamName) {
            hdStreamName = s;
            break;
          }
        }
      }
    } else if (liveCfg['stream_name'] is String &&
        (liveCfg['stream_name'] as String).trim().isNotEmpty) {
      hdStreamName ??= (liveCfg['stream_name'] as String).trim();
    }
  }

  // 2. Inspect `ffmpeg.inputs` using `roles` (`record` = HD main, `detect` = sub)
  final rawPaths = <String>[];
  final ffmpegCfg = cameraConfig['ffmpeg'];
  if (ffmpegCfg is Map) {
    final inputs = ffmpegCfg['inputs'];
    if (inputs is List) {
      for (final item in inputs) {
        if (item is! Map || item['path'] is! String) continue;
        final path = (item['path'] as String).trim();
        if (path.isEmpty) continue;
        rawPaths.add(path);

        final roles = (item['roles'] is List)
            ? (item['roles'] as List)
                .map((r) => r.toString().toLowerCase())
                .toSet()
            : const <String>{};
        final isRecord = roles.contains('record');
        final isDetectOnly = roles.contains('detect') && !isRecord;

        final uri = _safeParseStreamUri(path);
        final isLoopback = uri != null && _isLoopbackHost(uri.host);
        final loopbackStream = (isLoopback && uri.pathSegments.isNotEmpty)
            ? uri.pathSegments.last
            : null;
        final isDirectRtsp =
            uri != null && !isLoopback && (uri.scheme == 'rtsp' || uri.scheme == 'rtsps');

        if (isRecord) {
          if (loopbackStream != null && loopbackStream.isNotEmpty) {
            hdStreamName ??= loopbackStream;
          }
          if (isDirectRtsp) {
            hdRtspUrl ??= path;
          }
        } else if (isDetectOnly) {
          if (loopbackStream != null && loopbackStream.isNotEmpty) {
            subStreamName ??= loopbackStream;
          }
          if (isDirectRtsp) {
            subRtspUrl ??= path;
          }
        } else {
          if (loopbackStream != null && loopbackStream.isNotEmpty) {
            if (looksLikeSubName(loopbackStream)) {
              subStreamName ??= loopbackStream;
            } else {
              hdStreamName ??= loopbackStream;
            }
          }
          if (isDirectRtsp) {
            hdRtspUrl ??= path;
          }
        }
      }
    }
  }

  // 3. Check `go2rtc.streams` conventions for sibling main/sub stream keys
  if (hdStreamName == null) {
    for (final candidate in [
      cameraName,
      '${cameraName}_main',
      '${cameraName}_hd',
    ]) {
      if (go2rtcStreams.containsKey(candidate)) {
        hdStreamName = candidate;
        break;
      }
    }
  }
  if (subStreamName == null) {
    for (final candidate in [
      '${cameraName}_sub',
      '${cameraName}_sd',
      '${cameraName}_detect',
    ]) {
      if (go2rtcStreams.containsKey(candidate) && candidate != hdStreamName) {
        subStreamName = candidate;
        break;
      }
    }
  }

  // Avoid duplicate subStreamName when identical to hdStreamName
  if (subStreamName == hdStreamName) {
    subStreamName = null;
  }

  final primaryStreamName = hdStreamName ?? subStreamName;

  // 4. Resolve upstream device IP, channel label & direct RTSP URLs
  final upstreamCandidates = <String>[];
  if (hdStreamName != null && go2rtcStreams.containsKey(hdStreamName)) {
    upstreamCandidates.addAll(go2rtcStreams[hdStreamName]!);
  }
  if (subStreamName != null && go2rtcStreams.containsKey(subStreamName)) {
    upstreamCandidates.addAll(go2rtcStreams[subStreamName]!);
  }
  for (final path in rawPaths) {
    final uri = _safeParseStreamUri(path);
    if (uri != null && !_isLoopbackHost(uri.host)) {
      upstreamCandidates.add(path);
    }
  }

  // Also resolve direct RTSP URLs from go2rtc streams for HD / Sub fallbacks
  if (hdRtspUrl == null &&
      hdStreamName != null &&
      go2rtcStreams.containsKey(hdStreamName)) {
    for (final s in go2rtcStreams[hdStreamName]!) {
      final u = _safeParseStreamUri(s);
      if (u != null && !_isLoopbackHost(u.host) &&
          (u.scheme == 'rtsp' || u.scheme == 'rtsps')) {
        hdRtspUrl = s;
        break;
      }
    }
  }
  if (subRtspUrl == null &&
      subStreamName != null &&
      go2rtcStreams.containsKey(subStreamName)) {
    for (final s in go2rtcStreams[subStreamName]!) {
      final u = _safeParseStreamUri(s);
      if (u != null && !_isLoopbackHost(u.host) &&
          (u.scheme == 'rtsp' || u.scheme == 'rtsps')) {
        subRtspUrl = s;
        break;
      }
    }
  }

  String? sourceIp;
  String? channelLabel;
  String? directRtspUrl = hdRtspUrl ?? subRtspUrl;

  for (final candidate in upstreamCandidates) {
    final uri = _safeParseStreamUri(candidate);
    if (uri == null || uri.host.isEmpty || _isLoopbackHost(uri.host)) {
      continue;
    }
    sourceIp ??= uri.host.toLowerCase();
    channelLabel ??= extractChannelLabelFromUri(uri);
    if (directRtspUrl == null &&
        (uri.scheme == 'rtsp' || uri.scheme == 'rtsps')) {
      directRtspUrl = candidate;
    }
    if (sourceIp.isNotEmpty && channelLabel != null) break;
  }

  return CameraSourceInfo(
    sourceIp: sourceIp,
    go2rtcStreamName: primaryStreamName,
    hdStreamName: hdStreamName,
    subStreamName: subStreamName,
    channelLabel: channelLabel,
    directRtspUrl: directRtspUrl,
    hdRtspUrl: hdRtspUrl,
    subRtspUrl: subRtspUrl,
  );
}

/// Parses go2rtc / Frigate stream specs like:
/// - `rtsp://user:{FRIGATE_RTSP_PASSWORD}@192.168.1.88:554/stream1`
/// - `ffmpeg:rtsp://192.168.1.88:554/ch2#video=h264#hardware`
/// - `rtspx://192.168.1.88/h264Preview_01_main`
Uri? _safeParseStreamUri(String raw) {
  var cleaned = raw.trim();
  if (cleaned.isEmpty) return null;

  // Strip go2rtc source prefixes (e.g. `ffmpeg:`, `exec:`, `bubble:`)
  final prefixMatch = RegExp(r'^[a-zA-Z0-9_+-]+:(https?|rtsps?|rtspx|rtmp|onvif)://')
      .firstMatch(cleaned);
  if (prefixMatch != null) {
    final schemeStart = cleaned.indexOf('://') - prefixMatch.group(1)!.length;
    cleaned = cleaned.substring(schemeStart);
  }

  // Strip go2rtc trailing `#video=...` transcoding directives
  final hashIdx = cleaned.indexOf('#');
  if (hashIdx > 0) {
    cleaned = cleaned.substring(0, hashIdx);
  }

  // Normalize `rtspx://` -> `rtsp://`
  if (cleaned.startsWith('rtspx://')) {
    cleaned = 'rtsp://${cleaned.substring('rtspx://'.length)}';
  }

  // Replace Frigate `{ENV_VAR}` placeholders so Uri.tryParse succeeds
  cleaned = cleaned.replaceAll(RegExp(r'\{[^}]+\}'), 'placeholder');

  final uri = Uri.tryParse(cleaned);
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}

bool _isLoopbackHost(String host) {
  final lower = host.toLowerCase();
  return lower == '127.0.0.1' || lower == 'localhost' || lower == '::1';
}

/// Extracts a concise channel/stream tag from a camera stream URI when present.
String? extractChannelLabelFromUri(Uri uri) {
  final qChannel = uri.queryParameters['channel'] ??
      uri.queryParameters['ch'] ??
      uri.queryParameters['stream'];
  if (qChannel != null && qChannel.trim().isNotEmpty) {
    return 'CH ${qChannel.trim()}';
  }

  final fullPath = uri.path;
  // Reolink style: /h264Preview_01_main, /h264Preview_02_sub
  final reolink =
      RegExp(r'Preview_0?(\d+)_(main|sub)', caseSensitive: false)
          .firstMatch(fullPath);
  if (reolink != null) {
    return 'CH ${reolink.group(1)}';
  }

  // Hikvision / Dahua style: /Streaming/Channels/101, /Channels/201
  final hik = RegExp(r'Channels/(\d+)', caseSensitive: false)
      .firstMatch(fullPath);
  if (hik != null) {
    final code = hik.group(1)!;
    if (code.length >= 3) {
      return 'CH ${code.substring(0, code.length - 2)}';
    }
    return 'CH $code';
  }

  // Generic `/stream1`, `/stream2`, `/ch1`, `/channel2`
  final generic = RegExp(
    r'(?:stream|channel|ch)[_-]?(\d+)',
    caseSensitive: false,
  ).firstMatch(fullPath);
  if (generic != null) {
    return 'CH ${generic.group(1)}';
  }

  if (uri.pathSegments.isNotEmpty) {
    final last = uri.pathSegments.last.trim();
    if (last.isNotEmpty && last.length <= 16) {
      return last;
    }
  }
  return null;
}

enum LiveViewLayoutMode {
  /// Large cards (1 per row on phones, 2 spacious columns on tablets).
  list,

  /// Compact multi-up grid (2 per row on phones, 3–4 columns on tablets).
  grid,
}

@immutable
class CameraLayoutPreferences {
  const CameraLayoutPreferences({
    this.mergeSameIpCameras = true,
    this.groupOverrides = const {},
    this.selectedCameraByGroup = const {},
    this.gridLiveStreaming = false,
    this.viewLayoutMode = LiveViewLayoutMode.list,
    this.cameraOrder = const [],
  });

  /// Global preference for merging same-IP multi-channel cameras.
  final bool mergeSameIpCameras;

  /// Optional per-device-IP overrides (`ip -> true (merged) | false (tiled)`).
  final Map<String, bool> groupOverrides;

  /// Remembers which lens/channel the user last selected for each merged IP.
  final Map<String, String> selectedCameraByGroup;

  /// Whether multi-camera grid tiles play full live video or lightweight snapshots.
  final bool gridLiveStreaming;

  /// User-facing view density mode: List View (large cards) vs Grid View (compact multi-up).
  final LiveViewLayoutMode viewLayoutMode;

  /// Custom user-defined camera ordering by Frigate camera name.
  final List<String> cameraOrder;

  bool shouldMergeIp(String ip) => groupOverrides[ip] ?? mergeSameIpCameras;

  CameraLayoutPreferences copyWith({
    bool? mergeSameIpCameras,
    Map<String, bool>? groupOverrides,
    Map<String, String>? selectedCameraByGroup,
    bool? gridLiveStreaming,
    LiveViewLayoutMode? viewLayoutMode,
    List<String>? cameraOrder,
  }) {
    return CameraLayoutPreferences(
      mergeSameIpCameras: mergeSameIpCameras ?? this.mergeSameIpCameras,
      groupOverrides: groupOverrides ?? this.groupOverrides,
      selectedCameraByGroup:
          selectedCameraByGroup ?? this.selectedCameraByGroup,
      gridLiveStreaming: gridLiveStreaming ?? this.gridLiveStreaming,
      viewLayoutMode: viewLayoutMode ?? this.viewLayoutMode,
      cameraOrder: cameraOrder ?? this.cameraOrder,
    );
  }
}

final cameraLayoutPreferencesProvider =
    NotifierProvider<CameraLayoutPreferencesNotifier, CameraLayoutPreferences>(
  CameraLayoutPreferencesNotifier.new,
);

class CameraLayoutPreferencesNotifier extends Notifier<CameraLayoutPreferences> {
  static const _mergeKey = 'aguet.cameras.merge_same_ip';
  static const _overridesKey = 'aguet.cameras.group_overrides';
  static const _selectedKey = 'aguet.cameras.selected_by_group';
  static const _gridLiveKey = 'aguet.cameras.grid_live_streaming_v2';
  static const _layoutModeKey = 'aguet.cameras.view_layout_mode';
  static const _orderKey = 'aguet.cameras.custom_order';

  @override
  CameraLayoutPreferences build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final rawMode = prefs.getString(_layoutModeKey);
    return CameraLayoutPreferences(
      mergeSameIpCameras: prefs.getBool(_mergeKey) ?? true,
      groupOverrides: _decodeBoolMap(prefs.getString(_overridesKey)),
      selectedCameraByGroup: _decodeStringMap(prefs.getString(_selectedKey)),
      gridLiveStreaming: prefs.getBool(_gridLiveKey) ?? false,
      viewLayoutMode: LiveViewLayoutMode.values.firstWhere(
        (m) => m.name == rawMode,
        orElse: () => LiveViewLayoutMode.list,
      ),
      cameraOrder: List<String>.unmodifiable(
        prefs.getStringList(_orderKey) ?? const <String>[],
      ),
    );
  }

  Future<void> setViewLayoutMode(LiveViewLayoutMode mode) async {
    state = state.copyWith(viewLayoutMode: mode);
    await _persist();
  }

  Future<void> setMergeSameIpCameras(bool enabled) async {
    // Switching the global toggle clears per-IP overrides so the user's
    // one-tap choice applies predictably to all groups.
    state = state.copyWith(
      mergeSameIpCameras: enabled,
      groupOverrides: const {},
    );
    await _persist();
  }

  Future<void> setGroupMergeOverride(String sourceIp, bool merged) async {
    final next = Map<String, bool>.from(state.groupOverrides);
    next[sourceIp] = merged;
    state = state.copyWith(groupOverrides: next);
    await _persist();
  }

  Future<void> selectCameraInGroup(String sourceIp, String cameraName) async {
    final next = Map<String, String>.from(state.selectedCameraByGroup);
    next[sourceIp] = cameraName;
    state = state.copyWith(selectedCameraByGroup: next);
    await _persist();
  }

  Future<void> setGridLiveStreaming(bool enabled) async {
    state = state.copyWith(gridLiveStreaming: enabled);
    await _persist();
  }

  Future<void> setCameraOrder(List<String> order) async {
    final deduped = <String>[];
    final seen = <String>{};
    for (final name in order) {
      final trimmed = name.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        deduped.add(trimmed);
      }
    }
    state = state.copyWith(cameraOrder: List<String>.unmodifiable(deduped));
    await _persist();
  }

  Future<void> resetCameraOrder() async {
    state = state.copyWith(cameraOrder: const []);
    await _persist();
  }

  Future<void> _persist() async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(_mergeKey, state.mergeSameIpCameras);
    await prefs.setString(_overridesKey, jsonEncode(state.groupOverrides));
    await prefs.setString(_selectedKey, jsonEncode(state.selectedCameraByGroup));
    await prefs.setBool(_gridLiveKey, state.gridLiveStreaming);
    await prefs.setString(_layoutModeKey, state.viewLayoutMode.name);
    await prefs.setStringList(_orderKey, state.cameraOrder);
  }

  static Map<String, bool> _decodeBoolMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return decoded.map(
        (k, v) => MapEntry(k.toString(), v == true),
      );
    } catch (_) {
      return const {};
    }
  }

  static Map<String, String> _decodeStringMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return decoded.map(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    } catch (_) {
      return const {};
    }
  }
}

/// Represents either a standalone camera card or a merged multi-channel card
/// (sharing one upstream device IP) on the Live View grid.
@immutable
class LiveCameraCardModel {
  const LiveCameraCardModel({
    required this.cameras,
    required this.activeCamera,
    this.groupIp,
    this.isMerged = false,
    this.canMergeWithSiblings = false,
  });

  final List<FrigateCameraSummary> cameras;
  final FrigateCameraSummary activeCamera;
  final String? groupIp;
  final bool isMerged;

  /// True when this camera shares a device IP with 1+ other cameras, allowing
  /// the user to merge/split directly from the card's overflow menu.
  final bool canMergeWithSiblings;

  /// Computes crisp, differentiated channel labels for switcher pills.
  String channelChipLabel(FrigateCameraSummary cam) {
    if (cameras.length <= 1) return cam.name;

    // 1. If sibling camera names share a common prefix (e.g. `yard_wide`, `yard_zoom`),
    //    display the distinct suffix (`wide`, `zoom`).
    final names = cameras.map((c) => c.name).toList();
    final prefix = _commonWordPrefix(names);
    if (prefix.isNotEmpty) {
      final suffix = cam.name.substring(prefix.length).replaceFirst(
            RegExp(r'^[_.\-\s]+'),
            '',
          );
      if (suffix.isNotEmpty && suffix.length <= 14) {
        return suffix;
      }
    }

    // 2. Otherwise use distinct URI channel labels (e.g. `CH 1`, `CH 2`)
    final labels = cameras.map((c) => c.channelLabel).toList();
    if (cam.channelLabel != null &&
        labels.toSet().length == cameras.length) {
      return cam.channelLabel!;
    }

    return cam.name;
  }

  static String _commonWordPrefix(List<String> items) {
    if (items.length < 2) return '';
    var prefix = items.first;
    for (final item in items.skip(1)) {
      var i = 0;
      while (i < prefix.length && i < item.length && prefix[i] == item[i]) {
        i++;
      }
      prefix = prefix.substring(0, i);
      if (prefix.isEmpty) return '';
    }
    // Trim partial trailing word unless ending on a delimiter
    final delimMatch = RegExp(r'^.*[_.\-\s]').firstMatch(prefix);
    return delimMatch?.group(0) ?? '';
  }
}

/// Sorts [cameras] according to [customOrder], preserving original server order
/// for any cameras not yet present in [customOrder].
List<FrigateCameraSummary> sortCamerasByOrder(
  List<FrigateCameraSummary> cameras,
  List<String> customOrder,
) {
  if (customOrder.isEmpty || cameras.length <= 1) return cameras;
  final rankByName = <String, int>{
    for (var i = 0; i < customOrder.length; i++) customOrder[i]: i,
  };
  final indexed = cameras.indexed.toList();
  indexed.sort((a, b) {
    final rankA = rankByName[a.$2.name];
    final rankB = rankByName[b.$2.name];
    if (rankA != null && rankB != null) return rankA.compareTo(rankB);
    if (rankA != null) return -1;
    if (rankB != null) return 1;
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

/// Groups cameras by resolved [FrigateCameraSummary.sourceIp] according to
/// [CameraLayoutPreferences].
List<LiveCameraCardModel> buildLiveCameraCards(
  List<FrigateCameraSummary> cameras,
  CameraLayoutPreferences prefs,
) {
  final orderedCameras = sortCamerasByOrder(cameras, prefs.cameraOrder);
  final ipBuckets = <String, List<FrigateCameraSummary>>{};
  for (final cam in orderedCameras) {
    final ip = cam.sourceIp;
    if (ip != null && ip.isNotEmpty) {
      ipBuckets.putIfAbsent(ip, () => []).add(cam);
    }
  }

  final emittedMergedIps = <String>{};
  final cards = <LiveCameraCardModel>[];

  for (final cam in orderedCameras) {
    final ip = cam.sourceIp;
    final siblings = (ip != null && ip.isNotEmpty) ? ipBuckets[ip] : null;
    final hasMultipleOnSameIp = siblings != null && siblings.length >= 2;

    if (hasMultipleOnSameIp && prefs.shouldMergeIp(ip!)) {
      if (emittedMergedIps.add(ip)) {
        final preferredName = prefs.selectedCameraByGroup[ip];
        final active = siblings.firstWhere(
          (c) => c.name == preferredName,
          orElse: () => siblings.first,
        );
        cards.add(
          LiveCameraCardModel(
            cameras: siblings,
            activeCamera: active,
            groupIp: ip,
            isMerged: true,
            canMergeWithSiblings: true,
          ),
        );
      }
      continue;
    }

    cards.add(
      LiveCameraCardModel(
        cameras: [cam],
        activeCamera: cam,
        groupIp: hasMultipleOnSameIp ? ip : null,
        isMerged: false,
        canMergeWithSiblings: hasMultipleOnSameIp,
      ),
    );
  }

  return cards;
}

bool hasAnySameIpCameraGroup(List<FrigateCameraSummary> cameras) {
  final counts = <String, int>{};
  for (final cam in cameras) {
    final ip = cam.sourceIp;
    if (ip == null || ip.isEmpty) continue;
    final next = (counts[ip] ?? 0) + 1;
    if (next >= 2) return true;
    counts[ip] = next;
  }
  return false;
}
