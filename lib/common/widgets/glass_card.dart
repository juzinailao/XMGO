import 'dart:collection';

import 'package:flutter/material.dart';

import '../glass_theme.dart';
import 'logged_network_image.dart';

/// Lightweight tinted material for scrolling lists. Covers and text stay sharp.
class XmGlassCard extends StatelessWidget {
  const XmGlassCard({required this.cover, required this.child, super.key});

  final Uri? cover;
  final Widget child;

  static final _tints = LinkedHashMap<Uri, Future<Color?>>();

  static Future<Color?> _coverTint(Uri cover) async {
    try {
      final colors = await ColorScheme.fromImageProvider(
        provider: LoggedNetworkImage(cover.toString()),
      );
      return colors.primary;
    } catch (_) {
      // A missing cover must not affect browsing or the default material.
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final uri = cover;
    Future<Color?>? tint;
    if (uri != null) {
      tint = _tints.remove(uri) ?? _coverTint(uri);
      _tints[uri] = tint;
      if (_tints.length > 96) _tints.remove(_tints.keys.first);
    }
    final colors = Theme.of(context).colorScheme;
    final glass = GlassColorTokens(colors);
    return FutureBuilder<Color?>(
      future: tint,
      builder: (context, snapshot) {
        final tint = snapshot.data ?? colors.primary;
        final radius = BorderRadius.circular(GlassRadius.control);
        return Material(
          type: MaterialType.transparency,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: Color.alphaBlend(
                  glass.highlight.withValues(alpha: .18),
                  glass.edge,
                ),
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    tint.withValues(alpha: glass.dark ? .21 : .12),
                    glass.top(GlassLevel.control),
                  ),
                  glass.bottom(GlassLevel.control).withValues(alpha: .57),
                ],
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }
}
