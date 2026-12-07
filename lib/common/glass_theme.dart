import 'package:flutter/material.dart';

enum GlassLevel { floating, overlay, control }

abstract final class GlassRadius {
  static const navigation = 30.0;
  static const toolbar = 24.0;
  static const panel = 24.0;
  static const control = 18.0;
}

abstract final class GlassSpacing {
  static const horizontalGutter = 20.0;
  static const dockGap = 7.0;
}

abstract final class GlassAnimation {
  static Duration standard(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 160);

  static AnimationStyle panel(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 180),
          reverseDuration: Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
}

class GlassColorTokens {
  const GlassColorTokens(this.scheme);

  final ColorScheme scheme;
  bool get dark => scheme.brightness == Brightness.dark;

  Color get highlight => Colors.white.withValues(alpha: dark ? .19 : .85);
  Color get edge => (dark ? Colors.white : scheme.outlineVariant).withValues(
    alpha: dark ? .14 : .78,
  );
  Color get shadow => scheme.shadow.withValues(alpha: dark ? .30 : .11);
  Color get scrim => scheme.scrim.withValues(alpha: dark ? .30 : .16);
  Color get drawerFill =>
      (dark ? scheme.surfaceContainer : Colors.white).withValues(alpha: .78);
  Color get inactive => scheme.onSurfaceVariant;

  Color top(GlassLevel level) => switch (level) {
    GlassLevel.floating =>
      dark
          ? scheme.surfaceContainerHigh.withValues(alpha: .76)
          : Colors.white.withValues(alpha: .78),
    GlassLevel.overlay => scheme.surfaceBright.withValues(alpha: .94),
    GlassLevel.control => scheme.surfaceBright.withValues(
      alpha: dark ? .45 : .72,
    ),
  };

  Color bottom(GlassLevel level) => switch (level) {
    GlassLevel.floating => scheme.surfaceContainer.withValues(alpha: .78),
    GlassLevel.overlay => scheme.surfaceContainer.withValues(alpha: .93),
    GlassLevel.control => scheme.surfaceContainerHigh.withValues(alpha: .82),
  };

  Color get overlayFill => Color.alphaBlend(
    scheme.surfaceBright.withValues(alpha: .42),
    scheme.surfaceContainerLow,
  ).withValues(alpha: dark ? .95 : .96);

  Color filterFill({required bool selected}) => selected
      ? scheme.primaryContainer
      : Color.alphaBlend(top(GlassLevel.control), bottom(GlassLevel.control));
}
