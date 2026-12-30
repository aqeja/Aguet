import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';

import '../models/connection_state.dart';
import '../models/server_profile.dart';
import 'http_prober.dart';

enum NetworkTransportKind {
  wifiOrLan,
  cellularOnly,
  offline,
  unknown,
}

abstract class NetworkTransportReader {
  Future<NetworkTransportKind> readTransport();
}

class FixedNetworkTransportReader implements NetworkTransportReader {
  const FixedNetworkTransportReader(this.kind);
  final NetworkTransportKind kind;

  @override
  Future<NetworkTransportKind> readTransport() async => kind;
}

class PlatformNetworkTransportReader implements NetworkTransportReader {
  PlatformNetworkTransportReader([Connectivity? connectivity])
      : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  @override
  Future<NetworkTransportKind> readTransport() async {
    try {
      final results = await _connectivity
          .checkConnectivity()
          .timeout(const Duration(milliseconds: 200));
      if (results.isEmpty ||
          (results.length == 1 && results.first == ConnectivityResult.none)) {
        return NetworkTransportKind.offline;
      }
      final hasLocalCapable = results.any(
        (r) =>
            r == ConnectivityResult.wifi ||
            r == ConnectivityResult.ethernet ||
            r == ConnectivityResult.vpn,
      );
      if (hasLocalCapable) {
        return NetworkTransportKind.wifiOrLan;
      }
      if (results.contains(ConnectivityResult.mobile)) {
        return NetworkTransportKind.cellularOnly;
      }
      return NetworkTransportKind.unknown;
    } catch (_) {
      return NetworkTransportKind.unknown;
    }
  }
}

@immutable
class ProbeOutcome {
  const ProbeOutcome({
    required this.reachable,
    this.statusCode,
    this.latencyMs,
    this.resolvedBaseUrl,
    this.untrustedCert,
    this.error,
  });

  final bool reachable;
  final int? statusCode;
  final int? latencyMs;

  /// Final normalized base URL after following any HTTP 3xx dynamic redirect
  /// during probing. When `null`, the probed input `baseUrl` was used directly.
  final String? resolvedBaseUrl;
  final TlsCertificateInfo? untrustedCert;
  final String? error;
}

@immutable
class RouteResolution {
  const RouteResolution({
    required this.mode,
    this.baseUrl,
    this.latencyMs,
    this.untrustedCert,
    this.matchedSsid,
    this.errorMessage,
  });

  final ActiveRouteMode mode;
  final String? baseUrl;
  final int? latencyMs;
  final TlsCertificateInfo? untrustedCert;
  final String? matchedSsid;
  final String? errorMessage;
}

abstract class EndpointProber {
  Future<ProbeOutcome> probe({
    required String baseUrl,
    required Duration timeout,
    String? trustedSha256,
  });
}

abstract class WifiSsidReader {
  Future<String?> readCurrentSsid();
}

class PlatformWifiSsidReader implements WifiSsidReader {
  PlatformWifiSsidReader([NetworkInfo? networkInfo])
      : _networkInfo = networkInfo ?? NetworkInfo();

  final NetworkInfo _networkInfo;

  @override
  Future<String?> readCurrentSsid() async {
    try {
      final raw = await _networkInfo.getWifiName();
      if (raw == null || raw.isEmpty) return null;
      final cleaned = raw.replaceAll('"', '').trim();
      if (cleaned.isEmpty || cleaned == '<unknown ssid>') return null;
      return cleaned;
    } catch (_) {
      return null;
    }
  }
}

/// Resolves whether to connect over LAN or WAN for a [ServerProfile].
///
/// Strategy:
/// - Default: Zero-location-permission fast LAN probe (default 300ms).
/// - Optional: If `enableSsidHint` is enabled and current Wi-Fi matches
///   `lanSsids`, give LAN a slightly gentler probe window before falling back.
/// - Always surfaces untrusted TLS certificates immediately so the user can
///   complete TOFU verification rather than silently misrouting.
class LanWanRouter {
  LanWanRouter({
    EndpointProber? prober,
    WifiSsidReader? ssidReader,
    NetworkTransportReader? transportReader,
  })  : _prober = prober ?? const HttpEndpointProber(),
        _ssidReader = ssidReader ?? PlatformWifiSsidReader(),
        _transportReader = transportReader ?? PlatformNetworkTransportReader();

  final EndpointProber _prober;
  final WifiSsidReader _ssidReader;
  final NetworkTransportReader _transportReader;

