import 'package:flutter/material.dart';

import '../../../../core/models/connection_state.dart';
import '../../../../l10n/app_localizations.dart';

Future<bool?> showTofuCertificateDialog(
  BuildContext context, {
  required TlsCertificateInfo certificate,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _TofuCertificateDialog(certificate: certificate),
  );
}

class _TofuCertificateDialog extends StatelessWidget {
  const _TofuCertificateDialog({required this.certificate});

  final TlsCertificateInfo certificate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      titlePadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
      icon: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          color: colorScheme.primaryContainer,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.verified_user_rounded,
          size: 36,
          color: colorScheme.onPrimaryContainer,
        ),
      ),
      title: Text(
        l10n.tofuTitle,
        textAlign: TextAlign.center,
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.tofuSubtitle,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _CertMetaRow(
                        label: l10n.tofuHost,
                        value: '${certificate.host}:${certificate.port}',
                      ),
                      const Divider(height: 16),
                      _CertMetaRow(
                        label: l10n.tofuSubject,
                        value: certificate.subject.isEmpty
                            ? '-'
                            : certificate.subject,
                      ),
                      const Divider(height: 16),
                      _CertMetaRow(
                        label: l10n.tofuIssuer,
                        value: certificate.issuer.isEmpty
                            ? '-'
                            : certificate.issuer,
                      ),
                      const Divider(height: 16),
                      _CertMetaRow(
                        label: l10n.tofuValidity,
                        value:
                            '${_formatDate(certificate.validFrom)} → ${_formatDate(certificate.validUntil)}',
                        isLast: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  l10n.tofuFingerprint,
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    certificate.sha256Fingerprint,
                    style: textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.4,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.actionCancel),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(true),
          icon: const Icon(Icons.shield_rounded, size: 18),
          label: Text(l10n.actionTrust),
        ),
      ],
    );
  }

  static String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

class _CertMetaRow extends StatelessWidget {
  const _CertMetaRow({
    required this.label,
    required this.value,
    this.isLast = false,
  });

  final String label;
  final String value;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}
