import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../common/widgets/glass_dialog.dart';

import 'package:flutter/services.dart';

import '../common/widgets/app_header.dart';
import '../api/xmly_login.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../common/glass_theme.dart';
import '../common/window_layout.dart';
import '../common/widgets/glass_surface.dart';
import '../common/widgets/account_avatar.dart';
import '../models/xmly_models.dart';
import '../services/account_profiles.dart';
import '../services/account_service.dart';
import '../services/app_log.dart';
import '../storage/app_storage.dart';
import 'geetest_dialog.dart';

part 'account_design.dart';
part 'account_login.dart';

// Errors at this surface are deliberately mapped by code, never interpolated
// from raw inputs, transport exceptions, or upstream response messages.
String _accountError(Object error) {
  final code = error is XmlyException
      ? error.code
      : error is AccountException
      ? error.code
      : '';
  if (code == 'rate_limited' || code == 'sms_cooldown') {
    final retry = error is XmlyException ? error.retryAfter : null;
    return retry != null && retry.inSeconds > 0
        ? '请求过于频繁，请在 ${retry.inSeconds} 秒后重试。'
        : '请求过于频繁，请稍后重试。';
  }
  return switch (code) {
    'permission_denied' => '本次操作未获授权，请检查账号权限或稍后重试。',
    'invalid_credentials' => '登录信息格式不正确，请检查令牌和原设备 ID。',
    'login_expired' ||
    'login_required' ||
    'auth_required' => '登录信息无效或已过期，请重新登录。',
    'invalid_mobile' => '请输入有效手机号（6–18 位数字，可含国际区号 +）。',
    'invalid_code' => '短信验证码须为 4–8 位数字。',
    'sms_verify_rejected' => '验证码未通过，请检查后重试；最多尝试 5 次。',
    'sms_send_rejected' => '短信发送未成功，请在官方 App 检查后再试。',
    'quick_login_rejected' => '登录未成功，请重新进行短信验证。',
    'invalid_captcha' || 'captcha_reused' => '安全验证无效或已使用，请重新验证。',
    'challenge_expired' || 'challenge_invalid' => '短信验证已过期或失效，请重新发送。',
    'network' || 'network_error' || 'http_error' => '连接失败或超时，请检查网络。短信不会自动重发。',
    'unsettled' || 'usage_uncertain' => '听时暂时无法确认，正在自动核对，请稍后再试。',
    'integration_required' => '暂时无法安全切换账号，原账号已保留。',
    'credential_write_failed' => '安全凭据保存失败，原账号已保留。',
    'credential_mismatch' => '请导入该账号的 Cookie，并保留原设备 ID；其他账号不能恢复此记录。',
    'credential_read_failed' ||
    'credential_missing' ||
    'credential_invalid' => '无法读取登录信息，请重新导入原账号。',
    'paused' => '账号正在切换，请稍后重试。',
    _ => '操作未完成，原资料已保留。请检查网络或稍后重试。',
  };
}

