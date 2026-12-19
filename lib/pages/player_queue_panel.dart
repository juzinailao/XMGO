import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/glass_theme.dart';
import '../common/window_layout.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_scrollbar.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../common/widgets/glass_dialog.dart';
import '../common/widgets/glass_menu.dart';
import '../common/widgets/glass_surface.dart';
import '../common/widgets/logged_network_image.dart';
import '../common/widgets/media_title.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'playback_mode_control.dart';

void _recordQueueError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/player_queue_panel.dart::_recordQueueError");

  final log = AppLog.instance;
  if (log.errorWasRecorded(error)) return;
  final expected =
      error is XmlyException &&
      const {
        'client_closed',
        'request_cancelled',
        'cancelled',
        'download_stopped',
        'stopped',
        'closed',
        'login_required',
        'login_expired',
        'auth_required',
        'account_changed',
        'account_mismatch',
        'missing_account',
        'confirmation_required',
        'confirmation_changed',
        'insufficient_quota',
        'usage_uncertain',
        'rate_limited',
        'queue_full',
        'catalogue_limit',
        'queue_changed',
        'catalogue_changed',
      }.contains(error.code);
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'player_queue_panel',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
  );
}

Future<void> showPlayerQueue(BuildContext context, AppRuntime runtime) {
  final panel = PlayerQueuePanel(runtime: runtime, popup: true);
  if (WindowLayout.of(context).tablet) {
    return showXmGlassDialog<void>(
      context: context,
      builder: (_) => XmGlassDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        child: SizedBox(width: 510, height: 620, child: panel),
      ),
    );
  }

  final glass = GlassColorTokens(Theme.of(context).colorScheme);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(),
    clipBehavior: Clip.none,
    backgroundColor: Colors.transparent,
    barrierColor: glass.scrim,
    elevation: 0,
    sheetAnimationStyle: GlassAnimation.panel(context),
    builder: (context) {
      final height = MediaQuery.sizeOf(context).height;
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(9, 0, 9, 12),
        child: SizedBox(
          height: math.min(
            640,
            height *
                (height < 540
                    ? .9
                    : height < 740
                    ? .74
                    : .69),
          ),
          child: XmGlassSurface(
            level: GlassLevel.overlay,
            radius: 34,
            child: Column(
              children: [
                Container(
                  key: const ValueKey('queueDragHandle'),
                  margin: const EdgeInsets.symmetric(vertical: 11),
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: glass.inactive.withValues(alpha: .5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Expanded(child: panel),
              ],
            ),
          ),
        ),
      );
    },
  );
}

enum _QueueAction { refresh, clear, next, remove }

// Only the mini player remembers its scroll position. The popup opens at the current track.
final _positions = Expando<_QueuePosition>();

class _QueuePosition {
  String? trackId;
  double fraction = 0;
}

class PlayerQueuePanel extends StatefulWidget {
  const PlayerQueuePanel({
    required this.runtime,
    this.popup = false,
    super.key,
  });
  final bool popup;
  final AppRuntime runtime;

  @override
  State<PlayerQueuePanel> createState() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::PlayerQueuePanel.createState",
    );
    return _PlayerQueuePanelState();
  }
}

