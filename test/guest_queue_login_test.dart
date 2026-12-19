import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/services/media_pipeline.dart';
import 'package:xmgo/services/player_service.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

class _MemoryStore implements CredentialStore {
  final _values = <String, String>{};
  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}

class _Driver extends Fake implements AudioDriver {
  @override
  Stream<AudioSnapshot> get snapshots => const Stream.empty();
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> close() async {}
}

class _Downloads extends Fake implements DownloadService {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  List<DownloadTask> get tasks => const [];
}

class _Client extends XmlyClient {
  _Client([Credentials? value]) : super(credentials: value);
  int albumReads = 0;
  int signedReads = 0;
  @override
  Future<Quota> queryQuota() async => Quota(
    remainingSeconds: 600,
    newDevice: false,
    checkedAt: DateTime.utc(2026),
  );

  @override
  Future<AlbumPage> album(
    String albumId, {
    int page = 1,
    int pageSize = xmlyAlbumPageSize,
    bool ascending = true,
  }) async {
    albumReads++;
    return AlbumPage(
      album: Album(id: albumId),
      page: page,
      pageSize: pageSize,
      total: 2,
      ascending: true,
      tracks: [
        for (int i = 1; i <= 2; i++)
          Track(
            id: '$i',
            albumId: albumId,
            orderNo: i,
            raw: {'officialPosition': i},
          ),
      ],
    );
  }

  // Stop at the network boundary. The guest path uses the real permission
  // check on a restricted episode, without fetching media or debiting time.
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
    if (credentials != null) {
      expect(account, isTrue);
      expect(signed, isTrue);
      signedReads++;
      throw const XmlyException(
        'signed_request',
        'test stopped before network',
      );
    }
    expect(account, isFalse);
    return {
      'trackId': int.parse(path.split('/').last),
      'isPaid': true,
      'isAuthorized': false,
    };
  }
}

void main() {
  late AccountService accounts;
  late PlayerService player;
  late _Client guest;
  late AppStorage storage;
  final first = Credentials(token: '100&fixture', deviceId: 'fixture');
  final second = Credentials(token: '200&fixture', deviceId: 'fixture');

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('xmgo-queue-test-');
    storage = await AppStorage.open(directory.path);
    accounts = AccountService(
      storage: storage,
      secrets: _MemoryStore(),
      clientFactory: (c) => _Client(c),
    );
    await accounts.load();
    guest = _Client();
    player = PlayerService(
      storage: storage,
      accounts: accounts,
      ledger: UsageLedger(storage: storage, clientFor: accounts.clientFor),
      downloads: _Downloads(),
      pipeline: MediaPipeline(accounts: accounts, anonymous: guest),
      anonymous: guest,
      driver: _Driver(),
    );
    addTearDown(() async {
      await player.close();
      await accounts.close(preserveState: true);
      guest.close();
      await storage.close();
      await directory.delete(recursive: true);
    });
    await player.load();
  });

  Future<void> checkRequest(Future<void> operation, String code) => expectLater(
    operation,
    throwsA(isA<XmlyException>().having((e) => e.code, 'code', code)),
  );

  Future<void> guestQueue() async {
    await checkRequest(
      player.playAlbum('5', '1', page: 1, accountIdentity: 'anonymous'),
      'login_required',
    );
    expect(player.libraryIdentity, 'anonymous');
    expect(player.currentClient, same(guest));
  }

  test('登录后旧游客队列选集使用当前账号，保留原始队列归属', () async {
    await guestQueue();
    await accounts.commit(first);
    await checkRequest(player.playQueueItem(1), 'signed_request');
    expect(player.currentClient, same(accounts.activeClient));
    expect(player.libraryIdentity, first.identity);
    expect(
      PlaybackQueue.fromJson(storage.state['queue'])
          .accountIdentities['xmly:2'],
      'anonymous',
    );
  });

  test('登录后把游客队列的下一集设为接播，保留专辑分页和登录账号', () async {
    await guestQueue();
    await accounts.commit(first);
    final pending = player.queue[1];
    await player.playNext(pending, accountIdentity: first.identity);
    expect(player.queueSource, 'album');
    expect(player.queue, hasLength(2));
    expect(player.queue[1].id, pending.id);
    await checkRequest(player.next(), 'signed_request');
    expect(player.currentClient, same(accounts.activeClient));
    expect(player.libraryIdentity, first.identity);
  });

  test('恢复游客队列后下一集使用登录账号', () async {
    await guestQueue();
    await accounts.commit(first);
    await player.reload();
    await checkRequest(player.next(), 'signed_request');
    expect(player.current?.id, 'xmly:2');
  });

  test('从游客历史打开专辑，目录和声音使用相同账号', () async {
    await accounts.commit(first);
    await checkRequest(
      player.playAlbum('5', '2', page: 1, accountIdentity: 'anonymous'),
      'signed_request',
    );
    expect((accounts.activeClient as _Client).albumReads, 1);
    expect(guest.albumReads, 0);
    await checkRequest(
      player.playTrack(Track(id: '2'), accountIdentity: 'anonymous'),
      'signed_request',
    );
  });

  test('切换主账号后仍保留指定账号的队列绑定，普通新队列使用新主账号', () async {
    await accounts.commit(first);
    final original = accounts.activeClient as _Client;
    await checkRequest(
      player.playAlbum('5', '1', page: 1, accountIdentity: first.identity),
      'signed_request',
    );
    await accounts.commit(second);
    expect(accounts.activeClient?.identity, second.identity);
    await checkRequest(player.next(), 'signed_request');
    expect(player.libraryIdentity, first.identity);
    expect(original.signedReads, 2);
    await checkRequest(player.playAlbum('5', '2', page: 1), 'signed_request');
    expect(player.libraryIdentity, second.identity);
    expect((accounts.activeClient as _Client).signedReads, 1);
  });
}
