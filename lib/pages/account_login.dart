part of 'account_page.dart';

/// A new login owns its own route. First sign-in stays in the settings route.
Future<bool> openAccountLogin(
  BuildContext context,
  AccountService accounts, {
  String? recoveryIdentity,
}) async {
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          settings: const RouteSettings(name: '/settings/account/login'),
          builder: (routeContext) => _LoginPage(
            accounts: accounts,
            recoveryIdentity: recoveryIdentity,
            onSuccess: () => Navigator.pop(routeContext, true),
          ),
        ),
      ) ??
      false;
}

Future<void> _commitLogin(
  BuildContext context,
  AccountService accounts,
  Credentials candidate,
  bool primary,
  String? identity,
  VoidCallback success,
) async {
  final separate = identity == null && accounts.needsSeparateLogin(candidate);
  if (separate &&
      (!await _confirm(
            context,
            '单独添加新登录？',
            '同一账号有待恢复记录，设备标识不同。单独添加会保留原记录、队列和听时账本，不会合并或转移。要恢复原记录，请取消并选择「恢复登录」。',
            action: '单独添加',
          ) ||
          !context.mounted))
    return;
  await accounts.commit(
    candidate,
    makePrimary: primary,
    recoveryIdentity: identity,
    separateLoginConfirmed: separate,
  );
  if (context.mounted) success();
}

