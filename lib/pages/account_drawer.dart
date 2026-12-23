import 'package:flutter/material.dart';

import '../common/widgets/account_avatar.dart';
import '../common/glass_theme.dart';

import '../common/widgets/glass_surface.dart';
import '../models/xmly_models.dart';
import '../services/account_profiles.dart';
import '../services/app_runtime.dart';
import 'settings_page.dart';
import 'account_page.dart' show openAccountLogin;

export '../common/widgets/account_avatar.dart';

class AccountDrawer extends StatefulWidget {
  const AccountDrawer({
    required this.runtime,
    required this.profiles,
    required this.onSettings,
    required this.onOpenHistory,
    required this.onOpenDownloads,
    required this.onSetPrimary,
    super.key,
  });

  final AppRuntime runtime;
  final AccountProfiles profiles;
  final VoidCallback onOpenHistory, onOpenDownloads;
  final void Function(SettingsDestination) onSettings;
  final Future<bool> Function(String) onSetPrimary;

  @override
  State<AccountDrawer> createState() => _AccountDrawerState();
}

class _AccountDrawerState extends State<AccountDrawer> {
  bool _showAccounts = false;
  bool _switching = false;

  Future<void> _switch(String identity) async {
    if (_switching) return;
    setState(() => _switching = true);
    try {
      if (await widget.onSetPrimary(identity) && mounted) {
        setState(() => _showAccounts = false);
      }
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  String _accountName(String identity) {
    final name = widget.profiles[identity]?.nickname;
    if (name != null && name.isNotEmpty) return name;
    final record = (widget.runtime.storage.state['accounts'] as Map)[identity];
    final uid = record is Map ? record['uid'] : null;
    return uid is String ? '账号 $uid' : '喜马拉雅账号';
  }

  String _quota(String identity) {
    final record = (widget.runtime.storage.state['accounts'] as Map)[identity];
    final raw = record is Map ? record['quota'] : null;
    Quota? quota = widget.runtime.ledger.latestQuota(identity);
    if (raw is Map) {
      try {
        final stored = Quota.fromJson(Map<String, dynamic>.from(raw));
        if (quota == null || stored.checkedAt.isAfter(quota.checkedAt))
          quota = stored;
      } on FormatException {
        // Restored profiles can lack a verified balance.
      } on TypeError {
        // Treat an unreadable cached balance as unverified.
      }
    }
    final seconds = quota?.remainingSeconds;
    if (seconds == null) return '未核验';
    if (seconds >= 3600)
      return '${seconds ~/ 3600} 小时 ${(seconds % 3600) ~/ 60} 分';
    if (seconds >= 60) return '${seconds ~/ 60} 分钟';
    return '$seconds 秒';
  }

  Widget _link(
    IconData icon,
    String title,
    VoidCallback? tap, {
    Widget? trailing,
    Key? key,
  }) => ListTile(
    key: key,
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, size: 20),
    minLeadingWidth: 22,
    horizontalTitleGap: 12,
    minTileHeight: 46,
    minVerticalPadding: 4,
    title: Text(title),
    trailing: trailing ?? const Icon(Icons.chevron_right_rounded, size: 17),
    onTap: tap,
  );

  Widget _destination(SettingsDestination item) => _link(
    item.icon,
    item.label,
    () => widget.onSettings(item),
    key: ValueKey('drawer-${item.name}'),
  );

  Widget _group(String title, List<Widget> entries) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Divider(height: 1, color: Theme.of(context).colorScheme.outlineVariant),
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 3),
        child: Text(
          title,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
      ...entries,
      const SizedBox(height: 8),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.runtime, widget.profiles]),
    builder: (context, _) {
      final accounts = widget.runtime.accounts;
      final primary = accounts.primaryAccountId;
      final ids = accounts.accountIds;
      final available = primary != null && accounts.isAvailable(primary);
      final colors = Theme.of(context).colorScheme;
      return XmGlassSurface(
        key: const ValueKey('accountDrawerSurface'),
        edgeDrawer: true,
        radius: GlassRadius.panel,
        level: GlassLevel.overlay,
        child: SafeArea(
          right: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('drawer-account'),
                        onTap: () =>
                            widget.onSettings(SettingsDestination.account),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            children: [
                              SizedBox.square(
                                dimension: 52,
                                child: AccountAvatar(
                                  signedIn: available,
                                  profile: !available
                                      ? null
                                      : widget.profiles[primary],
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      primary == null
                                          ? '未登录'
                                          : _accountName(primary),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (primary != null)
                                      Text(
                                        available ? '主账号' : '登录已失效',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(color: colors.primary),
                                      ),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            primary == null ? '登录喜马拉雅' : '账号管理',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(
                    key: const PageStorageKey('accountDrawerList'),
                    padding: const EdgeInsets.only(bottom: 16),
                    children: [
                      if (primary != null)
                        _group('账号与听时', [
                          _link(Icons.add_circle_outline, '添加账号', () async {
                            final runtime = widget.runtime;
                            if (await openAccountLogin(
                                  context,
                                  runtime.accounts,
                                ) &&
                                mounted) {
                              widget.profiles.refresh();
                              runtime.changed();
                            }
                          }),
                          if (ids.any((id) => id != primary)) ...[
                            _link(
                              Icons.swap_horiz_rounded,
                              '切换主账号',
                              _switching
                                  ? null
                                  : () => setState(
                                      () => _showAccounts = !_showAccounts,
                                    ),
                              trailing: Icon(
                                _showAccounts
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                              ),
                            ),
                            if (_showAccounts)
                              for (final identity in ids)
                                ListTile(
                                  contentPadding: const EdgeInsets.only(
                                    left: 23,
                                  ),
                                  leading: SizedBox.square(
                                    dimension: 28,
                                    child: AccountAvatar(
                                      signedIn: accounts.isAvailable(identity),
                                      profile: widget.profiles[identity],
                                    ),
                                  ),
                                  title: Text(
                                    _accountName(identity),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: !accounts.isAvailable(identity)
                                      ? const Text('登录已失效')
                                      : identity == primary
                                      ? Icon(
                                          Icons.check_rounded,
                                          color: colors.primary,
                                        )
                                      : null,
                                  onTap:
                                      _switching ||
                                          identity == primary ||
                                          !accounts.isAvailable(identity)
                                      ? null
                                      : () => _switch(identity),
                                ),
                          ],
                          _link(
                            Icons.timer_outlined,
                            '可用听时',
                            () =>
                                widget.onSettings(SettingsDestination.account),
                            trailing: Text(
                              available ? _quota(primary) : '请重新登录',
                              style: TextStyle(color: colors.primary),
                            ),
                          ),
                        ]),
                      _group('收听与下载', [
                        _link(
                          Icons.history_rounded,
                          '收听历史',
                          widget.onOpenHistory,
                        ),
                        _link(
                          Icons.download_outlined,
                          '下载管理',
                          widget.onOpenDownloads,
                        ),
                        _destination(SettingsDestination.download),
                      ]),
                      _group('偏好设置', [
                        for (final destination in [
                          SettingsDestination.playback,
                          SettingsDestination.appearance,
                          SettingsDestination.discovery,
                          SettingsDestination.media,
                        ])
                          _destination(destination),
                      ]),
                      _group('资料与应用', [
                        _destination(SettingsDestination.backup),
                        _destination(SettingsDestination.about),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
