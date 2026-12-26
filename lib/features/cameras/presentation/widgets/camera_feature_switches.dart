import 'package:flutter/material.dart';

import '../../../../core/models/frigate_models.dart';
import '../../../../l10n/app_localizations.dart';

/// Shared native Material 3 switch list for toggling Frigate camera runtime
/// features (Motion, AI Detection, Recordings, Snapshots) consistently across
/// Camera Management, System Pulse, and Live quick controls.
class CameraFeatureSwitchList extends StatelessWidget {
  const CameraFeatureSwitchList({
    super.key,
    required this.camera,
    required this.onToggle,
    this.showMotion = true,
    this.showDescriptions = true,
    this.compact = false,
    this.enabled = true,
  });

  final FrigateCameraSummary camera;
  final void Function(FrigateCameraFeature feature, bool enabled) onToggle;
  final bool showMotion;
  final bool showDescriptions;
  final bool compact;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Ordered logically along Frigate's pipeline:
    // Motion (trigger) -> AI Detection -> Video Recording -> Still Snapshots
    final items = [
      if (showMotion)
        (
          icon: Icons.motion_photos_on_outlined,
          label: l10n.toggleMotion,
          desc: l10n.toggleMotionDesc,
          feature: FrigateCameraFeature.motion,
          value: camera.motionEnabled,
        ),
      (
        icon: Icons.person_search_rounded,
        label: l10n.toggleDetect,
        desc: l10n.toggleDetectDesc,
        feature: FrigateCameraFeature.detect,
        value: camera.detectEnabled,
      ),
      (
        icon: Icons.fiber_manual_record_rounded,
        label: l10n.toggleRecord,
        desc: l10n.toggleRecordDesc,
        feature: FrigateCameraFeature.recordings,
        value: camera.recordEnabled,
      ),
      (
        icon: Icons.photo_camera_outlined,
        label: l10n.toggleSnapshots,
        desc: l10n.toggleSnapshotsDesc,
        feature: FrigateCameraFeature.snapshots,
        value: camera.snapshotsEnabled,
      ),
    ];

    final colorScheme = Theme.of(context).colorScheme;

    final list = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < items.length; i++) ...[
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: enabled
                ? () => onToggle(items[i].feature, !items[i].value)
                : null,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 2 : 4,
                vertical: showDescriptions ? 8 : (compact ? 4 : 6),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(
                    items[i].icon,
                    size: 19,
                    color: enabled && items[i].value
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          items[i].label,
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                        ),
                        if (showDescriptions) ...[
                          const SizedBox(height: 1),
                          Text(
                            items[i].desc,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  height: 1.25,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    value: items[i].value,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged:
                        enabled ? (v) => onToggle(items[i].feature, v) : null,
                  ),
                ],
              ),
            ),
          ),
          if (i < items.length - 1)
            Divider(
              height: 1,
              thickness: 0.6,
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
        ],
      ],
    );

    if (enabled) return list;
    return Opacity(opacity: 0.52, child: list);
  }
}