class _PlayerQueuePanelState extends State<PlayerQueuePanel> {
  late final _position = _positions[widget.runtime.player] ??= _QueuePosition();
  ScrollController? _scroll;
  List<Track> _tracks = const [];
  double _rowExtent = 64;
  bool _busy = false;
  bool _confirmClear = false;
  String? _error;

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies",
    );

    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    _rowExtent = math.max(
      widget.popup ? 58 : 64,
      scaler.scale(16) * 1.5 + scaler.scale(14) * 1.5 + 12,
    );
    if (_scroll != null) return;
    _tracks = widget.runtime.player.queue;
    final anchor = widget.popup
        ? -1
        : _tracks.indexWhere((track) {
            AppLog.instance.trace(
              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies.closure#1",
            );
            return track.id == _position.trackId;
          });
    final index = anchor >= 0 ? anchor : widget.runtime.player.cursor;
    _scroll = ScrollController(
      initialScrollOffset:
          (math.max(0, index) + (anchor >= 0 ? _position.fraction : 0)) *
          _rowExtent,
      keepScrollOffset: false,
    )..addListener(_remember);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies.closure#2",
      );

      if (mounted) _remember();
    });
  }

  void _remember() {
    if (widget.popup) return;
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._remember",
    );

    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients || _tracks.isEmpty) return;
    final row = math.max(0, scroll.offset) / _rowExtent;
    final index = row.floor().clamp(0, _tracks.length - 1);
    _position
      ..trackId = _tracks[index].id
      ..fraction = (row - index).clamp(0, 1);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.dispose",
    );

    _remember();
    _scroll?.dispose();
    super.dispose();
  }

  void _showCurrent() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._showCurrent",
    );

    final scroll = _scroll, index = widget.runtime.player.cursor;
    if (scroll == null || !scroll.hasClients || index < 0) return;
    final target =
        index * _rowExtent -
        (scroll.position.viewportDimension - _rowExtent) / 2;
    scroll.animateTo(
      target.clamp(0, scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Future<void> _run(Future<void> Function() command) {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await command();
      } catch (error, stack) {
        _recordQueueError('Queue command failed', error, stack);
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#2",
            );

            _error = error is XmlyException ? error.message : '队列操作失败，请重试';
          });
        }
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#3",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _confirmPopupClear() async {
    final confirmed = await showConfirmationDialog(
      context,
      const Text('清空播放队列？'),
      content: Text('将停止播放并移除队列中的 ${_tracks.length} 集。'),
      confirmLabel: '确认清空',
    );
    if (mounted && confirmed) await _clear();
  }

  Future<void> _clear() async {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._clear",
    );
    setState(() {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._clear.closure#1",
      );
      _confirmClear = false;
    });
    await _run(widget.runtime.player.clearQueue);
  }

  Future<void> _reverse() async {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._reverse",
    );

    await _run(widget.runtime.player.reverseQueue);
    if (!mounted || _error != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._reverse.closure#1",
      );

      if (mounted) _showCurrent();
    });
  }

  Future<void> _play(int index, Track track) async {
    final player = widget.runtime.player;
    await _run(() => player.playQueueItem(index));
    if (mounted &&
        widget.popup &&
        _error == null &&
        player.current?.id == track.id &&
        ModalRoute.isCurrentOf(context) == true) {
      Navigator.of(context).pop();
    }
  }

  Widget _popupHeader(BuildContext context, bool canReverse, bool canRefresh) {
    final player = widget.runtime.player;
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    final caption = theme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    final current = player.current;
    final cover = current?.coverUrl;
    final album = current?.album ?? '';
    final source = switch (player.queueSource) {
      'album' => album.isEmpty ? '专辑播放' : album,
      'updates' => '${player.queueSourceLabel} · ${player.queueOrderLabel}',
      _ => player.queueSourceLabel,
    };
    final fallback = ColoredBox(
      color: colors.surfaceContainerHigh,
      child: Icon(Icons.queue_music_rounded, color: colors.primary),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (WindowLayout.of(context).tablet) const SizedBox(height: 20),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox.square(
                  dimension: 46,
                  child: cover == null
                      ? fallback
                      : Image(
                          image: LoggedNetworkImage(cover.toString()),
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AdaptiveText(
                      '播放队列',
                      style: theme.titleLarge?.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Row(
                      children: [
                        Flexible(child: AdaptiveText(source, style: caption)),
                        Text(' · ${_tracks.length} 集', style: caption),
                      ],
                    ),
                  ],
                ),
              ),
              IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    backgroundColor: colors.onSurface.withValues(alpha: .07),
                  ),
                ),
                child: Row(
                  children: [
                    XmGlassPopupMenuButton<_QueueAction>(
                      enabled: !_busy && _tracks.isNotEmpty,
                      tooltip: '队列管理',
                      icon: const Icon(Icons.more_horiz_rounded),
                      itemBuilder: (_) => [
                        if (canRefresh)
                          const PopupMenuItem(
                            value: _QueueAction.refresh,
                            child: Text('检查专辑更新'),
                          ),
                        PopupMenuItem(
                          value: _QueueAction.clear,
                          child: Text(
                            '清空队列',
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      ],
                      onSelected: (action) {
                        if (action == _QueueAction.clear) {
                          _confirmPopupClear();
                        } else if (player.queueSource == 'album' &&
                            player.sourceAlbumId.isNotEmpty) {
                          _run(
                            () => player.refreshAlbumTail(player.sourceAlbumId),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: '关闭队列',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close_rounded, size: 21),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextButtonTheme(
            data: TextButtonThemeData(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                foregroundColor: colors.onSurface,
                minimumSize: const Size(44, 44),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PlaybackModeButton(runtime: widget.runtime, showLabel: true),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('reversePlayerQueue'),
                      onPressed: canReverse ? _reverse : null,
                      icon: const Icon(Icons.swap_vert_rounded, size: 20),
                      label: const Text('倒序'),
                    ),
                    Tooltip(
                      message: '回到当前播放',
                      child: TextButton.icon(
                        onPressed: current == null ? null : _showCurrent,
                        icon: const Icon(Icons.my_location_rounded, size: 18),
                        label: const Text('定位'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }

  Widget _itemMenu(int index, Track track) {
    final player = widget.runtime.player;
    return XmGlassPopupMenuButton<_QueueAction>(
      tooltip: '章节操作',
      enabled: !_busy,
      icon: const Icon(Icons.more_horiz_rounded),
      itemBuilder: (_) => [
        if (index != player.cursor)
          const PopupMenuItem(value: _QueueAction.next, child: Text('下一集播放')),
        PopupMenuItem(
          value: _QueueAction.remove,
          child: Text(
            '移出队列',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
      onSelected: (action) {
        // Playback may advance or the queue may change while the menu is up.
        final queue = player.queue;
        if (index >= queue.length || queue[index].id != track.id) return;
        if (action == _QueueAction.remove) {
          _run(() => player.removeQueueItem(index));
        } else if (index != player.cursor) {
          _run(() => player.playNext(track));
        }
      },
    );
  }

  Widget _miniHeader(BuildContext context, bool canReverse, bool canRefresh) {
    final player = widget.runtime.player;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AdaptiveText(
                      '${_tracks.length} 集 · ${player.queueSource == 'album' ? '专辑播放' : player.queueSourceLabel}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (player.queueSource == 'updates') ...[
                      const SizedBox(height: 4),
                      AdaptiveText(
                        player.queueOrderLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              PlaybackModeButton(runtime: widget.runtime),
              IconButton(
                tooltip: '回到当前播放',
                onPressed: player.current == null ? null : _showCurrent,
                icon: const Icon(Icons.my_location_rounded, size: 20),
              ),
              TextButton(
                onPressed: _busy || _tracks.isEmpty
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#1",
                        );

                        setState(() {
                          AppLog.instance.trace(
                            "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#1.closure#1",
                          );
                          _confirmClear = true;
                        });
                      },
                child: const Text('清空'),
              ),
            ],
          ),
        ),
        if (_confirmClear)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                const Text('清空当前播放列表？'),
                TextButton(
                  onPressed: () {
                    AppLog.instance.trace(
                      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#2",
                    );

                    setState(() {
                      AppLog.instance.trace(
                        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#2.closure#1",
                      );
                      _confirmClear = false;
                    });
                  },
                  child: const Text('保留列表'),
                ),
                TextButton(
                  onPressed: _busy ? null : _clear,
                  child: const Text('确认清空'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const ValueKey('reversePlayerQueue'),
                onPressed: canReverse ? _reverse : null,
                icon: const Icon(Icons.swap_vert_rounded, size: 20),
                label: const Text('倒序'),
              ),
              if (canRefresh)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3",
                          );
                          _run(() {
                            AppLog.instance.trace(
                              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#1",
                            );
                            return player.refreshAlbumTail(
                              player.sourceAlbumId,
                            );
                          });
                        },
                  child: const Text('检查专辑更新'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _queueRow(BuildContext context, int index) {
    final player = widget.runtime.player;
    final popup = widget.popup;
    final album = player.queueSource == 'album';
    final colors = Theme.of(context).colorScheme;
    final track = _tracks[index];
    final selected = index == player.cursor;
    final tile = ListTile(
      selected: selected,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(popup ? 17 : 12),
      ),
      selectedTileColor: popup
          ? colors.primary.withValues(alpha: .15)
          : colors.surfaceContainerHigh,
      minTileHeight: _rowExtent,
      contentPadding: EdgeInsets.symmetric(horizontal: popup ? 0 : 12),
      minVerticalPadding: 4,
      minLeadingWidth: 48,
      horizontalTitleGap: popup ? 0 : 8,
      leading: ReorderableDragStartListener(
        index: index,
        enabled: !_busy,
        child: Tooltip(
          message: '拖动调整顺序',
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(selected ? Icons.graphic_eq : Icons.drag_handle),
          ),
        ),
      ),
      title: MediaTitle(
        track.title.isEmpty ? track.id : track.title,
        track: track,
        cataloguePrice: track.albumId.isEmpty
            ? null
            : widget.runtime.albumCache.cataloguePrice(track),
        album: track.albumId.isEmpty
            ? null
            : widget.runtime.albumCache.badgeAlbum(track.albumId),
        adaptive: true,
        style: popup
            ? Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: selected ? colors.primary : colors.onSurface,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              )
            : Theme.of(context).textTheme.bodyMedium,
      ),
      subtitle: (popup && album) || track.album.isEmpty
          ? null
          : AdaptiveText(
              track.album,
              style: Theme.of(context).textTheme.bodySmall,
            ),
      onTap: _busy ? null : () => _play(index, track),
      trailing: popup
          ? _itemMenu(index, track)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '下一集播放',
                  icon: const Icon(Icons.playlist_play),
                  onPressed: _busy || selected
                      ? null
                      : () => _run(() => player.playNext(track)),
                ),
                IconButton(
                  tooltip: '移出队列',
                  icon: const Icon(Icons.close),
                  onPressed: _busy
                      ? null
                      : () => _run(() => player.removeQueueItem(index)),
                ),
              ],
            ),
    );

    final key = ValueKey('queue:$index:${track.id}');
    if (!popup) return KeyedSubtree(key: key, child: tile);
    return Stack(
      key: key,
      fit: StackFit.expand,
      children: [
        tile,
        if (!selected && index + 1 != player.cursor)
          Positioned(
            left: 48,
            right: 13,
            bottom: 0,
            child: Divider(
              height: 1,
              thickness: .6,
              color: colors.onSurface.withValues(alpha: .08),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build",
    );
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          AppLog.instance.trace(
            "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1",
          );
          return ListenableBuilder(
            listenable: widget.runtime,
            builder: (context, _) {
              AppLog.instance.trace(
                "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1",
              );

              final player = widget.runtime.player;
              _tracks = player.queue;
              final popup = widget.popup;
              final album = player.queueSource == 'album';
              final canReverse = !_busy && (_tracks.length >= 2 || album);
              final canRefresh = album && player.sourceAlbumId.isNotEmpty;
              return Column(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(
                        0,
                        constraints.maxHeight - _rowExtent - 4,
                      ),
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        children: [
                          if (popup)
                            _popupHeader(context, canReverse, canRefresh)
                          else
                            _miniHeader(context, canReverse, canRefresh),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 4,
                    child: _busy ? const LinearProgressIndicator() : null,
                  ),
                  Expanded(
                    child: _tracks.isEmpty
                        ? const Center(child: Text('队列为空'))
                        : AppScrollbar(
                            controller: _scroll,
                            child: ReorderableListView.builder(
                              key: const ValueKey('playerQueueScroll'),
                              scrollController: _scroll,
                              padding: popup
                                  ? const EdgeInsets.symmetric(horizontal: 9)
                                  : EdgeInsets.zero,
                              itemExtent: _rowExtent,
                              itemCount: _tracks.length,
                              buildDefaultDragHandles: false,
                              onReorderItem: (from, to) {
                                AppLog.instance.trace(
                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#4",
                                );

                                _run(() {
                                  AppLog.instance.trace(
                                    "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#4.closure#1",
                                  );
                                  return player.moveQueueItem(from, to);
                                });
                              },
                              itemBuilder: _queueRow,
                            ),
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