class _LoginPage extends StatefulWidget {
  const _LoginPage({
    required this.accounts,
    required this.onSuccess,
    this.recoveryIdentity,
  });
  final AccountService accounts;
  final VoidCallback onSuccess;
  final String? recoveryIdentity;
  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<_LoginPage> {
  bool _cookie = false, _busy = false;
  String? _verifiedDevice;
  bool _wrongDevice = false, _showDevice = false;
  void _lock(bool value) {
    if (mounted) setState(() => _busy = value);
  }

  void _select(bool cookie) {
    if (_busy || _cookie == cookie) return;
    FocusScope.of(context).unfocus();
    setState(() => _cookie = cookie);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final identity = widget.recoveryIdentity;
    final recovery = identity != null;
    final recoveryDevice = identity == null
        ? null
        : widget.accounts.recoveryDevice(identity) ?? _verifiedDevice;
    final cookieOnly = identity != null && recoveryDevice == null;
    final showCookie = cookieOnly || _cookie;
    final hasAccounts =
        widget.accounts.accountIds.isNotEmpty ||
        widget.accounts.missingCredentialAccountIds.isNotEmpty;
    Widget tab(bool cookie, String title, IconData icon) {
      final selected = cookie == showCookie;
      final color = selected ? colors.primary : colors.onSurfaceVariant;
      return Expanded(
        child: Semantics(
          selected: selected,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            elevation: 0,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: _busy ? null : () => _select(cookie),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: color),
                    const SizedBox(width: 6),
                    Flexible(
                      child: AdaptiveText(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          color: color,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_busy,
      child: _AccountFrame(
        title: recovery
            ? '恢复账号登录'
            : hasAccounts
            ? '添加账号'
            : '账号登录',
        maxWidth: 408,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Coast(
              FractionallySizedBox(
                widthFactor: .62,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(11),
                            color: const Color(0xffcd2455),
                          ),
                          child: const Icon(
                            Icons.graphic_eq_rounded,
                            color: Colors.white,
                            size: 23,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: AdaptiveText(
                            'XMGO',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      recovery ? '恢复原账号' : '登录喜马拉雅',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text('管理账号，查看可用听时', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            _Group(
              Padding(
                padding: const EdgeInsets.fromLTRB(7, 7, 7, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (cookieOnly) ...[
                      const _Note(
                        '未能核对原设备。请用原 Cookie 恢复，或输入原设备 ID 开启短信恢复。若没有原信息，可返回添加新登录，原记录不会合并。',
                      ),
                      if (!_showDevice)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _showDevice = true),
                          child: const Text('用原设备 ID 恢复短信登录'),
                        )
                      else
                        TextField(
                          key: const ValueKey('recoveryDevice'),
                          textInputAction: TextInputAction.done,
                          autofocus: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: '输入原设备 ID 后点完成',
                            errorText: _wrongDevice ? '与原账号不匹配' : null,
                          ),
                          onSubmitted: (value) {
                            if (_busy) return;
                            final valid = widget.accounts.matchesOriginalDevice(
                              identity,
                              value.trim(),
                            );
                            setState(() {
                              _wrongDevice = !valid;
                              if (valid) _verifiedDevice = value.trim();
                            });
                          },
                        ),
                    ] else if (recovery)
                      const _Note('已核对原设备，请使用原账号登录。恢复后保留原账号资料和听时账本。'),
                    if (!cookieOnly)
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            tab(
                              false,
                              '短信登录',
                              Icons.chat_bubble_outline_rounded,
                            ),
                            tab(true, 'Cookie 登录', Icons.key_rounded),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(11, 18, 11, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!cookieOnly)
                            Offstage(
                              offstage: showCookie,
                              child: ExcludeFocus(
                                excluding: showCookie,
                                child: _SmsForm(
                                  accounts: widget.accounts,
                                  dataDirectory:
                                      widget.accounts.storage.directory,
                                  login: widget.accounts.smsLogin,
                                  recoveryDevice: recoveryDevice,
                                  recoveryIdentity: identity,
                                  onSuccess: widget.onSuccess,
                                  lock: _lock,
                                  showPrimary: hasAccounts && !recovery,
                                ),
                              ),
                            ),
                          Offstage(
                            offstage: !showCookie,
                            child: ExcludeFocus(
                              excluding: !showCookie,
                              child: _CookieForm(
                                accounts: widget.accounts,
                                recoveryIdentity: widget.recoveryIdentity,
                                onSuccess: widget.onSuccess,
                                lock: _lock,
                                showPrimary: hasAccounts && !recovery,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 15),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.shield_outlined,
                  color: colors.onSurfaceVariant,
                  size: 16,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    '核验成功后才会保存登录信息',
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CookieForm extends StatefulWidget {
  const _CookieForm({
    required this.accounts,
    this.recoveryIdentity,
    required this.onSuccess,
    required this.lock,
    required this.showPrimary,
  });
  final AccountService accounts;
  final String? recoveryIdentity;
  final VoidCallback onSuccess;
  final ValueChanged<bool> lock;
  final bool showPrimary;
  @override
  State<_CookieForm> createState() => _CookieFormState();
}

class _CookieFormState extends State<_CookieForm> {
  final _cookie = TextEditingController();
  bool _primary = true, _busy = false;
  String? _error;
  bool _switchBlocked = false;

  @override
  void dispose() {
    _cookie.clear();
    _cookie.dispose();
    super.dispose();
  }

  Future<void> _save() {
    return AppLog.instance.runWithErrorScope(() async {
      if (_busy) return;
      FocusScope.of(context).unfocus();
      widget.lock(true);
      setState(() {
        _busy = true;
        _error = null;
        _switchBlocked = false;
      });
      try {
        final candidate = Credentials.parse(_cookie.text);
        if (!mounted) return;
        await _commitLogin(
          context,
          widget.accounts,
          candidate,
          _primary,
          widget.recoveryIdentity,
          widget.onSuccess,
        );
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            _error = _accountError(error);
            _switchBlocked =
                error is AccountException && error.code == 'unsettled' ||
                error is XmlyException && error.code == 'usage_uncertain';
          });
      } finally {
        if (mounted) widget.lock(false);
        if (mounted)
          setState(() {
            _busy = false;
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final recovery = widget.recoveryIdentity != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('登录 Cookie', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        TextField(
          controller: _cookie,
          enabled: !_busy,
          minLines: 4,
          maxLines: 8,
          keyboardType: TextInputType.multiline,
          autocorrect: false,
          enableSuggestions: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          enableIMEPersonalizedLearning: false,
          inputFormatters: [LengthLimitingTextInputFormatter(65536)],
          decoration: InputDecoration(
            hintText: '粘贴 Cookie 或请求头',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
          ),
        ),
        _Note(
          recovery
              ? '使用原账号和原设备 ID。恢复后保留主账号选择，结果未知的扣时仍需核对。'
              : '请保留原设备 ID，支持多行 Cookie 和请求头。',
        ),
        if (!recovery && widget.showPrimary)
          _PrimarySwitch(
            _primary,
            _busy ? null : (v) => setState(() => _primary = v),
          ),
        if (_error != null) _Note(_error!, error: true),
        if (_switchBlocked && !recovery) const _Note('仅添加新账号时，可关闭“设为主账号”后重试。'),
        const SizedBox(height: 16),
        _Pill(
          _busy
              ? '正在核验…'
              : recovery
              ? '核验并恢复'
              : '核验并登录',
          _busy ? null : _save,
          fill: true,
        ),
      ],
    );
  }
}

class _PrimarySwitch extends StatelessWidget {
  const _PrimarySwitch(this.value, this.changed);
  final bool value;
  final ValueChanged<bool>? changed;
  @override
  Widget build(BuildContext context) => SwitchListTile.adaptive(
    controlAffinity: ListTileControlAffinity.trailing,
    contentPadding: EdgeInsets.zero,
    title: const Text('设为主账号'),
    value: value,
    onChanged: changed,
    activeTrackColor: Theme.of(context).colorScheme.primary,
  );
}

class _SmsForm extends StatefulWidget {
  const _SmsForm({
    required this.accounts,
    required this.login,
    required this.recoveryDevice,
    required this.recoveryIdentity,
    required this.dataDirectory,
    required this.onSuccess,
    required this.lock,
    required this.showPrimary,
  });
  final AccountService accounts;
  final XmlyLogin login;
  final String? recoveryDevice;
  final String? recoveryIdentity;
  final String dataDirectory;
  final VoidCallback onSuccess;
  final ValueChanged<bool> lock;
  final bool showPrimary;
  @override
  State<_SmsForm> createState() => _SmsFormState();
}

class _SmsFormState extends State<_SmsForm> {
  XmlyLogin get _login {
    return widget.login;
  }

  final _phone = TextEditingController(), _code = TextEditingController();
  final _watch = Stopwatch()..start();
  Timer? _timer;
  Duration _expiresAt = Duration.zero;
  String? _challenge, _error;
  Credentials? _candidate;
  bool _busy = false, _committing = false, _primary = true;
  bool _switchBlocked = false;

  int get _cooldown {
    return _login.smsCooldownSeconds(_phone.text.trim());
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _candidate != null || _phone.text.isEmpty) return;
      if (_challenge != null && _watch.elapsed >= _expiresAt && !_committing) {
        _login.clear();
        _challenge = null;
        _code.clear();
        _error = '短信验证已过期，请重新发送。';
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _login.clear();
    _watch.stop();
    _challenge = null;
    _candidate = null;
    _phone.clear();
    _code.clear();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() {
    return AppLog.instance.runWithErrorScope(() async {
      if (_busy || _candidate != null || _cooldown > 0) return;
      final mobile = _phone.text.trim();
      if (!RegExp(r'^\+?[0-9]{6,18}$').hasMatch(mobile)) {
        setState(() {
          _error = '请输入有效手机号（6–18 位数字，可含国际区号 +）。';
        });
        return;
      }
      FocusScope.of(context).unfocus();
      widget.lock(true);
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final geetest = await GeetestDialog.show(
          context,
          captchaId: _login.config()['captcha_id'] as String,
          dataDirectory: widget.dataDirectory,
        );
        if (!mounted || geetest == null) return;
        if (!await _confirm(
              context,
              '发送短信',
              '向尾号 ${mobile.substring(mobile.length - 4)} 的手机号发送登录验证码？180 秒内不可重发。',
              action: '发送短信',
            ) ||
            !mounted)
          return;
        // Keep the current code usable until the replacement send is confirmed.
        _login.clear();
        _challenge = null;
        _code.clear();
        final identity = widget.recoveryIdentity;
        final device = identity == null ? '' : widget.recoveryDevice;
        if (device == null ||
            (identity != null &&
                !widget.accounts.matchesOriginalDevice(identity, device))) {
          throw const AccountException('credential_missing', '请恢复原账号登录');
        }
        final response = await _login.sendSms(
          mobile,
          geetest,
          deviceId: device,
        );
        if (!mounted) return;
        _challenge = response['challenge_id'] as String;
        _expiresAt = _watch.elapsed + const Duration(seconds: 600);
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            _error = _accountError(error);
          });
      } finally {
        if (mounted) widget.lock(false);
        if (mounted)
          setState(() {
            _busy = false;
          });
      }
    });
  }

  Future<void> _verify() {
    return AppLog.instance.runWithErrorScope(() async {
      final challenge = _challenge;
      if (_busy || (_candidate == null && challenge == null)) return;
      FocusScope.of(context).unfocus();
      widget.lock(true);
      setState(() {
        _busy = true;
        _error = null;
        _switchBlocked = false;
      });
      try {
        var candidate = _candidate;
        if (candidate == null) {
          candidate = await _login.verifySms(challenge!, _code.text.trim());
          if (!mounted) return;
          _candidate = candidate;
          _code.clear();
          _phone.clear();
          _challenge = null;
        }
        setState(() {
          _committing = true;
        });
        if (!mounted) return;
        await _commitLogin(
          context,
          widget.accounts,
          candidate,
          _primary,
          widget.recoveryIdentity,
          widget.onSuccess,
        );
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            _error = _accountError(error);
            _switchBlocked =
                error is AccountException && error.code == 'unsettled' ||
                error is XmlyException && error.code == 'usage_uncertain';
            if (error is AccountException &&
                error.code == 'credential_mismatch') {
              _candidate = null;
              _error = '请使用原账号的手机号重新登录。';
            }
            if (error is XmlyException &&
                [
                  'challenge_invalid',
                  'challenge_expired',
                ].contains(error.code)) {
              _challenge = null;
              _code.clear();
            }
          });
      } finally {
        if (mounted) widget.lock(false);
        if (mounted)
          setState(() {
            _busy = false;
            _committing = false;
          });
      }
    });
  }

  void _editPhone() {
    if (_busy) return;
    _login.clear();
    _code.clear();
    setState(() {
      _challenge = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cooldown = _cooldown;
    final send = _busy || cooldown > 0 ? null : _send;
    final verifying = _candidate != null || _challenge != null;
    final mobile = _phone.text.trim();
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_candidate != null)
          const _Note('短信已验证，可直接重试登录，无需重新发送短信。')
        else if (_challenge == null) ...[
          const Text('手机号', style: TextStyle(fontWeight: FontWeight.w600)),
          TextField(
            controller: _phone,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.phone,
            inputFormatters: [LengthLimitingTextInputFormatter(19)],
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
            decoration: InputDecoration(
              hintText: '请输入手机号',
              hintStyle: TextStyle(
                fontSize: 16,
                color: colors.onSurfaceVariant,
              ),
              suffixIcon: mobile.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空手机号',
                      onPressed: _busy ? null : () => setState(_phone.clear),
                      icon: const Icon(Icons.cancel_outlined, size: 18),
                    ),
              border: const UnderlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: send,
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            child: Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 19,
                  color: colors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '安全验证',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 19),
              ],
            ),
          ),
        ] else ...[
          const Text('短信验证码', style: TextStyle(fontWeight: FontWeight.w600)),
          Row(
            children: [
              Expanded(
                child: Text(
                  '已发送至尾号 ${mobile.substring(mobile.length - 4)}',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _editPhone,
                child: const Text('修改'),
              ),
            ],
          ),
          TextField(
            controller: _code,
            enabled: !_busy,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            style: const TextStyle(
              letterSpacing: 5,
              fontSize: 21,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
            decoration: InputDecoration(
              hintText: '输入验证码',
              hintStyle: TextStyle(
                fontSize: 15,
                letterSpacing: 0,
                color: colors.onSurfaceVariant,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('10 分钟内有效，最多尝试 5 次', style: TextStyle(fontSize: 12)),
              TextButton(
                onPressed: send,
                child: Text(cooldown > 0 ? '$cooldown 秒后重发' : '重新发送'),
              ),
            ],
          ),
        ],
        if (widget.showPrimary)
          _PrimarySwitch(
            _primary,
            _busy ? null : (v) => setState(() => _primary = v),
          ),
        if (_error != null) _Note(_error!, error: true),
        if (_switchBlocked) const _Note('仅添加新账号时，可关闭“设为主账号”后重试，无需重新发送短信。'),
        const SizedBox(height: 15),
        _Pill(
          _busy
              ? '正在验证…'
              : verifying
              ? '验证并登录'
              : cooldown > 0
              ? '$cooldown 秒后重发'
              : '获取验证码',
          verifying ? (_busy ? null : _verify) : send,
          fill: true,
        ),
        if (!verifying) const Center(child: _Note('安全验证通过后，由你确认发送短信')),
      ],
    );
  }
}
