import 'dart:async';

import 'package:flutter/material.dart';

import '../common/widgets/media_title.dart';

import '../api/xmly_browse.dart';
import '../api/xmly_client.dart';
import '../api/xmly_experience.dart';
import '../common/widgets/logged_network_image.dart';
import '../models/xmly_models.dart';

class HomeSectionHeading extends StatelessWidget {
  const HomeSectionHeading({
    required this.title,
    this.action,
    this.onPressed,
    super.key,
  });

  final String title;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (action case final caption?)
          TextButton.icon(
            onPressed: onPressed,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.chevron_right_rounded, size: 16),
            label: Text(caption),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.onSurfaceVariant,
              textStyle: theme.textTheme.labelMedium,
              padding: const EdgeInsets.only(left: 8),
            ),
          ),
      ],
    );
  }
}

class HomeFeaturedCard extends StatelessWidget {
  const HomeFeaturedCard({
    required this.section,
    required this.onOpen,
    super.key,
  });

  final HomeSection section;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 14),
      child: Material(
        color: const Color(0xFF132A35),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/branding/featured-coast.jpg'),
              alignment: Alignment(0, -.67),
              fit: BoxFit.cover,
            ),
          ),
          child: Ink(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xF50E1C28),
                  Color(0xC2142935),
                  Color(0x08102029),
                ],
                stops: [0, .39, 1],
              ),
            ),
            child: InkWell(
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 172),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 17, 16, 18),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              '每日精选',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: const Color(0xFFE7EAF0),
                                letterSpacing: 1.2,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              section.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${section.albums.length} 部有声作品',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: const Color(0xFFE4E7F1),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      const CircleAvatar(
                        radius: 19,
                        backgroundColor: Color(0xFFFBF5F9),
                        foregroundColor: Color(0xFF312233),
                        child: Icon(Icons.arrow_forward_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeRecentSection extends StatefulWidget {
  const HomeRecentSection({
    required this.client,
    required this.categoryId,
    required this.onOpenAlbum,
    required this.onMore,
    super.key,
  });

  final XmlyClient client;
  final int categoryId;
  final ValueChanged<Album> onOpenAlbum;
  final VoidCallback onMore;

  @override
  State<HomeRecentSection> createState() => _HomeRecentSectionState();
}

class _HomeRecentSectionState extends State<HomeRecentSection> {
  late Future<BrowseAlbumPage> _request;
  Completer<void>? _cancel;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HomeRecentSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.categoryId != widget.categoryId) {
      _load();
    }
  }

  void _load() {
    _cancel?.complete();
    final cancel = _cancel = Completer<void>();
    final client = widget.client;
    final category = widget.categoryId;
    _request = client.withReadPolicy(
      () => XmlyBrowse(client).albums(categoryId: category, sort: 2),
      rateLimitRetries: 0,
      cancelled: cancel.future,
    );
  }

  @override
  void dispose() {
    _cancel?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeading(
          title: '最近更新',
          action: '查看全部',
          onPressed: widget.onMore,
        ),
        FutureBuilder<BrowseAlbumPage>(
          future: _request,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: LinearProgressIndicator(semanticsLabel: '正在加载最近更新'),
              );
            }
            if (snapshot.hasError) {
              return TextButton.icon(
                onPressed: () => setState(_load),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('最近更新加载失败，重试'),
              );
            }
            final albums = snapshot.data?.section.albums ?? const [];
            if (albums.isEmpty) return const Text('暂无最近更新');
            return LayoutBuilder(
              builder: (context, constraints) {
                final columns = (constraints.maxWidth / 100).floor().clamp(
                  2,
                  5,
                );
                final count = albums.length.clamp(0, columns);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < columns; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(
                        child: i < count
                            ? _album(theme, albums[i])
                            : const SizedBox(),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _album(ThemeData theme, Album album) {
    final fallback = ColoredBox(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Icon(
        Icons.album_outlined,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return InkWell(
      onTap: () => widget.onOpenAlbum(album),
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 1,
              child: album.coverUrl == null
                  ? fallback
                  : Image(
                      image: LoggedNetworkImage(album.coverUrl.toString()),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => fallback,
                    ),
            ),
          ),
          const SizedBox(height: 7),
          MediaTitle(
            album.title,
            album: album,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (album.total > 0)
            Text(
              '${album.total} 集',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
