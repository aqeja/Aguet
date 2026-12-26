import 'package:flutter/material.dart';

/// Material 3 canonical window width classes for phone & tablet layouts.
enum WindowSizeClass {
  /// Phones in portrait (`width < 600dp`).
  compact,

  /// Large phones in landscape / small tablets (`600dp <= width < 840dp`).
  medium,

  /// Tablets & foldables unfolded (`width >= 840dp`).
  expanded,
}

extension WindowSizeClassContext on BuildContext {
  double get screenWidth => MediaQuery.sizeOf(this).width;

  WindowSizeClass get windowSizeClass {
    final width = screenWidth;
    if (width >= 840) return WindowSizeClass.expanded;
    if (width >= 600) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  bool get isCompact => windowSizeClass == WindowSizeClass.compact;
  bool get isMedium => windowSizeClass == WindowSizeClass.medium;
  bool get isExpanded => windowSizeClass == WindowSizeClass.expanded;

  /// Suggested column count for multi-camera live grids based on available
  /// content width (accounting for side navigation rails on tablets).
  static int liveGridColumnsForWidth(double availableWidth) {
    if (availableWidth >= 1100) return 4;
    if (availableWidth >= 820) return 3;
    if (availableWidth >= 520) return 2;
    return 1;
  }

  /// Suggested column count for multi-camera live grids using full viewport.
  int get liveGridColumns => liveGridColumnsForWidth(screenWidth);
}

/// Renders [primary] and [secondary] side-by-side on expanded tablet screens,
/// and only [primary] on compact/medium viewports.
class AdaptiveTwoPane extends StatelessWidget {
  const AdaptiveTwoPane({
    super.key,
    required this.primary,
    required this.secondary,
    this.primaryFlex = 5,
    this.secondaryFlex = 7,
    this.spacing = 16,
  });

  final Widget primary;
  final Widget secondary;
  final int primaryFlex;
  final int secondaryFlex;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (!context.isExpanded) {
      return primary;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: primaryFlex, child: primary),
        SizedBox(width: spacing),
        Expanded(flex: secondaryFlex, child: secondary),
      ],
    );
  }
}
