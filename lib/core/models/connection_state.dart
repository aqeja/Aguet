import 'package:flutter/foundation.dart';

import 'server_profile.dart';

enum ActiveRouteMode {
  unconfigured,
  probing,
  lan,
  wan,
  offline,
}

enum AuthStatus {
  idle,
  authenticating,
  authenticated,
  unauthenticated,
  untrustedCert,
  error,
}

@immutable
class TlsCertificateInfo {
  const TlsCertificateInfo({
    required this.host,
    required this.port,
    required this.subject,
    required this.issuer,
    required this.sha256Fingerprint,
    required this.validFrom,
    required this.validUntil,
  });

  final String host;
  final int port;
  final String subject;
  final String issuer;
  final String sha256Fingerprint;
  final DateTime validFrom;
  final DateTime validUntil;
}

@immutable
class ActiveConnectionState {
  const ActiveConnectionState({
    this.profile,
    this.routeMode = ActiveRouteMode.unconfigured,
    this.authStatus = AuthStatus.idle,
    this.activeBaseUrl,
    this.probeLatencyMs,
    this.frigateVersion,
    this.pendingCert,
    this.errorMessage,
    this.matchedSsid,
  });

  final ServerProfile? profile;
  final ActiveRouteMode routeMode;
  final AuthStatus authStatus;
  final String? activeBaseUrl;
  final int? probeLatencyMs;
  final String? frigateVersion;
  final TlsCertificateInfo? pendingCert;
  final String? errorMessage;
  final String? matchedSsid;

  bool get isConnected =>
      (routeMode == ActiveRouteMode.lan || routeMode == ActiveRouteMode.wan) &&
      authStatus == AuthStatus.authenticated &&
      activeBaseUrl != null;

  ActiveConnectionState copyWith({
    ServerProfile? profile,
    bool clearProfile = false,
    ActiveRouteMode? routeMode,
    AuthStatus? authStatus,
    String? activeBaseUrl,
    bool clearBaseUrl = false,
    int? probeLatencyMs,
    bool clearLatency = false,
    String? frigateVersion,
    bool clearVersion = false,
    TlsCertificateInfo? pendingCert,
    bool clearPendingCert = false,
    String? errorMessage,
    bool clearError = false,
    String? matchedSsid,
    bool clearMatchedSsid = false,
  }) {
    return ActiveConnectionState(
      profile: clearProfile ? null : (profile ?? this.profile),
      routeMode: routeMode ?? this.routeMode,
      authStatus: authStatus ?? this.authStatus,
      activeBaseUrl:
          clearBaseUrl ? null : (activeBaseUrl ?? this.activeBaseUrl),
      probeLatencyMs:
          clearLatency ? null : (probeLatencyMs ?? this.probeLatencyMs),
      frigateVersion:
          clearVersion ? null : (frigateVersion ?? this.frigateVersion),
      pendingCert:
          clearPendingCert ? null : (pendingCert ?? this.pendingCert),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      matchedSsid: clearMatchedSsid ? null : (matchedSsid ?? this.matchedSsid),
    );
  }
}
