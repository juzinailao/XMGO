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

import 'support/account_response.dart';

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
  int starts = 0;
  @override
  Future<void> open(
    Uri uri, {
    required int epoch,
    double startPosition = 0,
    double expectedDuration = 0,
  }) async {}
  @override
  Future<void> play({required bool userInitiated}) async {
    starts++;
  }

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
  final List<DownloadTask> tasks = [];
  @override
  DownloadTask task(String id) => tasks.singleWhere((t) => t.id == id);
}

class _Client extends XmlyClient {
  _Client([Credentials? value, int status = 401, String body = '{}'])
    : super(
        credentials: value,
        dio: accountResponse(status, body: body),
      );
  Future<void> statusResponse({bool account = true}) async {
    await super.request(
      'GET',
      XmlyClient.mobile,
      '/mobile/v1/album/track/v2',
      account: account,
    );
  }

  int guestReads = 0;
  bool allowAudio = false;
  @override
  Future<ResolvedAudio> resolve(
    String trackId, {
    bool force = false,
    bool preferCached = false,
    String? quality,
    int mediaAuthRetries = 3,
    bool Function()? isActive,
  }) async {
    if (allowAudio && accountAvailable) {
      signedReads++;
      return ResolvedAudio(
        uri: Uri.parse('https://fixture.xmcdn.com/audio.mp3'),
        requiresReward: false,
        track: Track(id: trackId, albumId: '5'),
        actualQuality: 'mp3_64',
        accountIdentity: identity,
        expiresAt: null,
        cacheFinalUri: (_) => null,
        invalidateCachedUri: () {},
      );
    }
    return super.resolve(
      trackId,
      force: force,
      preferCached: preferCached,
      quality: quality,
      mediaAuthRetries: mediaAuthRetries,
      isActive: isActive,
    );
  }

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
    guestReads++;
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
  late _MemoryStore vault;
  late _Downloads downloads;
  late _Driver driver;
  bool playAfterLogin = false;
  AccountService newAccounts() => AccountService(
    storage: storage,
    secrets: vault,
    clientFactory: (c) => _Client(c)..allowAudio = playAfterLogin,
    quiesceForRestore: () => player.quiesce(preserveUnknown: true),
  );
  PlayerService newPlayer() => PlayerService(
    storage: storage,
    accounts: accounts,
    ledger: UsageLedger(storage: storage, clientFor: accounts.clientFor),
    downloads: downloads,
    pipeline: MediaPipeline(accounts: accounts, anonymous: guest),
    anonymous: guest,
    driver: driver,
  );

  final first = Credentials(token: '100&fixture', deviceId: 'fixture');
  final second = Credentials(token: '200&fixture', deviceId: 'fixture');

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('xmgo-queue-test-');
    storage = await AppStorage.open(directory.path);
    vault = _MemoryStore();
    downloads = _Downloads();
    driver = _Driver();
    playAfterLogin = false;
    accounts = newAccounts();
    await accounts.load();
    guest = _Client();
    player = newPlayer();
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

  Future<void> firstChapter(String? owner, {bool missing = false}) async {
    await accounts.commit(first);
    if (missing) {
      await player.close();
      await accounts.close(preserveState: true);
      vault._values.clear();
      accounts = newAccounts();
      await accounts.load();
      await accounts.commit(second, makePrimary: false);
      player = newPlayer();
      await player.load();
    }
    await storage.transaction((state) {
      (state['settings'] as Map)['playback'] = {'disableCloudResume': true};
    });
    final file = await File('${storage.directory}/chapter.mp3')
        .writeAsBytes([1]);
    downloads.tasks.add(
      DownloadTask(
        id: 'local',
        accountIdentity: 'anonymous',
        track: Track(id: '1', albumId: '5'),
        rootDirectory: storage.directory,
        settings: {},
        createdAt: DateTime.now(),
        state: DownloadState.completed,
        finalPath: file.path,
      ),
    );
    await player.playAlbum('5', '1', page: 1, accountIdentity: owner);
    expect(driver.starts, 1);
  }

  test('HTTP 403 只拒绝当前请求，下一集仍带账号', () async {
    final client = _Client(first, 403);
    addTearDown(client.close);
    await checkRequest(client.statusResponse(), 'permission_denied');
    expect(client.accountAvailable, isTrue);
    await checkRequest(client.resolve('2'), 'signed_request');
  });

