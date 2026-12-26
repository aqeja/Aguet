# Contributing to Aguet

Thank you for your interest in contributing to **Aguet**!

## Development Setup

1. Install **Flutter `3.47+`** (Dart `3.13+`), **OpenJDK 17**, and **Android SDK**.
2. Clone the repository and fetch dependencies:
   ```bash
   git clone https://github.com/aqeja/Aguet.git
   cd Aguet
   flutter pub get
   ```
3. Run static analysis and tests before and after making changes:
   ```bash
   flutter analyze
   flutter test
   ```

## Coding & UI Conventions

- **Material 3 Semantic Colors**: Always use `Theme.of(context).colorScheme` roles so both Light/Dark themes and Android 12+ Material You dynamic color work seamlessly.
- **Responsive Design**: Verify layouts on both phone (`<600dp`) and tablet (`≥840dp`) viewports.
- **Localization**: Put all user-facing text in `lib/l10n/app_localizations.dart` in both English and Simplified Chinese.
- **Security**:
  - Never disable TLS verification globally; preserve per-profile TOFU SHA-256 fingerprint validation.
  - Never commit real server domains, public/private IPs, credentials, JWTs, webhook URLs, or Android keystores.
  - Use RFC documentation addresses (`192.168.1.x`, `203.0.113.x`, `example.com`) in tests and examples.

## Pull Request Checklist

- [ ] `flutter analyze` passes with zero warnings.
- [ ] `flutter test` passes (and new behavior/bug fixes include unit or widget tests).
- [ ] All user-facing strings are localized in both EN and ZH.
- [ ] No secrets, personal IPs, or build artifacts are included in the diff.

## License

By contributing to Aguet, you agree that your contributions will be licensed under the **GNU General Public License v3.0 (GPL-3.0)**.