  Future<RouteResolution> resolve(ServerProfile profile) async {
    final lanUrl = profile.normalizedLanUrl;
    final wanCandidates = profile.wanCandidates;

    if (profile.routePreference == RoutePreference.forceWan) {
      if (wanCandidates.isEmpty) {
        return const RouteResolution(
          mode: ActiveRouteMode.offline,
          errorMessage: 'WAN URL is not configured.',
        );
      }
      return _probeWanCandidates(
        wanCandidates,
        trustedSha256: profile.trustedCertSha256,
      );
    }

    if (profile.routePreference == RoutePreference.forceLan) {
      final timeoutMs =
          profile.lanProbeTimeoutMs < 4000 ? 4000 : profile.lanProbeTimeoutMs;
      return _probeSingle(
        mode: ActiveRouteMode.lan,
        url: lanUrl,
        timeout: Duration(milliseconds: timeoutMs.clamp(4000, 10000)),
        trustedSha256: profile.trustedCertSha256,
      );
    }

    // Auto routing:
    // Use aggressive 300ms LAN probing ONLY when there is a WAN fallback AND
    // the LAN URL is actually a private/local address. When no WAN URL exists
    // (or the user entered a public IP/domain in the LAN field), allow a full
    // 5000ms TLS/HTTP handshake window instead of timing out prematurely at 300ms.
    String? matchedSsid;
    final hasWanFallback = wanCandidates.isNotEmpty;
    final lanIsPrivate = isPrivateLanUrl(lanUrl);

    // Fast-path on pure cellular (4G/5G without Wi-Fi/Ethernet/VPN): skip
    // unreachable RFC1918 LAN timeout probing and connect directly over WAN.
    if (hasWanFallback && lanIsPrivate) {
      final transport = await _transportReader.readTransport();
      if (transport == NetworkTransportKind.cellularOnly) {
        return _probeWanCandidates(
          wanCandidates,
          trustedSha256: profile.trustedCertSha256,
        );
      }
    }

    var lanTimeoutMs = (!hasWanFallback || !lanIsPrivate)
        ? 5000
        : profile.lanProbeTimeoutMs.clamp(150, 2000);

    if (hasWanFallback &&
        lanIsPrivate &&
        profile.enableSsidHint &&
        profile.lanSsids.isNotEmpty) {
      final currentSsid = await _ssidReader.readCurrentSsid();
      if (currentSsid != null) {
        final normalizedCurrent = currentSsid.toLowerCase();
        final isMatch = profile.lanSsids.any(
          (ssid) => ssid.trim().toLowerCase() == normalizedCurrent,
        );
        if (isMatch) {
          matchedSsid = currentSsid;
          lanTimeoutMs = lanTimeoutMs < 800 ? 800 : lanTimeoutMs;
        }
      }
    }

    final lanOutcome = await _prober.probe(
      baseUrl: lanUrl,
      timeout: Duration(milliseconds: lanTimeoutMs),
      trustedSha256: profile.trustedCertSha256,
    );
    final effectiveLanUrl = lanOutcome.resolvedBaseUrl ?? lanUrl;

    if (lanOutcome.untrustedCert != null) {
      return RouteResolution(
        mode: lanIsPrivate ? ActiveRouteMode.lan : ActiveRouteMode.wan,
        baseUrl: effectiveLanUrl,
        latencyMs: lanOutcome.latencyMs,
        untrustedCert: lanOutcome.untrustedCert,
        matchedSsid: matchedSsid,
        errorMessage: lanOutcome.error,
      );
    }

    if (lanOutcome.reachable) {
      return RouteResolution(
        mode: lanIsPrivate ? ActiveRouteMode.lan : ActiveRouteMode.wan,
        baseUrl: effectiveLanUrl,
        latencyMs: lanOutcome.latencyMs,
        matchedSsid: matchedSsid,
      );
    }

    if (hasWanFallback) {
      return _probeWanCandidates(
        wanCandidates,
        trustedSha256: profile.trustedCertSha256,
      );
    }

    return RouteResolution(
      mode: ActiveRouteMode.offline,
      latencyMs: lanOutcome.latencyMs,
      errorMessage: lanOutcome.error ?? 'Unable to reach LAN server',
    );
  }

  /// Probes WAN endpoints in priority order (primary WAN, then optional
  /// fallback WAN). Uses a tighter 3.5s budget when another fallback remains
  /// so failover stays responsive.
  Future<RouteResolution> _probeWanCandidates(
    List<String> candidates, {
    required String? trustedSha256,
  }) async {
    RouteResolution? lastFailure;
    for (var i = 0; i < candidates.length; i++) {
      final hasMore = i < candidates.length - 1;
      final timeout = hasMore
          ? const Duration(milliseconds: 3500)
          : const Duration(milliseconds: 6000);
      final res = await _probeSingle(
        mode: ActiveRouteMode.wan,
        url: candidates[i],
        timeout: timeout,
        trustedSha256: trustedSha256,
      );
      if (res.untrustedCert != null || res.mode != ActiveRouteMode.offline) {
        return res;
      }
      lastFailure = res;
    }
    return lastFailure ??
        const RouteResolution(
          mode: ActiveRouteMode.offline,
          errorMessage: 'Server unreachable',
        );
  }

