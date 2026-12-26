import 'dart:ui';

import 'package:flutter/material.dart';

/// Visual styling (icon + theme-aware container/foreground colors) for a
/// Frigate detected object label (`person`, `dog`, `cat`, `car`, `package`, etc.).
@immutable
class EventObjectVisual {
  const EventObjectVisual({
    required this.icon,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final Color background;
  final Color foreground;
}

EventObjectVisual resolveEventObjectVisual(
  String rawLabel,
  Brightness brightness,
) {
  final label = rawLabel.trim().toLowerCase();
  final isDark = brightness == Brightness.dark;

  // People
  if (label == 'person' || label == 'face') {
    return EventObjectVisual(
      icon: Icons.directions_walk_rounded,
      background: isDark ? const Color(0xFF1A3A5C) : const Color(0xFFDCEBFF),
      foreground: isDark ? const Color(0xFF9ECAFF) : const Color(0xFF1454A8),
    );
  }

  // Animals / Pets
  if (label == 'dog' ||
      label == 'cat' ||
      label == 'bird' ||
      label == 'horse' ||
      label == 'bear' ||
      label == 'cow' ||
      label == 'sheep' ||
      label == 'animal') {
    return EventObjectVisual(
      icon: Icons.pets_rounded,
      background: isDark ? const Color(0xFF4F310C) : const Color(0xFFFFEBD2),
      foreground: isDark ? const Color(0xFFFFCA80) : const Color(0xFFA65100),
    );
  }

  // Vehicles
  if (label == 'car' ||
      label == 'truck' ||
      label == 'bus' ||
      label == 'vehicle' ||
      label == 'license_plate') {
    return EventObjectVisual(
      icon: Icons.directions_car_rounded,
      background: isDark ? const Color(0xFF134237) : const Color(0xFFD5F3EA),
      foreground: isDark ? const Color(0xFF7FE0C4) : const Color(0xFF0C684F),
    );
  }

  if (label == 'motorcycle' || label == 'bicycle' || label == 'bike') {
    return EventObjectVisual(
      icon: Icons.two_wheeler_rounded,
      background: isDark ? const Color(0xFF134237) : const Color(0xFFD5F3EA),
      foreground: isDark ? const Color(0xFF7FE0C4) : const Color(0xFF0C684F),
    );
  }

  // Packages / Deliveries
  if (label == 'package' ||
      label == 'amazon' ||
      label == 'fedex' ||
      label == 'ups' ||
      label == 'usps' ||
      label == 'suitcase' ||
      label == 'backpack') {
    return EventObjectVisual(
      icon: Icons.inventory_2_rounded,
      background: isDark ? const Color(0xFF3A235C) : const Color(0xFFEEE1FF),
      foreground: isDark ? const Color(0xFFD7B6FF) : const Color(0xFF6730B7),
    );
  }

  // Fire / Smoke / Hazards
  if (label == 'fire' || label == 'smoke') {
    return EventObjectVisual(
      icon: Icons.local_fire_department_rounded,
      background: isDark ? const Color(0xFF5A1A1A) : const Color(0xFFFFE0DE),
      foreground: isDark ? const Color(0xFFFFB4AB) : const Color(0xFFB71C1C),
    );
  }

  // Default / Other labels
  return EventObjectVisual(
    icon: Icons.sell_outlined,
    background: isDark ? const Color(0xFF2E333B) : const Color(0xFFE9EDF2),
    foreground: isDark ? const Color(0xFFC5CDD8) : const Color(0xFF45505E),
  );
}

/// Translates raw Frigate / COCO object labels (`person`, `dog`, `car`, etc.)
/// into natural localized labels for Chinese (`人物`, `狗`, `汽车`) and
/// title-cased English (`Person`, `Dog`, `Car`), while keeping raw IDs for API
/// queries.
String localizeFrigateLabel(String rawLabel, Locale locale) {
  final key = rawLabel.trim().toLowerCase();
  if (key.isEmpty) return rawLabel;

  final isZh = locale.languageCode.toLowerCase().startsWith('zh');
  if (isZh) {
    const zhMap = <String, String>{
      'person': '人物',
      'face': '人脸',
      'dog': '狗',
      'cat': '猫',
      'bird': '鸟',
      'bear': '熊',
      'horse': '马',
      'cow': '牛',
      'sheep': '羊',
      'animal': '动物',
      'car': '汽车',
      'truck': '卡车',
      'bus': '公交车',
      'motorcycle': '摩托车',
      'bicycle': '自行车',
      'bike': '自行车',
      'vehicle': '车辆',
      'license_plate': '车牌',
      'package': '包裹',
      'amazon': '包裹',
      'fedex': '包裹',
      'ups': '包裹',
      'usps': '包裹',
      'backpack': '背包',
      'suitcase': '行李箱',
      'umbrella': '雨伞',
      'fire': '火情',
      'smoke': '烟雾',
      'motion': '移动',
      'object': '目标',
    };
    return zhMap[key] ?? rawLabel;
  }

  const enMap = <String, String>{
    'person': 'Person',
    'face': 'Face',
    'dog': 'Dog',
    'cat': 'Cat',
    'bird': 'Bird',
    'bear': 'Bear',
    'horse': 'Horse',
    'cow': 'Cow',
    'sheep': 'Sheep',
    'animal': 'Animal',
    'car': 'Car',
    'truck': 'Truck',
    'bus': 'Bus',
    'motorcycle': 'Motorcycle',
    'bicycle': 'Bicycle',
    'bike': 'Bicycle',
    'vehicle': 'Vehicle',
    'license_plate': 'License Plate',
    'package': 'Package',
    'backpack': 'Backpack',
    'suitcase': 'Suitcase',
    'umbrella': 'Umbrella',
    'fire': 'Fire',
    'smoke': 'Smoke',
    'motion': 'Motion',
    'object': 'Object',
  };
  if (enMap.containsKey(key)) return enMap[key]!;
  final cleaned = rawLabel.trim().replaceAll('_', ' ');
  return cleaned[0].toUpperCase() + cleaned.substring(1);
}

/// Compact color-coded icon + label pill for Frigate object categories.
class EventObjectBadge extends StatelessWidget {
  const EventObjectBadge({
    super.key,
    required this.label,
    this.subLabel,
    this.compact = true,
  });

  final String label;
  final String? subLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final visual = resolveEventObjectVisual(
      label,
      Theme.of(context).brightness,
    );
    final localized = localizeFrigateLabel(
      label,
      Localizations.localeOf(context),
    );
    final displayText =
        (subLabel != null && subLabel!.isNotEmpty)
            ? '$localized · $subLabel'
            : localized;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: visual.background,
        borderRadius: BorderRadius.circular(compact ? 7 : 9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            visual.icon,
            size: compact ? 13 : 16,
            color: visual.foreground,
          ),
          const SizedBox(width: 4),
          Text(
            displayText,
            style: (compact
                    ? Theme.of(context).textTheme.labelSmall
                    : Theme.of(context).textTheme.labelLarge)
                ?.copyWith(
              color: visual.foreground,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Minimal frosted-glass duration pill placed in the corner of a video event
/// thumbnail (translucent backdrop blur + pure tabular duration text).
class EventMediaTypeBadge extends StatelessWidget {
  const EventMediaTypeBadge({
    super.key,
    required this.hasClip,
    this.duration,
    required this.videoLabel,
    required this.photoLabel,
  });

  final bool hasClip;
  final Duration? duration;
  final String videoLabel;
  final String photoLabel;

  String _formatClipDuration(Duration d) {
    final total = d.inSeconds.clamp(1, 35999);
    final mins = total ~/ 60;
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    if (!hasClip) return const SizedBox.shrink();
    final label = (duration != null && duration!.inSeconds > 0)
        ? _formatClipDuration(duration!)
        : videoLabel;

    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
          color: Colors.black.withValues(alpha: 0.44),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.1,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
