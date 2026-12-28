import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/api/xmly_login.dart';
import 'package:xmgo/common/theme.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/pages/account_page.dart';
import 'package:xmgo/services/account_profiles.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

import 'support/account_response.dart';

class _Storage extends Fake implements AppStorage {
  @override
  final String directory = '/unused';
  @override
  final state = <String, dynamic>{
    'accounts': <String, dynamic>{},
    'downloads': [],
    'settings': <String, dynamic>{},
    'credentialCleanup': <String>[],
  };
  @override
  Future<void> transaction(void Function(Map<String, dynamic>) update) async =>
      update(state);
}

class _Secrets implements CredentialStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _Client extends XmlyClient {
  _Client(Credentials value)
    : super(credentials: value, dio: accountResponse(401));
  Future<void> expire() async {
    await super.request('GET', XmlyClient.mobile, '/mobile/v1/album/track/v2');
  }

  int minutes = 206;
  @override
  void attachUrlCache(String directory) {}
  @override
  Future<void> flushUrlCache() async {}
  @override
  Future<Quota> queryQuota() async {
    return Quota(
      remainingSeconds: minutes * 60,
      newDevice: false,
      checkedAt: DateTime(2026, 12, 15, 9, 38),
    );
  }

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String origin,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? data,
    bool account = true,
    bool signed = false,
    bool form = false,
  }) async {
    final uid = credentials!.uid;
    if (method == 'GET' && path.contains('/homePage/')) {
      return {
        'uid': uid,
        'ret': 0,
        'nickname': switch (uid) {
          '28640195' => '林间听风',
          '61530278' => '海盐汽水',
          '95204372' => '落日橘子',
          _ => '云上听书',
        },
      };
    }
    throw StateError('Unexpected request');
  }
}

// Only the UI transitions are exercised. No real SMS, WebView or network.
class _Sms extends Fake implements XmlyLogin {
  int sends = 0;
  String? renewalDevice;
  @override
  Map<String, dynamic> config() => {'captcha_id': 'fixture'};
  @override
  int smsCooldownSeconds(String mobile) => sends == 0 ? 0 : 123;
  @override
  Future<Map<String, dynamic>> sendSms(
    String mobile,
    Map<String, dynamic> geetest, {
    String deviceId = '',
  }) async {
    sends++;
    renewalDevice = deviceId;
    return {'challenge_id': 'demo'};
  }

  @override
  Future<Credentials> verifySms(String challengeId, String code) async {
    if (code != '1234')
      throw const XmlyException('sms_verify_rejected', 'invalid');
    return Credentials(
      token: '28640195&fixture',
      deviceId: renewalDevice?.isNotEmpty == true
          ? renewalDevice!
          : 'new-device',
    );
  }

  @override
  void clear() {}
  @override
  void close() {}
}

class _SmsAccounts extends AccountService {
  _SmsAccounts({required super.storage, required super.secrets})
    : super(clientFactory: _Client.new, quiesceForRestore: () async {});
  final _mock = _Sms();
  @override
  _Sms get smsLogin => _mock;
}

class _Fixture {
  _Fixture({this.sms = false});
  final bool sms;
  final storage = _Storage();
  final secrets = _Secrets();
  late final AccountService accounts = sms
      ? _SmsAccounts(storage: storage, secrets: secrets)
      : AccountService(
          storage: storage,
          secrets: secrets,
          clientFactory: _Client.new,
          quiesce: () async {},
          settle: () async {},
        );
  late final profiles = AccountProfiles(accounts);
  final updates = ChangeNotifier();
  _Client get main => accounts.activeClient! as _Client;
  Map record(String id) => storage.state['accounts'][id] as Map;

