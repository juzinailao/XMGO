import 'package:flutter/material.dart';

import '../common/glass_theme.dart';
import '../common/window_layout.dart';
import '../common/theme.dart';
import '../common/widgets/app_header.dart';
import '../common/widgets/glass_navigation_bar.dart';
import '../common/widgets/push_drawer.dart';
import '../models/xmly_models.dart';
import '../services/account_profiles.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/download_service.dart' show DownloadStopped;
import 'account_drawer.dart';
import 'catalogue_page.dart';
import 'download_page.dart';
import 'home_page.dart';
import 'listening_page.dart';
import 'player_panel.dart';
import 'settings_page.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({required this.appearance, required this.runtime, super.key});

  final AppAppearance appearance;
  final AppRuntime runtime;

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  final _playerBar = GlobalKey();
  final _drawer = GlobalKey<PushDrawerState>();
  late AccountProfiles _profiles;
  final _visited = {0};
  int _selected = 0;
  bool _preparingDownload = false;

  @override
  void initState() {
    super.initState();
    _profiles = AccountProfiles(widget.runtime.accounts);
    widget.runtime.addListener(_refreshProfiles);
    _refreshProfiles();
  }

  @override
  void didUpdateWidget(covariant ShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.removeListener(_refreshProfiles);
      _profiles.dispose();
      _profiles = AccountProfiles(widget.runtime.accounts);
      widget.runtime.addListener(_refreshProfiles);
      _refreshProfiles();
    }
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_refreshProfiles);
    _profiles.dispose();
    super.dispose();
  }

  void _refreshProfiles() => _profiles.refresh();

  Widget _accountEntry(int tab) => ListenableBuilder(
    listenable: Listenable.merge([widget.runtime, _profiles]),
    builder: (context, _) {
      final primary = widget.runtime.accounts.primaryAccountId;
      final available =
          primary != null && widget.runtime.accounts.isAvailable(primary);
      return IconButton(
        key: ValueKey('shellAccountEntry$tab'),
        tooltip: '打开账号和设置',
        onPressed: () => _drawer.currentState?.open(),
        padding: const EdgeInsets.all(3),
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        icon: SizedBox.square(
          dimension: 38,
          child: AccountAvatar(
            signedIn: available,
            profile: available ? _profiles[primary] : null,
          ),
        ),
      );
    },
  );

  void _openSettings(SettingsDestination destination) {
    Navigator.of(context).push(
      destination.route(
        appearance: widget.appearance,
        runtime: widget.runtime,
        profiles: _profiles,
      ),
    );
  }

  Future<bool> _setPrimary(String identity) async {
    final runtime = widget.runtime;
    try {
      await runtime.accounts.setPrimary(identity);
      runtime.changed();
      if (mounted) {
        _drawer.currentState?.close();
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已切换主账号')));
      }
      return true;
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.error,
          'account',
          'Switching primary account failed',
          error: error,
          stackTrace: stack,
          promptUser: false,
        );
      }
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('切换主账号失败，请重试')));
      return false;
    }
  }

  Future<void> _download(List<Track> tracks) async {
    if (_preparingDownload) return;
    _preparingDownload = true;
    try {
      await requestDownloads(context, widget.runtime, tracks);
    } on DownloadStopped {
      return;
    } catch (error) {
      if (!mounted) return;
      final message = error is XmlyException ? error.message : '无法开始下载';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      _preparingDownload = false;
    }
  }

  void _openPlayer() {
    Navigator.of(
      context,
    ).push(PlayerPanelRoute(runtime: widget.runtime, returnTarget: _playerBar));
  }

  void _openDownloads() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: const AppHeader(title: Text('我的下载')),
          body: SafeArea(child: DownloadPage(runtime: widget.runtime)),
        ),
      ),
    );
  }

  void _openHistory() {
    final runtime = widget.runtime;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: const AppHeader(title: Text('收听历史')),
          body: SafeArea(
            child: ListeningPage(
              runtime: runtime,
              onDownload: _download,
              onPlayAlbum: runtime.player.playAlbum,
              showHistory: true,
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(int index) {
    final runtime = widget.runtime;
    return switch (index) {
      0 => HomePage(
        runtime: runtime,
        onDownload: _download,
        onPlayAlbum: runtime.player.playAlbum,
        onOpenPlayer: _openPlayer,
        onOpenHistory: _openHistory,
        accountEntry: _accountEntry(index),
      ),
      1 => DiscoveryPage(
        runtime: runtime,
        accountEntry: _accountEntry(index),
        onDownload: _download,
        onPlayAlbum: runtime.player.playAlbum,
      ),
      _ => ListeningPage(
        runtime: runtime,
        accountEntry: _accountEntry(index),
        onDownload: _download,
        onPlayAlbum: runtime.player.playAlbum,
        onOpenDownloads: _openDownloads,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    final layout = WindowLayout.of(context);
    final rail = layout.sideNavigation;
    final navigation = XmGlassNavigationBar(
      vertical: rail,
      selectedIndex: _selected,
      onSelected: (index) => setState(() {
        _selected = index;
        _visited.add(index);
      }),
    );
    final page = Scaffold(
      extendBody: !layout.tablet,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _selected,
          children: [
            for (var i = 0; i < 3; i++)
              TickerMode(
                enabled: i == _selected,
                child: _visited.contains(i) ? _tab(i) : const SizedBox.shrink(),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(
          GlassSpacing.horizontalGutter,
          4,
          GlassSpacing.horizontalGutter,
          8,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: layout.homeWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListenableBuilder(
                  listenable: runtime,
                  builder: (context, child) {
                    if (runtime.player.current == null) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: rail ? 0 : GlassSpacing.dockGap,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final scale =
                              MediaQuery.textScalerOf(context).scale(14) / 14;
                          return PlayerPanel(
                            key: _playerBar,
                            miniWindow:
                                layout.tablet &&
                                constraints.maxWidth < 600 * scale,
                            runtime: runtime,
                            onExpand: _openPlayer,
                          );
                        },
                      ),
                    );
                  },
                ),
                if (!rail)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: layout.tablet ? 420 : double.infinity,
                    ),
                    child: navigation,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return PushDrawer(
      key: _drawer,
      // Keep the scaffold in the same slot across rotation and split view.
      page: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rail)
            SafeArea(
              right: false,
              minimum: const EdgeInsets.only(left: 16),
              child: Center(
                child: SizedBox(
                  key: const ValueKey('shellNavigationRail'),
                  width: 84,
                  height: 226,
                  child: navigation,
                ),
              ),
            )
          else
            const SizedBox.shrink(),
          Expanded(child: page),
        ],
      ),
      drawer: (context) => AccountDrawer(
        runtime: runtime,
        profiles: _profiles,
        onSettings: _openSettings,
        onOpenHistory: _openHistory,
        onOpenDownloads: _openDownloads,
        onSetPrimary: _setPrimary,
      ),
    );
  }
}
