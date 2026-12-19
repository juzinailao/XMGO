import 'package:flutter/widgets.dart';

/// Classify the current window, so a narrow split view has the compact UI.
/// Checking both dimensions keeps landscape phones on their existing layout.
class WindowLayout {
  const WindowLayout(this.size);

  factory WindowLayout.of(BuildContext context) =>
      WindowLayout(MediaQuery.sizeOf(context));

  final Size size;

  bool get tablet => size.shortestSide >= 600;
  bool get sideNavigation => tablet && size.width >= 960;
  double get homeWidth => tablet ? 1240 : 980;
}