  test('公开请求 401 不使账号失效，业务码 401 使账号失效', () async {
    final client = _Client(first, 200, '{"ret":401}');
    addTearDown(client.close);
    await checkRequest(client.statusResponse(account: false), 'login_expired');
    expect(client.accountAvailable, isTrue);
    await checkRequest(client.statusResponse(), 'login_expired');
    expect(client.accountAvailable, isFalse);
  });

  for (final owner in [null, 'anonymous', first.identity]) {
    for (final entry in ['选集', '专辑', '下一集', '历史']) {
      for (final missing in [false, true]) {
        test(
          '$entry · ${owner == null
              ? '默认'
              : owner == 'anonymous'
              ? '游客'
              : '指定'} · ${missing ? '缺凭据' : '登录过期'}保留账号',
          () async {
            await firstChapter(owner, missing: missing);
            if (!missing)
              await checkRequest(
                (accounts.activeClient! as _Client).statusResponse(),
                'login_expired',
              );
            final operation = switch (entry) {
              '选集' => player.playQueueItem(1),
              '专辑' => player.playAlbum(
                '5',
                '2',
                page: 1,
                accountIdentity: owner,
              ),
              '下一集' => player.next(),
              _ => player.playTrack(Track(id: '2'), accountIdentity: owner),
            };
            await checkRequest(
              operation,
              missing ? 'credential_missing' : 'login_expired',
            );
            expect(player.current?.id, 'xmly:2');
            expect(player.libraryIdentity, first.identity);
            expect(player.error, contains(missing ? '恢复登录' : '重新登录'));
            expect(guest.guestReads, 0);
            if (missing)
              expect(
                (accounts.clientFor(second.identity) as _Client).signedReads,
                0,
              );
          },
        );
      }
    }
  }

  for (final action in ['更新登录', '恢复凭据', '手动暂停', '其他账号', '清空队列']) {
    test('失效后$action只恢复仍有效的播放意图', () async {
      final missing = action == '恢复凭据';
      await firstChapter('anonymous', missing: missing);
      if (!missing)
        await checkRequest(
          (accounts.activeClient! as _Client).statusResponse(),
          'login_expired',
        );
      await checkRequest(
        player.next(),
        missing ? 'credential_missing' : 'login_expired',
      );
      final previous = player.queue.map((t) => t.id).toList();
      if (action == '手动暂停') await player.pause();
      if (action == '清空队列') await player.clearQueue();
      playAfterLogin = true;
      await accounts.commit(
        action == '其他账号' ? second : first,
        recoveryIdentity: missing ? first.identity : null,
      );
      if (action == '更新登录' || missing) {
        for (int i = 0; i < 100 && driver.starts != 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(player.queue.map((t) => t.id), previous);
        expect(player.current?.id, 'xmly:2');
        expect(player.error, isNull);
        expect(player.playbackIdentity, first.identity);
        expect(driver.starts, 2);
        expect((accounts.activeClient! as _Client).signedReads, 1);
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(driver.starts, 1);
        expect((accounts.activeClient! as _Client).signedReads, 0);
      }
    });
  }

  test('游客播放受限后首次登录仅重试当前章节一次', () async {
    await storage.transaction((state) {
      (state['settings'] as Map)['playback'] = {'disableCloudResume': true};
    });
    await guestQueue();
    playAfterLogin = true;
    await accounts.commit(first);
    for (int i = 0; i < 100 && driver.starts == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(driver.starts, 1);
    expect(player.current?.id, 'xmly:1');
    expect(player.playbackIdentity, first.identity);
    expect(player.error, isNull);
    expect((accounts.activeClient! as _Client).signedReads, 1);
  });

  test('恢复时拒绝其他账号，原账号重新登录后按历史位置续播', () async {
    await firstChapter(first.identity);
    await checkRequest(
      (accounts.activeClient! as _Client).statusResponse(),
      'login_expired',
    );
    await checkRequest(
      player.playTrack(
        Track(id: '2', duration: 600),
        accountIdentity: first.identity,
        historyProgress: (position: 92.0, updatedAt: 100, fromCloud: false),
      ),
      'login_expired',
    );
    playAfterLogin = true;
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
    expect(driver.starts, 1);
    expect(accounts.accountIds, [first.identity]);
    await accounts.commit(first, recoveryIdentity: first.identity);
    for (int i = 0; i < 100 && driver.starts != 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(driver.starts, 2);
    expect(player.current?.id, 'xmly:2');
    expect(player.position, 92.0);
    expect(player.error, isNull);
  });
}
