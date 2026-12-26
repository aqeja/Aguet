import 'package:flutter/material.dart';

/// Displays Aguet's native brand icon as a clean, borderless circle with
/// optical zoom so the glowing dot-matrix emblem fills the circular badge
/// gracefully without thick black margins or square borders.
class AguetBrandIcon extends StatelessWidget {
  const AguetBrandIcon({
    super.key,
    this.size = 32,
  });

  static const String assetPath = 'assets/icons/aguet_app_icon.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: size,
      height: size,
      child: ClipOval(
        child: ColoredBox(
          color: const Color(0xFF0B0C0E),
          child: Transform.scale(
            scale: 1.52,
            child: Image.asset(
              assetPath,
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
              errorBuilder: (_, _, _) => Icon(
                Icons.radar_rounded,
                size: size * 0.56,
                color: colorScheme.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
