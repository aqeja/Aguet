import 'package:flutter/material.dart';

import '../../features/events/presentation/widgets/event_object_badge.dart';

/// Two-row Material 3 slider control:
/// Row 1 places the full-width label on the left and the tabular value flush
/// right; Row 2 renders a zero-horizontal-padding [Slider] aligned flush with
/// both ends so copy never wraps awkwardly and there is no excess dead gap.
class LabeledSliderField extends StatelessWidget {
  const LabeledSliderField({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    this.suffix = '',
    this.divisions,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final String suffix;
  final int? divisions;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final valueText = suffix.isEmpty ? '$value' : '$value $suffix';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                valueText,
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              padding: EdgeInsets.zero,
              value: value.clamp(min, max).toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: divisions ?? (max - min).clamp(1, 100),
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
        ],
      ),
    );
  }
}

/// Strictly aligned 2-column Material 3 multi-select checkbox grid for Frigate
/// object labels (`person`, `car`, `dog`, etc.). Uses native [Checkbox]
/// controls with clean borderless icons instead of tap-to-highlight chips.
class ObjectLabelCheckboxGrid extends StatelessWidget {
  const ObjectLabelCheckboxGrid({
    super.key,
    required this.title,
    required this.labels,
    required this.selectedLabels,
    required this.onToggle,
  });

  final String title;
  final List<String> labels;
  final Set<String> selectedLabels;
  final void Function(String label, bool selected) onToggle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final selectedCount = labels.where(selectedLabels.contains).length;

    final rowCount = (labels.length + 1) ~/ 2;
    final borderColor = colorScheme.outlineVariant.withValues(alpha: 0.65);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '$selectedCount/${labels.length}',
              style: textTheme.labelMedium?.copyWith(
                color: selectedCount > 0
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int r = 0; r < rowCount; r++) ...[
                if (r > 0) Divider(height: 1, thickness: 1, color: borderColor),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CheckboxGridCell(
                          label: labels[r * 2],
                          locale: locale,
                          selected: selectedLabels.contains(labels[r * 2]),
                          onToggle: onToggle,
                        ),
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: borderColor,
                      ),
                      Expanded(
                        child: (r * 2 + 1) < labels.length
                            ? _CheckboxGridCell(
                                label: labels[r * 2 + 1],
                                locale: locale,
                                selected: selectedLabels
                                    .contains(labels[r * 2 + 1]),
                                onToggle: onToggle,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CheckboxGridCell extends StatelessWidget {
  const _CheckboxGridCell({
    required this.label,
    required this.locale,
    required this.selected,
    required this.onToggle,
  });

  final String label;
  final Locale locale;
  final bool selected;
  final void Function(String label, bool selected) onToggle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final visual = resolveEventObjectVisual(label, Theme.of(context).brightness);

    return InkWell(
      onTap: () => onToggle(label, !selected),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Checkbox(
              value: selected,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: (v) => onToggle(label, v ?? false),
            ),
            const SizedBox(width: 6),
            Icon(
              visual.icon,
              size: 16,
              color: selected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                localizeFrigateLabel(label, locale),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? colorScheme.onSurface
                          : colorScheme.onSurfaceVariant,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
