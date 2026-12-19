import 'package:flutter/material.dart';

import '../glass_theme.dart';
import 'glass_surface.dart';

class XmGlassNavigationBar extends StatelessWidget {
  const XmGlassNavigationBar({
    required this.selectedIndex,
    required this.onSelected,
    this.vertical = false,
    super.key,
  });

  final int selectedIndex;
  final bool vertical;
  final ValueChanged<int> onSelected;

  static const _destinations = [
    ('首页', Icons.home_rounded, Icons.home_outlined),
    ('搜索', Icons.search_rounded, Icons.search_outlined),
    ('书架', Icons.library_books_rounded, Icons.library_books_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = GlassColorTokens(colors);
    return XmGlassSurface(
      radius: GlassRadius.navigation,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        child: Flex(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: vertical
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          children: [
            for (final (index, (label, activeIcon, icon))
                in _destinations.indexed)
              Expanded(
                child: Semantics(
                  selected: selectedIndex == index,
                  inMutuallyExclusiveGroup: true,
                  child: TextButton(
                    key: ValueKey('shellTab$index'),
                    onPressed: () => onSelected(index),
                    style:
                        TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 4,
                          ),
                          shape: const StadiumBorder(),
                          backgroundColor: vertical && selectedIndex == index
                              ? colors.primary.withValues(alpha: .11)
                              : Colors.transparent,
                          foregroundColor: selectedIndex == index
                              ? colors.primary
                              : palette.inactive,
                          textStyle: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: selectedIndex == index
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ).copyWith(
                          animationDuration: GlassAnimation.standard(context),
                        ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            selectedIndex == index ? activeIcon : icon,
                            size: 21,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
