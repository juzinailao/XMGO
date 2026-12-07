import 'dart:math' as math;

import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../glass_theme.dart";
import "glass_surface.dart";

/// Keeps short player tasks over the current page on both phones and desktops.
Future<T?> showLocalPanel<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  double width = 480,
  double height = 680,
  bool showHeader = true,
}) {
  AppLog.instance.trace("lib/common/widgets/local_panel.dart::showLocalPanel");
  final glass = GlassColorTokens(Theme.of(context).colorScheme);
  final animationStyle = GlassAnimation.panel(context);

  Widget frame(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/local_panel.dart::showLocalPanel.frame",
    );
    return XmGlassSurface(
      level: GlassLevel.overlay,
      radius: GlassRadius.panel,
      child: Column(
        children: [
          if (showHeader) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '收起$title',
                    onPressed: () {
                      AppLog.instance.trace(
                        "lib/common/widgets/local_panel.dart::showLocalPanel.frame.closure#1",
                      );
                      Navigator.of(context).maybePop();
                    },
                    icon: Icon(
                      MediaQuery.sizeOf(context).width >= 700
                          ? Icons.close_rounded
                          : Icons.keyboard_arrow_down_rounded,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
          ],
          Expanded(child: builder(context)),
        ],
      ),
    );
  }

  if (MediaQuery.sizeOf(context).width >= 700) {
    return showDialog<T>(
      context: context,
      barrierColor: glass.scrim,
      animationStyle: animationStyle,
      builder: (context) {
        AppLog.instance.trace(
          "lib/common/widgets/local_panel.dart::showLocalPanel.closure#1",
        );
        return Dialog(
          alignment: Alignment.centerRight,
          insetPadding: const EdgeInsets.fromLTRB(24, 64, 20, 24),
          backgroundColor: Colors.transparent,
          elevation: 0,
          shape: const RoundedRectangleBorder(),
          clipBehavior: Clip.none,
          constraints: BoxConstraints(maxWidth: width),
          child: SizedBox(width: width, height: height, child: frame(context)),
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: glass.scrim,
    elevation: 0,
    shape: const RoundedRectangleBorder(),
    clipBehavior: Clip.none,
    sheetAnimationStyle: animationStyle,
    // Drag dismissal calls pop directly and bypasses forms' saving PopScopes.
    enableDrag: false,
    useSafeArea: true,
    builder: (context) {
      AppLog.instance.trace(
        "lib/common/widgets/local_panel.dart::showLocalPanel.closure#2",
      );
      return Padding(
        padding: EdgeInsets.only(
          left: 8,
          right: 8,
          bottom:
              MediaQuery.viewInsetsOf(context).bottom +
              MediaQuery.viewPaddingOf(context).bottom,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            AppLog.instance.trace(
              "lib/common/widgets/local_panel.dart::showLocalPanel.closure#2.closure#1",
            );
            return SizedBox(
              height: math.min(height, constraints.maxHeight * 0.9),
              child: frame(context),
            );
          },
        ),
      );
    },
  );
}
