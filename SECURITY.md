# Security Policy

## Security Model

Aguet is designed as a direct, self-hosted NVR client with strict local-first security boundaries:

- **No Cloud Telemetry or Relay**: Aguet communicates directly with the Frigate server endpoints configured by the user.
- **Trust-On-First-Use (TOFU) TLS Pinning**: When connecting to Frigate's self-signed HTTPS port (`8971`), Aguet displays the server certificate's SHA-256 fingerprint for explicit user confirmation and pins it per server profile instead of disabling TLS verification.
- **Credential Isolation**: Passwords and JWT tokens are stored exclusively via `flutter_secure_storage` (Android Keystore). Credentials in RTSP URLs are redacted in logs and error previews.
- **Signed Releases**: Official GitHub Releases include `SHA256SUMS.txt` and are signed with a consistent release keystore via GitHub Actions.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report security issues privately using **GitHub Security Advisories** (Repository → Security → Advisories → *Report a vulnerability*). Please include:
- A clear description of the vulnerability and potential impact
- Steps to reproduce (with sensitive credentials/hosts redacted)
- Affected Aguet and Frigate versions

We will acknowledge reports as quickly as possible and coordinate a fix before public disclosure.