  Future<RouteResolution> _probeSingle({
    required ActiveRouteMode mode,
    required String url,
    required Duration timeout,
    String? trustedSha256,
  }) async {
    final outcome = await _prober.probe(
      baseUrl: url,
      timeout: timeout,
      trustedSha256: trustedSha256,
    );
    final effectiveUrl = outcome.resolvedBaseUrl ?? url;

    if (outcome.untrustedCert != null) {
      return RouteResolution(
        mode: mode,
        baseUrl: effectiveUrl,
        latencyMs: outcome.latencyMs,
        untrustedCert: outcome.untrustedCert,
        errorMessage: outcome.error,
      );
    }

    if (outcome.reachable) {
      return RouteResolution(
        mode: mode,
        baseUrl: effectiveUrl,
        latencyMs: outcome.latencyMs,
      );
    }

    return RouteResolution(
      mode: ActiveRouteMode.offline,
      latencyMs: outcome.latencyMs,
      errorMessage: outcome.error ?? 'Server unreachable',
    );
  }
}

/// Returns `true` for standard HTTP redirect status codes that carry a
/// `Location` header for dynamic endpoint resolution.
bool isHttpRedirectStatus(int statusCode) =>
    statusCode == 301 ||
    statusCode == 302 ||
    statusCode == 303 ||
    statusCode == 307 ||
    statusCode == 308;

/// Returns `true` when a probe to `<baseUrl>/api/version` received a valid
/// Frigate response (2xx OK or 401/403 Auth Required on authenticated HTTPS).
/// Gateway errors (502/503/504) and 404 Not Found are treated as unreachable so
/// failover to a fallback WAN endpoint triggers cleanly.
bool isReachableFrigateProbeStatus(int statusCode) =>
    (statusCode >= 200 && statusCode < 300) ||
    statusCode == 401 ||
    statusCode == 403;

/// Returns `true` if [host] points to local loopback / unspecified interfaces.
bool isLoopbackHost(String host) {
  final h = host.trim().toLowerCase();
  if (h.isEmpty) return true;
  if (h == 'localhost' ||
      h == '0.0.0.0' ||
      h == '::1' ||
      h == '::' ||
      h.endsWith('.localhost')) {
    return true;
  }
  final ipv4 = h.split('.');
  if (ipv4.length == 4 && int.tryParse(ipv4[0]) == 127) {
    return true;
  }
  return false;
}

/// Resolves an HTTP 3xx `Location` header returned while probing
/// `<baseUrl>/api/version` into a clean target Frigate `baseUrl`.
///
/// Security guards:
/// - Only allows `http` and `https` schemes with a non-empty host.
/// - Blocks silent `https` -> `http` protocol downgrades (while permitting
///   `http` redirect portals to upgrade to `https` direct endpoints).
/// - Blocks redirects targeting local loopback (`127.0.0.1` / `localhost`).
String? resolveRedirectTargetBaseUrl({
  required Uri requestUri,
  required String locationHeader,
  bool allowLoopbackRedirect = false,
}) {
  final raw = locationHeader.trim();
  if (raw.isEmpty) return null;

  final Uri target;
  try {
    target = requestUri.resolve(raw);
  } catch (_) {
    return null;
  }

  final scheme = target.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') || target.host.isEmpty) {
    return null;
  }
  if (requestUri.scheme.toLowerCase() == 'https' && scheme != 'https') {
    return null;
  }
  if (!allowLoopbackRedirect && isLoopbackHost(target.host)) {
    return null;
  }

  var path = target.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (path.endsWith('/api/version')) {
    path = path.substring(0, path.length - '/api/version'.length);
  }
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }

  final isDefaultPort = !target.hasPort ||
      (scheme == 'https' && target.port == 443) ||
      (scheme == 'http' && target.port == 80);

  final normalized = Uri(
    scheme: scheme,
    host: target.host,
    port: isDefaultPort ? null : target.port,
    path: path,
  );
  return ServerProfile.normalizeBaseUrl(normalized.toString());
}

/// Returns `true` if [baseUrl] points to a private/local LAN host (RFC1918,
/// loopback, Tailscale/CGNAT, IPv6 ULA/link-local, or `.local`/`.lan` mDNS).
bool isPrivateLanUrl(String baseUrl) {
  final host = Uri.tryParse(ServerProfile.normalizeBaseUrl(baseUrl))
      ?.host
      .toLowerCase();
  if (host == null || host.isEmpty) return true;
  if (host == 'localhost' ||
      host.endsWith('.local') ||
      host.endsWith('.lan') ||
      host.endsWith('.home') ||
      host.endsWith('.internal')) {
    return true;
  }

  final ipv4 = host.split('.');
  if (ipv4.length == 4) {
    final a = int.tryParse(ipv4[0]);
    final b = int.tryParse(ipv4[1]);
    final c = int.tryParse(ipv4[2]);
    final d = int.tryParse(ipv4[3]);
    if (a != null && b != null && c != null && d != null) {
      if (a == 10 || a == 127) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 100 && b >= 64 && b <= 127) return true;
      if (a == 169 && b == 254) return true;
      return false;
    }
  }

  if (host.contains(':')) {
    return host == '::1' ||
        host.startsWith('fe80:') ||
        host.startsWith('fc') ||
        host.startsWith('fd');
  }

  return false;
}