  Future<void> start({int count = 3}) async {
    await accounts.load();
    for (final uid in ['28640195', '61530278', '95204372'].take(count)) {
      await accounts.commit(
        Credentials(token: '$uid&fixture', deviceId: 'fixture82CF'),
        makePrimary: false,
      );
    }
    if (count >= 2) {
      final second = accounts.clientFor(accounts.accountIds[1]) as _Client;
      second.minutes = 78;
      record(second.identity)['quota'] = (await second.queryQuota()).toJson();
    }
  }

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(402, 874),
    Brightness brightness = Brightness.light,
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = const FakeViewPadding(top: 45, bottom: 24);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      profiles.dispose();
      updates.dispose();
      await accounts.close(preserveState: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: getThemeData(
          seedColor: const Color(AppAppearance.defaultSeedColor),
          brightness: brightness,
        ).copyWith(platform: TargetPlatform.iOS),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: AccountPage(
          accounts: accounts,
          profiles: profiles,
          storage: storage,
          updates: updates,
          onChanged: updates.notifyListeners,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String title) async {
  final target = find.text(title).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('账号失效后自动更新当前使用标记和缓存听时', (tester) async {
    final f = _Fixture(sms: true);
    await f.start(count: 1);
    await f.show(tester);
    expect(find.textContaining('当前使用'), findsOneWidget);
    final rejected = expectLater(
      f.main.expire(),
      throwsA(
        isA<XmlyException>().having((e) => e.code, 'code', 'login_expired'),
      ),
    );
    await tester.pumpAndSettle();
    await rejected;
    await tester.pumpAndSettle();
    expect(find.textContaining('当前使用'), findsNothing);
    expect(find.text('登录已失效'), findsOneWidget);
    expect(find.byTooltip('刷新听时'), findsNothing);
    final original = f.main;
    await _tap(tester, '重新登录');
    expect(find.text('短信登录'), findsOneWidget);
    final sms = (f.accounts as _SmsAccounts).smsLogin;
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    await tester.enterText(find.byType(TextField), '100000');
    await tester.tap(find.text('获取验证码'));
    await tester.idle();
    nav.pop(<String, dynamic>{});
    await tester.pumpAndSettle();
    await _tap(tester, '发送短信');
    expect(sms.renewalDevice, original.credentials!.deviceId);
    await tester.enterText(find.byType(TextField), '1234');
    await _tap(tester, '验证并登录');
    expect(f.accounts.accountIds, [original.identity]);
    expect(f.main, isNot(same(original)));
    expect(f.main.accountAvailable, isTrue);
    expect(find.text('登录已失效'), findsNothing);
    expect(find.textContaining('当前使用'), findsOneWidget);
  });

  testWidgets(
    'first login validates locally, retains fields and commits a verified account',
    (tester) async {
      final f = _Fixture();
      await f.start(count: 0);
      await f.show(tester);
      expect(find.text('账号登录'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '12');
      await _tap(tester, '获取验证码');
      expect(find.textContaining('请输入有效手机号'), findsOneWidget);
      await _tap(tester, 'Cookie 登录');
      await tester.enterText(find.byType(TextField), 'invalid');
      await _tap(tester, '核验并登录');
      expect(find.textContaining('登录信息格式不正确'), findsOneWidget);
      expect(f.accounts.accountIds, isEmpty);
      await _tap(tester, '短信登录');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '12',
      );
      await _tap(tester, 'Cookie 登录');
      await tester.enterText(
        find.byType(TextField),
        '1&_token=28640195&fixture; 1&_device=android&fixture82CF&3.4.10;',
      );
      await _tap(tester, '核验并登录');
      expect(find.text('账号管理'), findsOneWidget);
      expect(find.text('检查更新'), findsNothing);
      expect(find.text('领取听时'), findsNothing);
      expect(find.text('自动领取听时'), findsNothing);
      expect(find.text('林间听风'), findsOneWidget);
    },
  );
  testWidgets(
    'detail refresh targets the selected account and switching requires confirmation',
    (tester) async {
      final f = _Fixture();
      await f.start();
      await f.show(tester);
      final first = f.main;
      final second = f.accounts.clientFor(f.accounts.accountIds[1]) as _Client;
      await _tap(tester, '海盐汽水');
      second.minutes = 138;
      await tester.tap(find.byTooltip('刷新听时').last);
      await tester.pumpAndSettle();
      expect(find.text('2 小时 18 分 0 秒'), findsOneWidget);
      expect(first.minutes, 206);
      await _tap(tester, '设为主账号');
      await _tap(tester, '取消');
      expect(f.main, first);
      await _tap(tester, '设为主账号');
      await _tap(tester, '确认切换');
      expect(f.main, second);
      expect(find.text('账号详情'), findsNothing);
    },
  );
  for (final loggedIn in [true, false]) {
    testWidgets(
      'compact, tablet, split view and large text with signedIn=$loggedIn',
      (tester) async {
        final f = _Fixture();
        await f.start(count: loggedIn ? 3 : 0);
        await f.show(
          tester,
          size: const Size(320, 640),
          scale: 1.65,
          brightness: Brightness.dark,
        );
        expect(tester.takeException(), isNull);
        await _tap(tester, loggedIn ? '海盐汽水' : 'Cookie 登录');
        for (final size in [
          const Size(844, 390),
          const Size(820, 1180),
          const Size(1194, 834),
          const Size(375, 700),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$size');
        }
        if (!loggedIn) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 270);
          await tester.pumpAndSettle();
          await _tap(tester, '核验并登录');
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets('removal closes detail, retains ledger and falls back to login', (
    tester,
  ) async {
    final f = _Fixture();
    await f.start(count: 1);
    await f.show(tester);
    final id = f.main.identity;
    await _tap(tester, '林间听风');
    await _tap(tester, '移除账号');
    await _tap(tester, '取消');
    expect(f.accounts.accountIds, [id]);
    await _tap(tester, '移除账号');
    await _tap(tester, '移除');
    expect(find.text('账号详情'), findsNothing);
    expect(find.text('账号登录'), findsOneWidget);
    expect(f.record(id)['archived'], true);
    expect(f.record(id)['ledger'], isA<Map>());
    expect(f.record(id).containsKey('credentialRef'), isFalse);
  });
  testWidgets(
    'adding a secondary account leaves the primary selected and edit can remove it',
    (tester) async {
      final f = _Fixture();
      await f.start(count: 1);
      await f.show(tester);
      final main = f.main;
      await _tap(tester, '添加账号');
      await _tap(tester, 'Cookie 登录');
      await tester.enterText(
        find.byType(TextField),
        '1&_token=61530278&fixture; 1&_device=android&secondDevice&3.4.10;',
      );
      await _tap(tester, '设为主账号');
      await _tap(tester, '核验并登录');
      expect(find.text('海盐汽水'), findsOneWidget);
      expect(f.main, main);
      await _tap(tester, '管理');
      await _tap(tester, '海盐汽水');
      await _tap(tester, '移除');
      expect(f.accounts.accountIds, [main.identity]);
      expect(find.text('管理'), findsOneWidget);
    },
  );
  testWidgets('iPad detail reads refreshed balance on query', (tester) async {
    final f = _Fixture();
    await f.start();
    f.record(f.main.identity).remove('quota');
    await f.show(tester, size: const Size(820, 1180));
    expect(tester.getTopLeft(find.text('其他账号')).dx, greaterThan(410));
    await _tap(tester, '查询听时');
    await _tap(tester, '林间听风');
    expect(find.text('3 小时 26 分 0 秒'), findsOneWidget);
    f.main.minutes = 31;
    await tester.tap(find.byTooltip('刷新听时').last);
    await tester.pumpAndSettle();
    expect(find.text('0 小时 31 分 0 秒'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭账号详情'));
    await tester.pumpAndSettle();
    expect(find.text('账号详情'), findsNothing);
  });
  testWidgets('SMS recovery requires an exact device match', (tester) async {
    final f = _Fixture();
    await f.start(count: 1);
    await f.accounts.close(preserveState: true);
    final recovered = _Fixture(sms: true);
    recovered.storage.state.addAll(f.storage.state);
    await recovered.start(count: 0);
    await recovered.show(tester);
    await _tap(tester, '恢复登录');
    await _tap(tester, '用原设备 ID 恢复短信登录');
    final field = find.byKey(const ValueKey('recoveryDevice'));
    for (final id in ['wrong', 'fixture82CF']) {
      await tester.enterText(field, id);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('短信登录'), id == 'wrong' ? findsNothing : findsOneWidget);
    }
    expect(recovered.accounts.accountIds, isEmpty);
  });
  testWidgets('missing login only allows recovering the same identity', (
    tester,
  ) async {
    final f = _Fixture();
    await f.start(count: 1);
    final id = f.main.identity;
    await f.accounts.close(preserveState: true);
    f.secrets.values.clear();
    final reloaded = _Fixture();
    reloaded.storage.state.addAll(f.storage.state);
    await reloaded.start(count: 0);
    await reloaded.show(tester);
    expect(find.text('登录已失效'), findsOneWidget);
    await _tap(tester, '恢复登录');
    expect(find.text('短信登录'), findsNothing);
    await tester.enterText(
      find.byType(TextField),
      '1&_token=61530278&fixture; 1&_device=android&fixture82CF&3.4.10;',
    );
    await _tap(tester, '核验并恢复');
    expect(find.textContaining('其他账号不能恢复'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      '1&_token=28640195&fixture; 1&_device=android&fixture82CF&3.4.10;',
    );
    await _tap(tester, '核验并恢复');
    expect(reloaded.main.identity, id);
    expect(find.text('林间听风'), findsOneWidget);
    expect(reloaded.accounts.missingCredentialAccountIds, isEmpty);
  });

  testWidgets(
    'SMS waits for send confirmation, retains a challenge across tabs and accepts a four-digit code',
    (tester) async {
      final f = _Fixture(sms: true);
      await f.start(count: 0);
      await f.show(tester);
      final service = f.accounts as _SmsAccounts;
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      await tester.enterText(find.byType(TextField), '100000');
      Future<void> presentConfirmation() async {
        await tester.tap(find.text('获取验证码'));
        await tester.idle();
        // Finish the test route before Flutter mounts any platform views.
        expect(nav.canPop(), isTrue);
        nav.pop(<String, dynamic>{});
        await tester.pumpAndSettle();
        expect(find.textContaining('向尾号'), findsOneWidget);
      }

      await presentConfirmation();
      await _tap(tester, '取消');
      expect(service.smsLogin.sends, 0);
      await presentConfirmation();
      await _tap(tester, '发送短信');
      expect(service.smsLogin.sends, 1);
      expect(find.text('123 秒后重发'), findsOneWidget);
      await _tap(tester, 'Cookie 登录');
      await _tap(tester, '短信登录');
      await tester.enterText(find.byType(TextField), '1111');
      await _tap(tester, '验证并登录');
      expect(find.textContaining('验证码未通过'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '1234');
      await _tap(tester, '验证并登录');
      expect(find.text('林间听风'), findsOneWidget);
      expect(service.smsLogin.sends, 1);
    },
  );
}