void _recordAccountError(Object error, StackTrace stack) {
  final code = error is XmlyException
      ? error.code
      : error is AccountException
      ? error.code
      : null;
  if ((error is StorageException &&
          const {'too_large', 'secret_in_state'}.contains(error.code)) ||
      const {
        'invalid_credentials',
        'invalid_mobile',
        'invalid_code',
        'invalid_captcha',
        'captcha_reused',
        'challenge_expired',
        'challenge_invalid',
        'sms_cooldown',
        'not_loaded',
        'quota_invalid',
        'archive_invalid',
        'sms_verify_rejected',
        'sms_send_rejected',
        'quick_login_rejected',
        'login_expired',
        'login_required',
        'auth_required',
        'rate_limited',
        'unsettled',
        'usage_uncertain',
        'credential_mismatch',
        'credential_missing',
        'missing',
        'paused',
        'closed',
        'request_cancelled',
        'client_closed',
      }.contains(code) ||
      AppLog.instance.errorWasRecorded(error))
    return;
  AppLog.instance.write(
    AppLogLevel.error,
    'account',
    'Account action failed',
    error: error,
    stackTrace: stack,
    promptUser: true,
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message, {
  String action = '确认',
}) {
  return showConfirmationDialog(
    context,
    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    content: SingleChildScrollView(child: Text(message)),
    confirmLabel: action,
  );
}

class AccountPage extends StatefulWidget {
  const AccountPage({
    required this.storage,
    required this.accounts,
    required this.profiles,
    this.onChanged,
    this.updates,
    this.queryQuota,
    this.latestQuota,
    this.usageStatus,
    super.key,
  });

  final AppStorage storage;
  final AccountService accounts;
  final AccountProfiles profiles;
  final VoidCallback? onChanged;
  final Listenable? updates;
  final Future<Quota> Function(String identity)? queryQuota;
  final Quota? Function(String identity)? latestQuota;
  final String Function(String identity)? usageStatus;

  @override
  State<AccountPage> createState() {
    return _AccountPageState();
  }
}

class _AccountPageState extends State<AccountPage> {
  final _detailsRevision = ValueNotifier<int>(0);
  bool _editing = false;

  void _update(VoidCallback update) {
    if (!mounted) return;
    setState(update);
    _detailsRevision.value++;
  }

  bool _busy = false;
  String? _error;
  late String _viewKey;

  String _accountViewKey() {
    final records = widget.storage.state['accounts'] as Map;
    return jsonEncode([
      widget.accounts.primaryAccountId,
      widget.accounts.activeClient?.identity,
      widget.accounts.accountIds,
      widget.accounts.missingCredentialAccountIds,
      for (final identity in widget.accounts.accountIds)
        [
          identity,
          widget.accounts.isAvailable(identity),
          if (records[identity] case final Map record)
            for (final field in ['uid', 'deviceHint', 'quota']) record[field],
          widget.latestQuota?.call(identity)?.toJson(),
          widget.usageStatus?.call(identity),
        ],
    ]);
  }

  @override
  void initState() {
    super.initState();
    _viewKey = _accountViewKey();
    widget.updates?.addListener(_changed);
    widget.profiles.addListener(_profilesChanged);
    widget.profiles.refresh();
  }

  @override
  void didUpdateWidget(covariant AccountPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updates != widget.updates) {
      oldWidget.updates?.removeListener(_changed);
      widget.updates?.addListener(_changed);
    }
    if (oldWidget.profiles != widget.profiles) {
      oldWidget.profiles.removeListener(_profilesChanged);
      widget.profiles.addListener(_profilesChanged);
    }
    widget.profiles.refresh();
    _viewKey = _accountViewKey();
  }

  void _changed() {
    if (!mounted) return;
    widget.profiles.refresh();
    final key = _accountViewKey();
    if (key != _viewKey)
      _update(() {
        _viewKey = key;
      });
  }

  void _profilesChanged() => _update(() {});

  @override
  void dispose() {
    widget.updates?.removeListener(_changed);
    widget.profiles.removeListener(_profilesChanged);
    _detailsRevision.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) {
    return AppLog.instance.runWithErrorScope(() async {
      if (_busy) return;
      _update(() {
        _busy = true;
        _error = null;
      });
      try {
        await action();
        if (!mounted) return;
        widget.profiles.refresh();
        widget.onChanged?.call();
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          _update(() {
            _error = _accountError(error);
          });
      } finally {
        if (mounted)
          _update(() {
            _busy = false;
          });
      }
    });
  }

  void _signedIn() {
    if (!mounted) return;
    widget.profiles.refresh();
    widget.onChanged?.call();
    _update(() {
      _error = null;
      _editing = false;
    });
  }

  Future<void> _openLogin({String? recoveryIdentity}) async {
    if (_busy) return;
    if (await openAccountLogin(
      context,
      widget.accounts,
      recoveryIdentity: recoveryIdentity,
    )) {
      _signedIn();
    }
  }

  Future<void> _storeQuota(String identity, Quota quota) {
    return widget.storage.transaction((state) {
      final record = (state['accounts'] as Map)[identity];
      if (record is Map && record['credentialRef'] is String)
        record['quota'] = quota.toJson();
    });
  }

  Future<void> _quota(String identity) {
    return _run(() async {
      final quota = await widget.accounts.runWithAccount(identity, (client) {
        return widget.queryQuota?.call(identity) ?? client.queryQuota();
      });
      await _storeQuota(identity, quota);
      widget.profiles.refresh(retry: identity);
    });
  }

  Future<void> _remove(String identity, String uid) async {
    if (!await _confirm(
          context,
          '移除此账号',
          '移除账号 $uid 的登录信息？已有扣时记录会保留。移除主账号时会优先选取剩余可用账号作为主账号。',
          action: '移除',
        ) ||
        !mounted)
      return;
    await _run(() => widget.accounts.remove(identity));
    if (mounted && _error == null) setState(() => _editing = false);
  }

  _AccountInfo? _read(String id) {
    final raw = (widget.storage.state['accounts'] as Map)[id];
    if (raw is! Map || raw['archived'] == true) return null;
    final uid = raw['uid'], hint = raw['deviceHint'];
    Quota? quota = widget.latestQuota?.call(id);
    if (raw['quota'] case final Map cached) {
      try {
        final stored = Quota.fromJson(Map<String, dynamic>.from(cached));
        if (quota == null || stored.checkedAt.isAfter(quota.checkedAt))
          quota = stored;
      } catch (e, st) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'account',
          'Stored quota unavailable',
          error: e,
          stackTrace: st,
          promptUser: false,
        );
      }
    }
    return _AccountInfo(
      id: id,
      uid: uid is String && RegExp(r'^[0-9]{1,20}$').hasMatch(uid) ? uid : '未知',
      device:
          hint is String &&
              RegExp(r'^(?:\*{4}|…[A-Za-z0-9_.:\-]{4})$').hasMatch(hint)
          ? hint
          : '****',
      primary: widget.accounts.primaryAccountId == id,
      active:
          widget.accounts.activeClient?.identity == id &&
          widget.accounts.isAvailable(id),
      available: widget.accounts.isAvailable(id),
      missing: widget.accounts.missingCredentialAccountIds.contains(id),
      quota: quota,
    );
  }

  Future<void> _switch(_AccountInfo a) async {
    final label = a.primary ? '切回主账号' : '设为主账号';
    if (!await _confirm(
          context,
          label,
          '将使用账号 ${a.uid} 作为默认账号，原账号会保留。',
          action: '确认切换',
        ) ||
        !mounted)
      return;
    await _run(() => widget.accounts.setPrimary(a.id));
  }

  Widget _identity(_AccountInfo a, {bool small = false, bool detail = false}) {
    final colors = Theme.of(context).colorScheme;
    final profile = widget.profiles[a.id];
    final name = profile?.nickname ?? '账号 ${a.uid}';
    final size = small ? 46.0 : 62.0;
    final status = a.warning;
    final badge = a.primary
        ? '主账号'
        : a.active
        ? '当前使用'
        : null;
    final text = small
        ? (status ?? a.duration)
        : [
            if (!a.available) '登录失效' else if (a.active) '当前使用',
            if (profile?.nickname != null) 'ID ${a.uid}',
          ].join('  ·  ');
    final deleting = _editing && !detail;
    final child = Padding(
      padding: EdgeInsets.symmetric(
        vertical: small ? 16 : 5,
        horizontal: small ? 17 : 3,
      ),
      child: Row(
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: .11),
                  blurRadius: 9,
                  offset: const Offset(0, 3),
                ),
              ],
              border: Border.all(color: colors.surfaceBright, width: 2),
            ),
            child: AccountAvatar(
              signedIn: a.available,
              profile: a.available ? profile : null,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: small ? 16 : 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 7),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .11),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          child: Text(
                            badge,
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (!small && a.active && a.available) ...[
                        const Icon(
                          Icons.circle,
                          size: 7,
                          color: Color(0xff19af7b),
                        ),
                        const SizedBox(width: 5),
                      ],
                      if (small && status != null) ...[
                        Icon(
                          Icons.error_outline,
                          size: 15,
                          color: colors.tertiary,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          text,
                          style: TextStyle(
                            fontSize: 13,
                            color: status != null && small
                                ? colors.tertiary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (!detail)
            Icon(
              deleting
                  ? Icons.remove_circle_outline
                  : Icons.chevron_right_rounded,
              color: deleting ? colors.error : colors.outline,
            ),
        ],
      ),
    );
    if (detail) return child;
    return InkWell(
      key: ValueKey('account-${a.id}'),
      borderRadius: BorderRadius.circular(18),
      onTap: _busy
          ? null
          : () => deleting ? _remove(a.id, a.uid) : _details(a.id),
      child: child,
    );
  }

  Widget _balance(_AccountInfo a, {bool compact = false}) {
    final seconds = a.quota?.remainingSeconds;
    final unverified = seconds == null;
    final status = !a.available ? null : widget.usageStatus?.call(a.id);
    final time = seconds ?? 0;
    final title = !a.available
        ? '登录已失效'
        : unverified
        ? '待查询'
        : time > 0 && time < 60
        ? '$time 秒'
        : null;
    final amountStyle = TextStyle(
      fontSize: compact ? 42 : 48,
      height: 1.25,
      fontWeight: FontWeight.w700,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Coast(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Flexible(
                    child: Text(
                      '可用听时',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (a.available && !unverified)
                    IconButton(
                      tooltip: '刷新听时',
                      iconSize: 18,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 40,
                        height: 36,
                      ),
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _busy ? null : () => _quota(a.id),
                    ),
                ],
              ),
              FractionallySizedBox(
                widthFactor: .65,
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: title != null
                      ? Text(
                          title,
                          style: const TextStyle(
                            fontSize: 29,
                            height: 1.8,
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      : Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${time ~/ 3600}',
                                style: amountStyle,
                              ),
                              const TextSpan(text: ' 小时  '),
                              TextSpan(
                                text:
                                    '${(time % 3600 ~/ 60).toString().padLeft(2, '0')}',
                                style: amountStyle,
                              ),
                              const TextSpan(text: ' 分'),
                            ],
                          ),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              if (!a.available || unverified) ...[
                SizedBox(height: compact ? 6 : 13),
                _Pill(
                  a.missing
                      ? '恢复登录'
                      : !a.available
                      ? '重新登录'
                      : '查询听时',
                  _busy
                      ? null
                      : () {
                          if (!a.available) {
                            _openLogin(recoveryIdentity: a.id);
                          } else {
                            _quota(a.id);
                          }
                        },
                  icon: !a.available ? Icons.key_rounded : Icons.refresh,
                ),
              ],
            ],
          ),
          compact: compact,
        ),
        if (a.missing)
          const _Note('请用原账号和原设备 ID 恢复登录。已有资料、下载和扣时记录均已保留。')
        else if (!a.available)
          const _Note('请重新登录原账号，登录后将恢复播放队列。')
        else ...[
          if (seconds == 0) const _Note('听时已用完，请在官方 App 获取听时。'),
          if (status != null && (compact || status != '无待同步听时')) _Note(status),
        ],
      ],
    );
  }

  Future<void> _details(String id) async {
    if (_busy) return;
    setState(() => _error = null);
    final glass = GlassColorTokens(Theme.of(context).colorScheme);
    Widget content(BuildContext ctx) => ListenableBuilder(
      listenable: _detailsRevision,
      builder: (context, _) {
        final a = _read(id);
        if (a == null) return const SizedBox.shrink();
        final colors = Theme.of(context).colorScheme;
        Future<void> done(Future<void> Function() action) async {
          await action();
          if (ctx.mounted &&
              mounted &&
              _error == null &&
              ModalRoute.of(ctx)?.isCurrent == true) {
            final updated = _read(id);
            if (updated == null ||
                (!a.active || !a.primary) && updated.active && updated.primary)
              Navigator.pop(ctx);
          }
        }

        Widget info(IconData icon, String name, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          child: Row(
            children: [
              Icon(icon, size: 19),
              const SizedBox(width: 10),
              Text(name),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            ],
          ),
        );
        Widget action(
          IconData icon,
          String title,
          VoidCallback tap, {
          Color? color,
        }) => ListTile(
          enabled: !_busy,
          textColor: color,
          iconColor: color,
          leading: Icon(icon, size: 21),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right_rounded, size: 19),
          onTap: tap,
        );
        final checked = a.quota?.checkedAt.toLocal();
        final s = a.quota?.remainingSeconds;
        return PopScope(
          canPop: !_busy,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 9),
              if (!WindowLayout.of(ctx).tablet)
                Container(
                  height: 5,
                  width: 36,
                  decoration: BoxDecoration(
                    color: colors.outlineVariant,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
                child: Row(
                  children: [
                    const SizedBox(width: 48),
                    const Expanded(
                      child: Text(
                        '账号详情',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭账号详情',
                      onPressed: _busy ? null : () => Navigator.maybePop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              if (_busy) const LinearProgressIndicator(),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _identity(a, detail: true),
                      const SizedBox(height: 12),
                      _balance(a, compact: true),
                      if (_error != null) _Note(_error!, error: true),
                      const SizedBox(height: 13),
                      _Group(
                        Column(
                          children: [
                            if (!a.missing)
                              info(
                                Icons.schedule_rounded,
                                '上次查询',
                                checked == null
                                    ? '未核验'
                                    : checked.toString().split('.').first,
                              ),
                            info(Icons.phone_iphone_rounded, '登录设备', a.device),
                            if (a.available && s != null)
                              info(
                                Icons.headphones_rounded,
                                '剩余听时',
                                '${s ~/ 3600} 小时 ${s % 3600 ~/ 60} 分 ${s % 60} 秒',
                              ),
                            if (!a.missing)
                              info(Icons.event_outlined, '有效期', '服务端未提供'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 13),
                      _Group(
                        Column(
                          children: [
                            if (a.available && (!a.primary || !a.active))
                              action(
                                Icons.swap_horiz_rounded,
                                a.primary ? '切回主账号' : '设为主账号',
                                () => done(() => _switch(a)),
                                color: colors.primary,
                              ),
                            if (!a.missing)
                              action(
                                Icons.key_rounded,
                                '更新登录',
                                () => _openLogin(recoveryIdentity: a.id),
                              ),
                            action(
                              Icons.delete_outline_rounded,
                              '移除账号',
                              () => done(() => _remove(id, a.uid)),
                              color: colors.error,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (WindowLayout.of(context).tablet) {
      await showXmGlassDialog<void>(
        context: context,
        builder: (ctx) => XmGlassDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 22,
          ),
          child: SizedBox(width: 414, child: content(ctx)),
        ),
      );
    } else {
      await showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        elevation: 0,
        barrierColor: glass.scrim,
        sheetAnimationStyle: GlassAnimation.panel(context),
        builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .9,
          ),
          child: XmGlassSurface(
            level: GlassLevel.overlay,
            radius: GlassRadius.panel,
            child: SafeArea(top: false, child: content(ctx)),
          ),
        ),
      );
    }
    if (mounted && _error != null) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    _viewKey = _accountViewKey();
    final accounts = widget.accounts;
    final ids = {
      ...accounts.accountIds,
      ...accounts.missingCredentialAccountIds,
    };
    final rows = ids.map(_read).whereType<_AccountInfo>().toList();
    if (rows.isEmpty)
      return _LoginPage(accounts: accounts, onSuccess: _signedIn);
    final main = rows.firstWhere((a) => a.primary, orElse: () => rows.first);
    final others = rows.where((a) => a != main).toList();
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _identity(main),
        const SizedBox(height: 16),
        _balance(main),
        if (_error != null && ModalRoute.isCurrentOf(context) != false)
          _Note(_error!, error: true),
        if (_busy) const LinearProgressIndicator(),
        if (!main.active && main.primary && main.available)
          TextButton.icon(
            onPressed: _busy ? null : () => _switch(main),
            icon: const Icon(Icons.swap_horiz),
            label: const Text('切回主账号'),
          ),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: AdaptiveText(
                '其他账号',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            TextButton.icon(
              onPressed: _busy ? null : () => _openLogin(),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
              ),
              icon: const Icon(Icons.add_rounded, size: 19),
              label: const Text('添加账号'),
            ),
          ],
        ),
        const SizedBox(height: 7),
        if (others.isNotEmpty) ...[
          _Group(
            Column(
              children: [
                for (final a in others) ...[
                  if (a != others.first) const Divider(height: 1, indent: 76),
                  _identity(a, small: true),
                ],
              ],
            ),
          ),
          _Note(_editing ? '选择要移除的账号，已有扣时记录会保留。' : '轻点账号可查看听时或切换主账号'),
        ] else
          const _Note('添加其他账号后可在这里切换。'),
      ],
    );
    return PopScope(
      canPop: !_busy,
      child: _AccountFrame(
        title: '账号管理',
        action: TextButton(
          onPressed: _busy ? null : () => setState(() => _editing = !_editing),
          child: Text(_editing ? '完成' : '管理'),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final wide =
                WindowLayout.of(context).tablet &&
                box.maxWidth >= 680 &&
                MediaQuery.textScalerOf(context).scale(16) < 23;
            if (wide)
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: 30),
                  Expanded(child: right),
                ],
              );
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  children: [left, const SizedBox(height: 21), right],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AccountInfo {
  const _AccountInfo({
    required this.id,
    required this.uid,
    required this.device,
    required this.primary,
    required this.active,
    required this.missing,
    required this.available,
    required this.quota,
  });
  final String id, uid, device;
  final bool primary, active, missing, available;
  final Quota? quota;
  String? get warning => available ? null : '登录失效';
  String get duration {
    final s = quota?.remainingSeconds;
    if (s == null) return '听时待查询';
    if (s < 60) return '可用 $s 秒';
    return '可用 ${s ~/ 3600} 小时 ${s % 3600 ~/ 60} 分';
  }
}
