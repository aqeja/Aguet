import 'package:crypto/crypto.dart';

import '../models/connection_state.dart';

/// Raised when an HTTPS endpoint presents an untrusted certificate whose
/// SHA-256 fingerprint has not been approved by the user yet (TOFU).
class UntrustedCertificateException implements Exception {
  const UntrustedCertificateException(this.certificate);

  final TlsCertificateInfo certificate;

  @override
  String toString() =>
      'UntrustedCertificateException(${certificate.host}:${certificate.port}, '
      'sha256=${certificate.sha256Fingerprint})';
}

/// Holds the most recently rejected TLS certificate for a single HTTP client.
class PendingCertificateCapture {
  TlsCertificateInfo? certificate;

  void clear() {
    certificate = null;
  }
}

/// Computes colon-separated uppercase SHA-256 fingerprint from DER bytes.
String formatSha256Fingerprint(List<int> derBytes) {
  final digest = sha256.convert(derBytes).bytes;
  return digest
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(':');
}

String normalizeFingerprint(String fingerprint) {
  return fingerprint.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
}

bool fingerprintsMatch(String? expected, String actual) {
  if (expected == null || expected.trim().isEmpty) return false;
  return normalizeFingerprint(expected) == normalizeFingerprint(actual);
}
