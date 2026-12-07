import 'package:flutter/material.dart';

import '../common/widgets/glass_surface.dart';
import '../services/app_log.dart';

/// The same account-owned actions remain visible on album detail surfaces.
class AlbumActionBar extends StatelessWidget {
  const AlbumActionBar({
    required this.subscribed,
    required this.subscriptionBusy,
    required this.onSubscribe,
    required this.playLabel,
    required this.onPlay,
    this.subscriptionError,
    this.playBusy = false,
    super.key,
  });

  final bool? subscribed;
  final bool subscriptionBusy, playBusy;
  final String? subscriptionError;
  final String playLabel;
  final VoidCallback? onSubscribe, onPlay;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/album_action_bar.dart::AlbumActionBar.build",
    );
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: XmGlassSurface(
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (subscriptionError case final error?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 3, 8, 6),
                      child: Text(
                        error,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  Row(
                    children: [
                      Flexible(
                        flex: 2,
                        child: FilledButton.tonal(
                          onPressed: subscriptionBusy ? null : onSubscribe,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: subscriptionBusy
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  subscribed == true ? '已订阅' : '+ 订阅',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 5,
                        child: FilledButton.icon(
                          onPressed: playBusy ? null : onPlay,
                          icon: playBusy
                              ? SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onPrimary,
                                  ),
                                )
                              : const Icon(Icons.play_arrow_rounded, size: 23),
                          label: Text(
                            playLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
