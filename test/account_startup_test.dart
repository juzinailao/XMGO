import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

class _Vault implements CredentialStore {
  final values = <String, String>{};
  final reads = <String>[];
  final deleted = <String>[];
  bool unavailable = false;

  @override
  Future<String?> read(String key) async {
    reads.add(key);
    if (unavailable) throw StateError('locked');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    deleted.add(key);
    values.remove(key);
  }
}

class _LocalClient extends XmlyClient {
  _LocalClient(Credentials value) : super(credentials: value);
  @override
  Future<Quota> queryQuota() async => Quota(
    remainingSeconds: 900,
    newDevice: false,
    checkedAt: DateTime.utc(2026),
  );
}

void main() {
  final first = Credentials(token: '101&fixture', deviceId: 'first');
  final second = Credentials(token: '102&fixture', deviceId: 'second');
  late Directory folder;
  late AppStorage storage;
  late AccountService accounts;
  late _Vault vault;
  _Vault? devices;

  Map record(Credentials c) =>
      (storage.state['accounts'] as Map)[c.identity] as Map;

  Future<void> open() async {
    storage = await AppStorage.open(folder.path);
    accounts = AccountService(
      storage: storage,
      secrets: vault,
      deviceStore: devices,
      mobileContainer: true,
      quiesceForRestore: () async {},
      quiesce: () async {},
      settle: () async {},
      clientFactory: _LocalClient.new,
    );
    await accounts.load();
  }

  Future<void> close() async {
    await accounts.close(preserveState: true);
    await storage.close();
  }

  Future<void> restart({bool moved = false}) async {
    await close();
    if (moved) folder = await folder.rename('${folder.path}-moved');
    vault.reads.clear();
    await open();
  }

  Future<void> changeRef(Object? replacement) => storage.transaction((s) {
    (s['accounts'] as Map)[first.identity]['credentialRef'] = replacement;
  });

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('xmgo-account-startup-');
    vault = _Vault();
    await open();
    addTearDown(() async {
      await close();
      await folder.delete(recursive: true);
    });
    await accounts.commit(first);
    await storage.transaction((s) {
      s['library'] = {
        first.identity: {
          'bookmarks': [1],
        },
      };
      s['queue'] = {'index': 3};
      s['downloads'] = [
        {'id': 'local'},
      ];
      s['officialProgress'] = {
        first.identity: {'episode': 12},
      };
    });
  });

  test(
    'same folder and same build restore a valid account on cold start',
    () async {
      await restart();
      expect(accounts.activeClient?.identity, first.identity);
      expect(vault.reads, [record(first)['credentialRef']]);
    },
  );

  test(
    'moving the application container preserves the original account',
    () async {
      final before = jsonEncode(storage.state);
      await restart(moved: true);
      expect(accounts.activeClient?.identity, first.identity);
      expect(jsonEncode(storage.state), before);
      expect(vault.deleted, isEmpty);
    },
  );

  test(
    'one invalid reference at normal restart cannot block other accounts',
    () async {
      await accounts.commit(second, makePrimary: false);
      await changeRef('broken');
      final before = jsonEncode(storage.state);
      await restart();
      expect(vault.reads, [record(second)['credentialRef']]);
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      expect(accounts.activeClient, isNull);
      expect(accounts.clientFor(second.identity).accountAvailable, isTrue);
      expect(jsonEncode(storage.state), before);
      expect(vault.deleted, isEmpty);
    },
  );

  test(
    'an existing healthy iOS profile binds once, then survives a move',
    () async {
      await storage.transaction((state) => state.remove('credentialNamespace'));
      final original = record(first)['credentialRef'];
      await restart();
      expect(
        storage.state['credentialNamespace'],
        (original as String).split('.')[1],
      );
      await restart(moved: true);
      expect(accounts.activeClient?.identity, first.identity);
      expect(vault.reads, [original]);
      expect(vault.deleted, isEmpty);
    },
  );

  test(
    'a moved legacy profile cannot pick its namespace from a saved key',
    () async {
      await storage.transaction((state) => state.remove('credentialNamespace'));
      final original = jsonEncode(storage.state);
      await restart(moved: true);
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      expect(jsonEncode(storage.state), original);
      expect(vault.reads, isEmpty);
      expect(vault.deleted, isEmpty);
      await accounts.commit(first, recoveryIdentity: first.identity);
      await restart(moved: true);
      expect(accounts.activeClient?.identity, first.identity);
      expect(vault.deleted, isEmpty);
    },
  );

  for (final value in [null, 42, 'broken']) {
    test(
      'recovery of a ${value.runtimeType} reference keeps local data and requires its owner',
      () async {
        await changeRef(value);
        final before = jsonEncode(storage.state);
        await restart();
        expect(accounts.missingCredentialAccountIds, [first.identity]);
        expect(accounts.playbackOwner(null), first.identity);
        expect(vault.reads, isEmpty);
        await expectLater(
          accounts.commit(second, recoveryIdentity: first.identity),
          throwsA(
            isA<AccountException>().having(
              (e) => e.code,
              'code',
              'credential_mismatch',
            ),
          ),
        );
        expect(jsonEncode(storage.state), before);
        await accounts.commit(first, recoveryIdentity: first.identity);
        await restart();
        expect(accounts.activeClient?.identity, first.identity);
        expect(accounts.missingCredentialAccountIds, isEmpty);
        for (final key in [
          'library',
          'queue',
          'downloads',
          'officialProgress',
        ]) {
          expect(storage.state[key], jsonDecode(before)[key]);
        }
        expect(vault.deleted, isEmpty);
      },
    );
  }

  test(
    'a swapped reference is never used or removed on behalf of another account',
    () async {
      await accounts.commit(second, makePrimary: false);
      final other = record(second)['credentialRef'];
      await changeRef(other);
      await restart();
      expect(vault.reads, [other]);
      expect(accounts.activeClient, isNull);
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      await accounts.remove(first.identity);
      await restart();
      expect(accounts.activeClient?.identity, second.identity);
      expect(vault.deleted, isEmpty);
      expect(record(first)['archived'], isTrue);
    },
  );

  test(
    'removal preserves a remaining account with a non-string reference',
    () async {
      await accounts.commit(second);
      await changeRef(123);
      await restart();
      await accounts.remove(second.identity);
      await restart();
      expect(accounts.primaryAccountId, first.identity);
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      final deleted = vault.deleted.length;
      await accounts.remove(first.identity);
      await restart();
      expect(accounts.missingCredentialAccountIds, isEmpty);
      expect(vault.deleted.length, deleted);
    },
  );

  test('a temporary vault failure can be retried without a reset', () async {
    final before = jsonEncode(storage.state);
    vault.unavailable = true;
    await expectLater(
      restart(),
      throwsA(
        isA<AccountException>().having(
          (e) => e.code,
          'code',
          'credential_read_failed',
        ),
      ),
    );
    expect(jsonEncode(storage.state), before);
    expect(vault.deleted, isEmpty);
    vault.unavailable = false;
    await accounts.load();
    expect(accounts.activeClient?.identity, first.identity);
  });

  test(
    'a mismatched primary is isolated without selecting another account',
    () async {
      await accounts.commit(second, makePrimary: false);
      final ref = record(first)['credentialRef'] as String;
      vault.values[ref] = jsonEncode(second.toJson());
      await restart();
      expect(accounts.activeClient, isNull);
      expect(accounts.primaryAccountId, first.identity);
      expect(accounts.accountIds, [second.identity]);
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      expect(
        () => accounts.clientFor(first.identity),
        throwsA(isA<AccountException>()),
      );
      await accounts.commit(first, recoveryIdentity: first.identity);
      await restart();
      expect(accounts.activeClient?.identity, first.identity);
      expect(vault.deleted, isNot(contains(ref)));
      expect(vault.values[ref], jsonEncode(second.toJson()));
    },
  );

  for (final malformed in [false, true]) {
    test(
      'a bad secondary cannot block or replace the primary (malformed=$malformed)',
      () async {
        await accounts.commit(second, makePrimary: false);
        final ref = record(second)['credentialRef'] as String;
        vault.values[ref] = malformed ? '{' : jsonEncode(first.toJson());
        await restart();
        expect(accounts.activeClient?.identity, first.identity);
        expect(accounts.missingCredentialAccountIds, [second.identity]);
        await accounts.remove(second.identity);
        await restart();
        expect(vault.deleted, isNot(contains(ref)));
        expect(vault.values, contains(ref));
      },
    );
  }

  test('only a verified original device allows recovery, separate login needs confirmation', () async {
    devices = _Vault();
    try {
      await restart();
      expect(devices!.values.values.single, first.deviceId);
      await changeRef('legacy');
      await restart();
      expect(accounts.recoveryDevice(first.identity), first.deviceId);
      devices!.values[devices!.values.keys.single] = 'different';
      await restart();
      expect(accounts.recoveryDevice(first.identity), isNull);
      final other = Credentials(token: first.token, deviceId: 'different');
      await expectLater(
        accounts.commit(other),
        throwsA(
          isA<AccountException>().having(
            (e) => e.code,
            'code',
            'recovery_required',
          ),
        ),
      );
      expect((storage.state['accounts'] as Map).length, 1);
      await accounts.commit(
        other,
        separateLoginConfirmed: true,
        makePrimary: false,
      );
      expect(accounts.missingCredentialAccountIds, [first.identity]);
      expect(accounts.accountIds, [other.identity]);
      expect(storage.state['queue']['index'], 3);
      expect(accounts.primaryAccountId, first.identity);
    } finally {
      devices = null;
    }
  });
}
