import 'dart:io';

import '../models/connection_state.dart';
import 'tls_tofu.dart';

/// Creates a dart:io [HttpClient] configured with Trust-On-First-Use (TOFU)
/// validation pinned to [trustedSha256] (if already approved by the user).
HttpClient createTofuHttpClient({
  String? trustedSha256,
  PendingCertificateCapture? capture,
  Duration? connectionTimeout,
}) {
  final client = HttpClient();
  if (connectionTimeout != null) {
    client.connectionTimeout = connectionTimeout;
  }

  client.badCertificateCallback = (X509Certificate cert, String host, int port) {
    final fingerprint = formatSha256Fingerprint(cert.der);
    if (fingerprintsMatch(trustedSha256, fingerprint)) {
      return true;
    }

    capture?.certificate = TlsCertificateInfo(
      host: host,
      port: port,
      subject: cert.subject,
      issuer: cert.issuer,
      sha256Fingerprint: fingerprint,
      validFrom: cert.startValidity,
      validUntil: cert.endValidity,
    );
    return false;
  };

  return client;
}
