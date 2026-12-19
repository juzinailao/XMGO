import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../glass_theme.dart';
import 'glass_surface.dart';

class AppHeader extends StatelessWidget implements PreferredSizeWidget {
  const AppHeader({
    required this.title,
    this.leading,
    this.actions,
    this.actionsPadding = const EdgeInsetsDirectional.only(end: 10),
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.toolbarHeight = kToolbarHeight,
    super.key,
  });

  final Widget title;
  final Widget? leading;
  final List<Widget>? actions;
  final EdgeInsetsGeometry actionsPadding;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final route = ModalRoute.of(context);
    final back =
        automaticallyImplyLeading &&
        (route?.impliesAppBarDismissal ?? false) &&
        !(Scaffold.maybeOf(context)?.hasDrawer ?? false);
    return AppBar(
      title: title,
      backgroundColor: Colors.transparent,
      systemOverlayStyle: theme.brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      actionsPadding: actionsPadding,
      flexibleSpace: const SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 3, 8, 3),
          child: XmGlassSurface(
            radius: GlassRadius.toolbar,
            child: SizedBox.expand(),
          ),
        ),
      ),
      leading:
          leading ??
          (back
              ? Padding(
                  padding: const EdgeInsetsDirectional.only(start: 7),
                  child: Center(
                    child: IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .backButtonTooltip,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const BackButtonIcon(),
                    ),
                  ),
                )
              : null),
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: centerTitle,
      toolbarHeight: toolbarHeight,
    );
  }
}

class PageHeading extends StatelessWidget {
  const PageHeading(
    this.title, {
    this.leading,
    this.trailing,
    this.section = false,
    super.key,
  });

  final String title;
  final Widget? leading, trailing;
  final bool section;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: (section ? typography.headlineSmall : typography.headlineMedium)
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    return leading == null && trailing == null
        ? heading
        : Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 8)],
              Expanded(child: heading),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          );
  }
}

/// Lets scrollable content pass behind [AppHeader] while its first item starts
/// below the bar. Fixed toolbars can keep using the ordinary scaffold layout.
class XmGlassPageBody extends StatelessWidget {
  const XmGlassPageBody({required this.child, super.key});

  final Widget child;

  static EdgeInsets scrollPadding(BuildContext context, EdgeInsets base) {
    final top =
        context.dependOnInheritedWidgetOfExactType<_GlassPageInset>()?.top ?? 0;
    return base.copyWith(top: base.top + top);
  }

  @override
  Widget build(BuildContext context) => _GlassPageInset(
    top: MediaQuery.paddingOf(context).top,
    child: SafeArea(top: false, child: child),
  );
}

class _GlassPageInset extends InheritedWidget {
  const _GlassPageInset({required this.top, required super.child});

  final double top;

  @override
  bool updateShouldNotify(_GlassPageInset oldWidget) => top != oldWidget.top;
}
