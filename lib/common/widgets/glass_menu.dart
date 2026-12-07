import 'package:flutter/material.dart';

import '../glass_theme.dart';
import 'glass_surface.dart';

class XmGlassMenuAnchor extends StatelessWidget {
  const XmGlassMenuAnchor({
    required this.menuChildren,
    required this.builder,
    this.onClose,
    this.consumeOutsideTap = false,
    super.key,
  });

  final List<Widget> menuChildren;
  final MenuAnchorChildBuilder builder;
  final VoidCallback? onClose;
  final bool consumeOutsideTap;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    consumeOutsideTap: consumeOutsideTap,
    builder: builder,
    onClose: onClose,
    style: const MenuStyle(
      backgroundColor: WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      elevation: WidgetStatePropertyAll(0),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder()),
    ),
    menuChildren: [
      XmGlassSurface(
        level: GlassLevel.overlay,
        radius: GlassRadius.control,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: menuChildren,
          ),
        ),
      ),
    ],
  );
}

Future<T?> showXmGlassMenu<T>({
  required BuildContext context,
  required List<PopupMenuEntry<T>> items,
  RelativeRect? position,
  PopupMenuPositionBuilder? positionBuilder,
}) => showMenu<T>(
  context: context,
  position: position,
  positionBuilder: positionBuilder,
  color: Colors.transparent,
  surfaceTintColor: Colors.transparent,
  elevation: 0,
  menuPadding: EdgeInsets.zero,
  popUpAnimationStyle: GlassAnimation.panel(context),
  items: [_GlassMenuContents(items)],
);

class _GlassMenuContents<T> extends PopupMenuEntry<T> {
  const _GlassMenuContents(this.items);

  final List<PopupMenuEntry<T>> items;

  @override
  double get height => items.fold(8, (total, item) => total + item.height);

  @override
  bool represents(T? value) => items.any((item) => item.represents(value));

  @override
  State<_GlassMenuContents<T>> createState() => _GlassMenuContentsState<T>();
}

class _GlassMenuContentsState<T> extends State<_GlassMenuContents<T>> {
  @override
  Widget build(BuildContext context) => XmGlassSurface(
    level: GlassLevel.overlay,
    radius: GlassRadius.control,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.items,
      ),
    ),
  );
}

class XmGlassPopupMenuButton<T> extends StatefulWidget {
  const XmGlassPopupMenuButton({
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip,
    this.icon,
    this.enabled = true,
    super.key,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T> onSelected;
  final String? tooltip;
  final Widget? icon;
  final bool enabled;

  @override
  State<XmGlassPopupMenuButton<T>> createState() =>
      _XmGlassPopupMenuButtonState<T>();
}

class _XmGlassPopupMenuButtonState<T> extends State<XmGlassPopupMenuButton<T>> {
  bool _expanded = false;

  Future<void> _showMenu() async {
    if (_expanded) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;
    final anchor = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    RelativeRect anchorPosition() => RelativeRect.fromSize(
      Rect.fromPoints(
        anchor.localToGlobal(Offset(0, anchor.size.height), ancestor: overlay),
        anchor.localToGlobal(
          anchor.size.bottomRight(Offset.zero),
          ancestor: overlay,
        ),
      ),
      overlay.size,
    );
    var position = anchorPosition();
    setState(() => _expanded = true);
    try {
      final selected = await showXmGlassMenu<T>(
        context: context,
        items: items,
        positionBuilder: (_, _) {
          if (anchor.attached) position = anchorPosition();
          return position;
        },
      );
      if (mounted && selected != null) widget.onSelected(selected);
    } finally {
      if (mounted) setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: _expanded,
    child: IconButton(
      tooltip:
          widget.tooltip ?? MaterialLocalizations.of(context).showMenuTooltip,
      onPressed: widget.enabled ? _showMenu : null,
      icon: widget.icon ?? const Icon(Icons.more_vert),
    ),
  );
}

/// A form-value selector with the same glass menu and a full-width target.
class XmGlassSelect<T> extends StatelessWidget {
  const XmGlassSelect({
    required this.value,
    required this.items,
    required this.onChanged,
    super.key,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = items.where((item) => item.value == value).firstOrNull;
    return XmGlassMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        for (final item in items)
          MenuItemButton(
            onPressed: item.enabled && onChanged != null
                ? () => onChanged!(item.value)
                : null,
            trailingIcon: item.value == value
                ? const Icon(Icons.check_rounded, size: 17)
                : null,
            child: item.child,
          ),
      ],
      builder: (context, controller, _) => OutlinedButton(
        onPressed: onChanged == null
            ? null
            : () => controller.isOpen ? controller.close() : controller.open(),
        child: Row(
          children: [
            Expanded(child: selected?.child ?? const SizedBox.shrink()),
            const Icon(Icons.expand_more_rounded, size: 19),
          ],
        ),
      ),
    );
  }
}
