import 'package:flutter/foundation.dart';

enum RoutePreference { auto, forceLan, forceWan }

@immutable
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.lanUrl,
    this.iconEmoji = '🏠',
    this.wanUrl,
    this.fallbackWanUrl,
    this.username = '',
    this.trustedCertSha256,
    this.lanSsids = const [],
    this.enableSsidHint = false,
    this.lanProbeTimeoutMs = 300,
    this.routePreference = RoutePreference.auto,
  });

  final String id;
  final String name;
  final String iconEmoji;
  final String lanUrl;
  final String? wanUrl;
  final String? fallbackWanUrl;
  final String username;
  final String? trustedCertSha256;
  final List<String> lanSsids;
  final bool enableSsidHint;
  final int lanProbeTimeoutMs;
  final RoutePreference routePreference;

  bool get hasWanUrl => wanUrl != null && wanUrl!.trim().isNotEmpty;
  bool get hasFallbackWanUrl =>
      fallbackWanUrl != null && fallbackWanUrl!.trim().isNotEmpty;

  String get normalizedLanUrl => normalizeBaseUrl(lanUrl);
  String? get normalizedWanUrl =>
      hasWanUrl ? normalizeBaseUrl(wanUrl!) : null;
  String? get normalizedFallbackWanUrl =>
      hasFallbackWanUrl ? normalizeBaseUrl(fallbackWanUrl!) : null;

  /// Ordered, deduplicated WAN candidate URLs (primary WAN followed by optional
  /// fallback WAN).
  List<String> get wanCandidates {
    final result = <String>[];
    final primary = normalizedWanUrl;
    if (primary != null && primary.isNotEmpty) {
      result.add(primary);
    }
    final fallback = normalizedFallbackWanUrl;
    if (fallback != null && fallback.isNotEmpty && !result.contains(fallback)) {
      result.add(fallback);
    }
    return result;
  }

  bool get hasAnyWanUrl => wanCandidates.isNotEmpty;

  static String normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static bool isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    return (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  ServerProfile copyWith({
    String? id,
    String? name,
    String? iconEmoji,
    String? lanUrl,
    String? wanUrl,
    bool clearWanUrl = false,
    String? fallbackWanUrl,
    bool clearFallbackWanUrl = false,
    String? username,
    String? trustedCertSha256,
    bool clearTrustedCert = false,
    List<String>? lanSsids,
    bool? enableSsidHint,
    int? lanProbeTimeoutMs,
    RoutePreference? routePreference,
  }) {
    return ServerProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      iconEmoji: iconEmoji ?? this.iconEmoji,
      lanUrl: lanUrl ?? this.lanUrl,
      wanUrl: clearWanUrl ? null : (wanUrl ?? this.wanUrl),
      fallbackWanUrl:
          clearFallbackWanUrl ? null : (fallbackWanUrl ?? this.fallbackWanUrl),
      username: username ?? this.username,
      trustedCertSha256: clearTrustedCert
          ? null
          : (trustedCertSha256 ?? this.trustedCertSha256),
      lanSsids: lanSsids ?? this.lanSsids,
      enableSsidHint: enableSsidHint ?? this.enableSsidHint,
      lanProbeTimeoutMs: lanProbeTimeoutMs ?? this.lanProbeTimeoutMs,
      routePreference: routePreference ?? this.routePreference,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'iconEmoji': iconEmoji,
      'lanUrl': lanUrl,
      'wanUrl': wanUrl,
      'fallbackWanUrl': fallbackWanUrl,
      'username': username,
      'trustedCertSha256': trustedCertSha256,
      'lanSsids': lanSsids,
      'enableSsidHint': enableSsidHint,
      'lanProbeTimeoutMs': lanProbeTimeoutMs,
      'routePreference': routePreference.name,
    };
  }

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    final rawSsids = json['lanSsids'];
    final rawEmoji = (json['iconEmoji'] as String?)?.trim();
    return ServerProfile(
      id: json['id'] as String,
      name: json['name'] as String,
      iconEmoji: (rawEmoji != null && rawEmoji.isNotEmpty) ? rawEmoji : '🏠',
      lanUrl: json['lanUrl'] as String,
      wanUrl: json['wanUrl'] as String?,
      fallbackWanUrl: json['fallbackWanUrl'] as String?,
      username: (json['username'] as String?) ?? '',
      trustedCertSha256: json['trustedCertSha256'] as String?,
      lanSsids: rawSsids is List
          ? rawSsids.whereType<String>().toList()
          : const [],
      enableSsidHint: (json['enableSsidHint'] as bool?) ?? false,
      lanProbeTimeoutMs: (json['lanProbeTimeoutMs'] as int?) ?? 300,
      routePreference: RoutePreference.values.firstWhere(
        (pref) => pref.name == json['routePreference'],
        orElse: () => RoutePreference.auto,
      ),
    );
  }
}
