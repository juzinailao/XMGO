import 'package:flutter/material.dart';

import '../glass_theme.dart';
import 'glass_surface.dart';

Future<T?> showXmGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) => showDialog<T>(
  context: context,
  builder: builder,
  barrierDismissible: barrierDismissible,
  barrierLabel: barrierLabel,
  useRootNavigator: useRootNavigator,
  routeSettings: routeSettings,
  barrierColor: GlassColorTokens(Theme.of(context).colorScheme).scrim,
  animationStyle: GlassAnimation.panel(context),
);

class XmGlassDialog extends Dialog {
  const XmGlassDialog({super.key, super.child, super.insetPadding});

  @override
  Widget build(BuildContext context) => _glassDialog(this);
}

class XmGlassAlertDialog extends AlertDialog {
  const XmGlassAlertDialog({
    super.key,
    super.title,
    super.content,
    super.actions,
    super.scrollable,
    super.insetPadding,
    super.contentPadding,
  });

  @override
  Widget build(BuildContext context) =>
      _glassDialog(super.build(context) as Dialog);
}

class XmGlassChoiceDialog extends SimpleDialog {
  const XmGlassChoiceDialog({super.key, super.title, super.children});

  @override
  Widget build(BuildContext context) =>
      _glassDialog(super.build(context) as Dialog);
}

// Keep Flutter's dialog insets, focus, semantics and scrollable content layout.
Dialog _glassDialog(Dialog layout) => Dialog(
  backgroundColor: Colors.transparent,
  elevation: 0,
  clipBehavior: Clip.none,
  shape: const RoundedRectangleBorder(),
  insetPadding: layout.insetPadding,
  insetAnimationDuration: layout.insetAnimationDuration,
  insetAnimationCurve: layout.insetAnimationCurve,
  alignment: layout.alignment,
  constraints: layout.constraints,
  semanticsRole: layout.semanticsRole,
  child: XmGlassSurface(
    level: GlassLevel.overlay,
    radius: GlassRadius.panel,
    child: layout.child ?? const SizedBox.shrink(),
  ),
);
