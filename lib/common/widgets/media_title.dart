// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';

import '../../models/xmly_models.dart';
import 'adaptive_text.dart';

/// Shared presentation only. Keep titles intact for search, playback and files.
class MediaTitle extends StatelessWidget {
  const MediaTitle(
    this.text, {
    super.key,
    this.album,
    this.track,
    this.albumInfo,
    this.cataloguePrice,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.adaptive = false,
  });

  final String text;
  final Album? album;
  final Track? track;
  final Map? albumInfo;
  final MediaPrice? cataloguePrice;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool adaptive;

  @override
  Widget build(BuildContext context) {
    final chapter = track;
    var price = chapter != null
        ? MediaPrice.from(chapter.raw, chapter: true, paid: chapter.isPaid)
        : MediaPrice.from({...?album?.raw, ...?albumInfo});
    // Restored queues predate albumVipBadge. Resolve just the label, without
    // replacing the saved track, position, or account-specific permissions.
    if (chapter != null &&
        price == MediaPrice.paid &&
        chapter.albumId == album?.id &&
        MediaPrice.inheritsVip(chapter.raw, album)) {
      price = MediaPrice.vip;
    }
    if (chapter != null && price == MediaPrice.paid && cataloguePrice != null) {
      price = cataloguePrice;
    }
    final label = chapter != null && price == MediaPrice.free
        ? null
        : price?.label;
    final title = adaptive
        ? AdaptiveText(text, style: style)
        : Text(
            text,
            style: style,
            maxLines: maxLines,
            overflow: overflow,
            textAlign: textAlign,
          );
    if (label == null || text.isEmpty) return title;
    final badge = Text(
      label,
      maxLines: 1,
      style: TextStyle(
        color: Theme.of(context).colorScheme.tertiary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 20) return title;
        // Keep title space in compact lists and with large accessibility text.
        return Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: textAlign == TextAlign.center
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: bounds.maxWidth * .45),
              child: FittedBox(fit: BoxFit.scaleDown, child: badge),
            ),
            const SizedBox(width: 6),
            Flexible(child: title),
          ],
        );
      },
    );
  }
}
