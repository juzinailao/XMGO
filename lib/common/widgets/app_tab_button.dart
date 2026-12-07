import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../glass_theme.dart";

/// A compact filter with a full-size tap target.
class AppTabButton extends StatelessWidget {
  const AppTabButton({
    required this.label,
    required this.selected,
    required this.onPressed,
    this.icon,
    this.horizontalPadding = 13,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::AppTabButton.build",
    );

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 240),
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            minimumSize: const Size(40, 34),
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPadding,
              vertical: 6,
            ),
            foregroundColor: selected
                ? colors.primary
                : colors.onSurfaceVariant,
            backgroundColor: Colors.transparent,
            disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
            textStyle: theme.textTheme.labelMedium?.copyWith(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
            shape: const StadiumBorder(),
          ).copyWith(animationDuration: GlassAnimation.standard(context)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps category rows at one height with horizontal scrolling.
class AppTabStrip extends StatefulWidget {
  const AppTabStrip({required this.children, this.spacing = 5, super.key});

  final List<Widget> children;
  final double spacing;

  @override
  State<AppTabStrip> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::AppTabStrip.createState",
    );
    return _AppTabStripState();
  }
}

class _AppTabStripState extends State<AppTabStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::_AppTabStripState.dispose",
    );

    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::_AppTabStripState.build",
    );
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: SingleChildScrollView(
          controller: _scroll,
          primary: false,
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: widget.spacing,
            children: widget.children,
          ),
        ),
      ),
    );
  }
}
