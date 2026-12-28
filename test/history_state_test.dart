// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/api/xmly_history.dart';
import 'package:xmgo/services/official_progress.dart';
import 'package:xmgo/services/auto_download_service.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/services/listening_history.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/config_archive.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

class _Local extends XmlyClient {
  int available = 10;
  void Function()? duringQuery;
  final debits = <int>[];
  _Local([this.identity = 'test_user']);
  @override
  final String identity;
  @override
  Future<T> withBalanceChange<T>(Future<T> Function() action) => action();
  @override
  Future<Quota> queryQuota() async {
    final action = duringQuery;
    duringQuery = null;
    action?.call();
    return Quota(
      remainingSeconds: available,
      newDevice: false,
      checkedAt: DateTime.now(),
    );
  }

  @override
  Future<Quota> debitSeconds(int seconds) async {
    debits.add(seconds);
    available -= seconds;
    return queryQuota();
  }
}

class _AlbumClient extends _Local {
  _AlbumClient() : super('anonymous');
  final tracks = [
    for (final (index, id) in ['51', '252'].indexed)
      Track.fromApi({
        'trackId': id,
        'albumId': '5',
        'duration': 60,
        'canDownload': true,
      }, position: index + 1),
  ];
  int reads = 0;
  @override
  Future<AlbumPage> album(
    String albumId, {
    int page = 1,
    int pageSize = xmlyAlbumPageSize,
    bool ascending = true,
  }) async {
    reads++;
    return AlbumPage(
      album: Album(id: albumId, total: tracks.length),
      tracks: tracks,
      page: page,
      pageSize: pageSize,
      total: tracks.length,
      ascending: ascending,
    );
  }

  @override
  Future<ResolvedAudio> resolve(
    String trackId, {
    bool force = false,
    bool preferCached = false,
    String? quality,
    int mediaAuthRetries = 3,
    bool Function()? isActive,
  }) async => ResolvedAudio(
    uri: Uri.file('/test/$trackId.m4a'),
    requiresReward: false,
    track: tracks.singleWhere((t) => t.id == trackId),
    actualQuality: 'standard',
    accountIdentity: identity,
    expiresAt: null,
    cacheFinalUri: (_) => null,
    invalidateCachedUri: () {},
  );
}

class _Empty extends Fake implements CredentialStore {}

class _History extends XmlyHistory {
  _History(super.client, this.send, {this.cloudId});
  final String? cloudId;
  final void Function(String) send;
  @override
  Future<Map<String, dynamic>?> progress({
    String albumId = '',
    String trackId = '',
    Duration? timeout,
    bool Function()? isActive,
  }) async => cloudId == null || (trackId.isNotEmpty && trackId != cloudId)
      ? null
      : {'track_id': cloudId, 'album_id': '5', 'updated_at': 8.0};
  @override
  Future<void> sync(
    Track track,
    double position,
    int startedAtMs,
    int endedAtMs,
  ) async {
    send(client.identity);
  }
}

void main() {
  late Directory dir;
  late AppStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xmgo-qa-local');
    storage = await AppStorage.open(dir.path);
  });
  tearDown(() async {
    await storage.close();
    await dir.delete(recursive: true);
  });
  for (final limit in [3, 9, '3']) {
    test(
      'download preference preflight $limit / ${limit.runtimeType}',
      () async {
        final accounts = AccountService(
          storage: storage,
          secrets: _Empty(),
          quiesceForRestore: () async {},
        );
        await accounts.load();
        addTearDown(accounts.close);
        final backup = ConfigArchive(storage: storage, accounts: accounts);
        await storage.transaction(
          (state) => state['settings'] = {
            'download': {'parallelism': limit},
          },
        );
        final bytes = await backup.export();
        await storage.transaction(
          (state) => state['settings'] = {
            'download': {'parallelism': 2},
          },
        );
        if (limit == 3) {
          await backup.restore(await backup.inspect(bytes));
          expect(storage.state['settings']['download']['parallelism'], 3);
        } else {
          await expectLater(
            backup.inspect(bytes),
            throwsA(isA<ConfigArchiveException>()),
          );
          await expectLater(
            accounts.restoreArchive(
              settings: {
                'download': {'parallelism': limit},
              },
              sameOrigin: true,
            ),
            throwsA(isA<AccountException>()),
          );
          expect(storage.state['settings']['download']['parallelism'], 2);
        }
      },
    );
  }

  test('startup repairs only invalid download options', () async {
    await storage.transaction((state) {
      state['settings'] = {
        'download': {
          'parallelism': '3',
          'quality': 'unknown',
          'albumFolders': false,
          'retryLimit': 7,
          'custom': 17,
        },
      };
      state['queue'] = {'index': 2};
    });
    await storage.close();
    storage = await AppStorage.open(dir.path);
    expect(storage.state['settings']['download'], {
      'albumFolders': false,
      'retryLimit': 7,
      'custom': 17,
    });
    expect(storage.state['queue']['index'], 2);
  });

  test(
    'large progress snapshots stay atomic, frozen and serial with other writes',
    () async {
      await storage.transaction((state) {
        state['library'] = {
          'anonymous': {
            'listeningHistory': {
              for (var i = 0; i < 750; i++) '$i': {'position': i},
            },
          },
          'other': {
            'bookmarks': [1],
          },
        };
      });
      final before = storage.state;
      await Future.wait([
        storage.updateProgress(
          'anonymous',
          (library) => ListeningHistory.save(
            library,
            Track(id: '5', albumId: '13'),
            12.0,
            3000,
            420.0,
          ),
        ),
        storage.transaction(
          (state) => state['settings']['showHotWords'] = false,
        ),
      ]);
      expect(before['library']['anonymous']['playbackProgress'], isNull);
      expect(
        () => storage.state['library']['other']['bookmarks'].add(2),
        throwsUnsupportedError,
      );
      await expectLater(
        storage.updateProgress(
          'anonymous',
          (library) => library['cookie'] = 'blocked',
        ),
        throwsA(isA<StorageException>()),
      );
      await storage.close();
      storage = await AppStorage.open(dir.path);
      expect(
        storage
            .state['library']['anonymous']['playbackProgress']
            .values
            .single['position'],
        12.0,
      );
      expect(storage.state['library']['anonymous']['cookie'], isNull);
      expect(storage.state['settings']['showHotWords'], false);
      expect(storage.state['library']['other']['bookmarks'], [1]);
    },
  );

  test('temporarily missing iOS location defers the check and preserves the record', () async {
    final accounts = AccountService(storage: storage, secrets: _Empty());
    await accounts.load();
    addTearDown(accounts.close);
    final client = XmlyClient();
    addTearDown(client.close);
    final task = DownloadTask(
      id: 'local',
      accountIdentity: 'anonymous',
      track: Track(id: '15', albumId: '7'),
      rootDirectory: dir.path,
      settings: {},
      createdAt: DateTime.utc(2026),
      state: DownloadState.completed,
      finalPath: '${dir.path}/unavailable.m4a',
    );
    await storage.transaction(
      (s) => s['downloads'] = [
        {...task.toJson(), 'appRelativePath': 'unavailable.m4a'},
      ],
    );
    var available = false;
    final service = DownloadService(
      storage: storage,
      accounts: accounts,
      anonymous: client,
      currentDownloadRoot: () async => available
          ? dir.path
          : throw const FileSystemException('temporarily unavailable'),
      ledger: UsageLedger(storage: storage, clientFor: accounts.clientFor),
      transfer: (_, _, _) => throw StateError('unexpected transfer'),
    );
    await service.load();
    addTearDown(service.close);
    expect(service.tasks.single.state, DownloadState.completed);
    expect(
      storage.state['downloads'].single['appRelativePath'],
      'unavailable.m4a',
    );
    available = true;
    await service.reload();
    expect(service.tasks.single.outputMissing, isTrue);
  });

  test('container move repairs only uniquely matched app audio without transfers', () async {
    const old =
        '/private/var/mobile/Containers/Data/Application/12345678-1234-1234-1234-123456789abc/Documents/XMGO';
    final root = await Directory('${dir.path}/Documents/XMGO')
        .create(recursive: true);
    final album = await Directory('${root.path}/books').create();
    for (final name in [
      'ok',
      'seen',
      'external',
      'duplicate',
      'deleted',
      'wrong',
    ]) {
      await File('${album.path}/$name.m4a').writeAsBytes([1, 2, 3]);
    }
    await File('${album.path}/empty.m4a').create();
    await Link('${album.path}/alias.m4a').create('${album.path}/ok.m4a');
    await Link('${root.path}/linked').create(album.path);
    Map task(
      String id, {
      String? path,
      String source = old,
      bool missing = false,
      bool deleted = false,
    }) => DownloadTask(
      id: id,
      accountIdentity: 'anonymous',
      track: Track(id: '1', albumId: '7'),
      rootDirectory: source,
      settings: {},
      createdAt: DateTime.utc(2026),
      outputMissing: missing,
      outputDeleted: deleted,
      state: missing || deleted
          ? DownloadState.failed
          : DownloadState.completed,
      finalPath: '$source/${path ?? 'books/$id.m4a'}',
    ).toJson();
    await storage.transaction((s) {
      s['downloads'] = [
        task('ok'),
        task('seen', missing: true),
        task('empty'),
        task('gone'),
        task('external', source: '/external/Documents/XMGO'),
        task('duplicate'),
        task('second', path: 'books/duplicate.m4a'),
        task('deleted', deleted: true),
        task('alias'),
        task('parent', path: 'linked/ok.m4a'),
        task('other', path: 'elsewhere/ok.m4a'),
        task('escape', path: 'books/../books/ok.m4a'),
        {...task('wrong'), 'appRelativePath': 'books/other.m4a'},
      ];
    });
    final accounts = AccountService(storage: storage, secrets: _Empty());
    await accounts.load();
    addTearDown(accounts.close);
    final client = XmlyClient();
    addTearDown(client.close);
    final ds = DownloadService(
      storage: storage,
      accounts: accounts,
      anonymous: client,
      currentDownloadRoot: () async => root.path,
      ledger: UsageLedger(storage: storage, clientFor: accounts.clientFor),
      transfer: (_, _, _) => throw StateError('unexpected transfer'),
    );
    await ds.load();
    addTearDown(ds.close);
    for (final task in ds.tasks) {
      if (['seen', 'ok'].contains(task.id)) {
        expect(task.state, DownloadState.completed);
        expect(task.outputMissing, isFalse);
        expect(task.finalPath, '${album.path}/${task.id}.m4a');
      } else {
        expect(task.state, isNot(DownloadState.completed), reason: task.id);
      }
    }
    expect(storage.state['downloads'].first['appRelativePath'], 'books/ok.m4a');
  });
  for (final scenario in [
    'lost',
    'kept',
    'truncated',
    'withoutlocal',
    'missingOne',
    'deleted',
    'cancelled',
    'transferFailure',
    'retryAfterFailure',
    'retryAfterReload',
    'confirmAll',
    'confirmMissing',
    'mixedDeleted',
  ]) {
    test('restore completed album $scenario', () async {
      final accounts = AccountService(
        storage: storage,
        secrets: _Empty(),
        quiesceForRestore: () async {},
      );
      await accounts.load();
      addTearDown(accounts.close);
      final archive = ConfigArchive(storage: storage, accounts: accounts);
      final first = Track(id: '51', albumId: '5'),
          second = Track(id: '252', albumId: '5');
      final out1 = File('${dir.path}/a.m4a');
      final out2 = File('${dir.path}/b.m4a');
      await out1.writeAsBytes([1]);
      await out2.writeAsBytes([2]);
      final retry = scenario.startsWith('retryAfter');
      Map task(String id, Track track) => DownloadTask(
        id: id,
        accountIdentity: 'anonymous',
        track: track,
        rootDirectory: dir.path,
        settings: {
          if (retry) 'download': {'retryLimit': 0},
        },
        createdAt: DateTime.now(),
        state: DownloadState.completed,
        userConfirmed: true,
        finalPath: id == 'local' ? out1.path : out2.path,
      ).toJson();
      Map job(int page) => DownloadAlbumJob(
        id: 'album1',
        albumId: '5',
        title: 'test',
        accountIdentity: 'anonymous',
        rootDirectory: dir.path,
        settings: {},
        total: 2,
        page: page,
        state: 'completed',
        seen: [first.id, second.id],
        taskIds: ['local', 'extra'],
      ).toJson();
      await storage.transaction((state) {
        state['downloads'] = [task('local', first), task('extra', second)];
        state['downloadAlbums'] = [job(1)];
      });

      final backup = await archive.export();
      if (scenario == 'truncated') await out1.writeAsBytes([]);
      if (retry ||
          [
            'lost',
            'missingOne',
            'transferFailure',
            'mixedDeleted',
          ].contains(scenario))
        await out1.delete();
      if (scenario == 'lost') await out2.delete();
      final imported = [
        'withoutlocal',
        'confirmAll',
        'confirmMissing',
      ].contains(scenario);
      if (imported)
        await storage.transaction((state) {
          state['downloadAlbums'] = [];
          state['downloads'] = [];
        });
      final draft = await archive.inspect(backup);
      await archive.restore(draft);
      if (scenario == 'confirmMissing') {
        await storage.transaction((state) {
          state['downloads'].first['outputMissing'] = true;
        });
      }
      if (['deleted', 'cancelled', 'mixedDeleted'].contains(scenario)) {
        await storage.transaction((state) {
          final item =
              state['downloads'][scenario == 'mixedDeleted' ? 1 : 0] as Map;
          item['state'] = scenario == 'cancelled' ? 'cancelled' : 'paused';
          item['outputDeleted'] = scenario != 'cancelled';
          item['outputMissing'] = true;
          item['needsConfirmation'] = true;
          item['userConfirmed'] = false;
          item['finalPath'] = null;
        });
      }
      final transfers = <String>[];
      final client = _AlbumClient();
      final ledger = UsageLedger(
        storage: storage,
        clientFor: accounts.clientFor,
      );
      final ds = DownloadService(
        storage: storage,
        accounts: accounts,
        ledger: ledger,
        anonymous: client,
        transfer: (item, _, _) async {
          transfers.add(item.id);
          if (retry && transfers.length == 1) {
            throw const XmlyException('network', '临时断网');
          }
          if (scenario == 'transferFailure')
            throw const XmlyException(
              'permission_denied',
              'denied',
              definitive: true,
            );
          final file = item.id == 'local' ? out1 : out2;
          await file.writeAsBytes([4]);
          return file.path;
        },
      );
      try {
        await ledger.load();
        await ds.load();

        final complete = ['kept', 'deleted', 'cancelled'].contains(scenario);
        String state() => ds.albumJobs.single.state;
        expect(state(), complete ? 'completed' : 'paused');
        expect(storage.state['downloadAlbums'].single['state'], state());
        await ds.reload();
        expect(state(), complete ? 'completed' : 'paused');
        expect(client.reads, 0);
        expect(transfers, isEmpty);
        expect(client.debits, isEmpty);
        if (complete) {
          await ds.resumeAlbum('album1');
          expect(client.reads, 0);
          expect(transfers, isEmpty);
          return;
        }
        if (imported) {
          expect(ds.tasks.every((t) => t.needsConfirmation), isTrue);
        } else {
          expect(ds.task('local').outputMissing, isTrue);
          expect(ds.task('extra').state, switch (scenario) {
            'lost' => DownloadState.failed,
            'mixedDeleted' => DownloadState.paused,
            _ => DownloadState.completed,
          });
        }
        if (scenario == 'confirmAll') {
          await ds.resumeAll();
        } else {
          await ds.resumeAlbum('album1');
        }
        Future<void> settle() async {
          for (
            var i = 0;
            i < 300 && (state() == 'running' || ds.tasks.any((t) => t.active));
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(state(), isNot('running'));
          expect(ds.tasks.any((t) => t.active), isFalse);
        }

        await settle();
        expect(client.reads, 1);
        expect(ds.tasks, hasLength(2));
        expect(client.debits, isEmpty);
        if (imported) {
          expect(state(), 'paused');
          expect(transfers, isEmpty);
          expect(ds.tasks.every((t) => t.needsConfirmation), isTrue);
          if (scenario == 'confirmAll') {
            await ds.cancelAlbum('album1');
            expect(ds.albumJobs, isEmpty);
            return;
          }
          for (final id in ['local', 'extra']) {
            await ds.enqueue(await ds.prepareRetry(id), confirmed: true);
            await settle();
            expect(state(), id == 'local' ? 'paused' : 'completed');
          }
        } else if (retry) {
          expect(state(), 'paused');
          expect(ds.task('local').state, DownloadState.failed);
          expect(transfers, ['local']);
          if (scenario == 'retryAfterReload') await ds.reload();
          await ds.resumeAlbum('album1');
          await settle();
          expect(client.debits, isEmpty);
          expect(ds.tasks, hasLength(2));
        } else if (scenario == 'transferFailure') {
          expect(state(), 'paused');
          expect(ds.task('local').state, DownloadState.failed);
          expect(transfers, ['local']);
          return;
        }
        expect(state(), 'completed', reason: ds.albumJobs.single.error);
        expect(
          transfers,
          unorderedEquals([
            'local',
            if (retry) 'local',
            if (scenario == 'lost' || imported) 'extra',
          ]),
        );
        expect(ds.task('local').state, DownloadState.completed);
        if (scenario == 'mixedDeleted') {
          expect(ds.task('extra').outputDeleted, isTrue);
        } else {
          expect(ds.task('extra').state, DownloadState.completed);
        }
        expect(storage.state['downloadAlbums'].single['state'], 'completed');
      } finally {
        await ds.close();
        client.close();
      }
    });
  }

  test('same task reassigned to another account', () async {
    final accounts = AccountService(
      storage: storage,
      secrets: _Empty(),
      quiesceForRestore: () async {},
    );
    await accounts.load();
    addTearDown(accounts.close);
    final archive = ConfigArchive(storage: storage, accounts: accounts);
    final first = Track(id: '51', albumId: '5');
    Map task(String owner) => DownloadTask(
      id: 'task',
      accountIdentity: owner,
      track: first,
      rootDirectory: dir.path,
      settings: {},
      createdAt: DateTime.now(),
      state: DownloadState.paused,
    ).toJson();
    await storage.transaction((state) {
      state['downloads'] = [task('a' * 64)];
      state['settings']['playback'] = {'autoNext': false};
    });
    final backup = await archive.export();
    await storage.transaction((state) {
      state['downloads'] = [task('b' * 64)];
      state['settings']['playback'] = {'autoNext': true};
    });
    final draft = await archive.inspect(backup);

    await archive.restore(draft);
    expect(storage.state['downloads'].single['accountIdentity'], 'b' * 64);
    expect(storage.state['settings']['playback']['autoNext'], isFalse);
    await archive.inspect(await archive.export());
  });
  for (final inFile in ['zero', 'removed', 'valid']) {
    test('check file $inFile', () async {
      final accounts = AccountService(
        storage: storage,
        secrets: _Empty(),
        quiesceForRestore: () async {},
      );
      await accounts.load();
      addTearDown(accounts.close);
      final first = Track(id: '51', albumId: '5', duration: 60);
      final file = File('${dir.path}/chapter.m4a');
      if (inFile != 'removed')
        await file.writeAsBytes(inFile == 'zero' ? [] : [1, 2]);
      final task = DownloadTask(
        id: 'local',
        accountIdentity: 'anonymous',
        track: first,
        rootDirectory: dir.path,
        settings: {},
        createdAt: DateTime.now(),
        state: DownloadState.completed,
        finalPath: file.path,
      ).toJson();
      await storage.transaction((state) {
        state['downloads'] = [task];
      });
      final client = _Local('anonymous');
      final ledger = UsageLedger(
        storage: storage,
        clientFor: accounts.clientFor,
      );
      final ds = DownloadService(
        storage: storage,
        accounts: accounts,
        ledger: ledger,
        anonymous: client,
        transfer: (_, __, ___) async => throw StateError('disabled'),
      );
      try {
        await ledger.load();
        await ds.load();
        expect(ds.task('local').outputMissing, inFile != 'valid');
        expect(
          ds.task('local').state,
          inFile == 'valid' ? DownloadState.completed : DownloadState.failed,
        );
        final batch = await ds.prepare(
          [first],
          accountIdentity: 'anonymous',
          rootDirectory: dir.path,
          settings: {},
          previewBilling: false,
        );
        expect(batch.items, hasLength(inFile == 'valid' ? 0 : 1));
      } finally {
        await ds.close();
        client.close();
      }
    });
  }
  for (final scenario in [
    'newer',
    'removed',
    'same',
    'restoreEmpty',
    'older',
    'deduplicated',
    'orphan',
    'rotated',
    'changedCatalogue',
  ]) {
    test('restore $scenario', () async {
      final accounts = AccountService(
        storage: storage,
        secrets: _Empty(),
        quiesceForRestore: () async {},
      );
      await accounts.load();
      addTearDown(accounts.close);
      final archive = ConfigArchive(storage: storage, accounts: accounts);
      final first = Track(id: '51', albumId: '5'),
          second = Track(id: '252', albumId: '5');
      Map task(String id, Track track) => DownloadTask(
        id: id,
        accountIdentity: 'anonymous',
        track: track,
        rootDirectory: dir.path,
        settings: {},
        createdAt: DateTime.now(),
        state: DownloadState.paused,
      ).toJson();
      Map job(int page) => DownloadAlbumJob(
        id: 'album1',
        albumId: '5',
        title: 'test',
        accountIdentity: 'anonymous',
        rootDirectory: dir.path,
        settings: {},
        total: 300,
        page: page,
        state: 'paused',
        seen: [for (var n = 1; n <= (page == 1 ? 200 : 300); n++) 'xmly:$n'],
        taskIds: ['local', if (page == 2) 'extra'],
      ).toJson();
      await storage.transaction((state) {
        state['downloads'] = [task('local', first), task('extra', second)];
        state['downloadAlbums'] = [job(2)];
      });
      if (scenario == 'older')
        await storage.transaction((state) {
          state['downloads'] = [task('local', first)];
          state['downloadAlbums'] = [job(1)];
        });
      final backup = await archive.export();
      await storage.transaction((state) {
        if (scenario == 'older') {
          state['downloads'] = [task('local', first), task('extra', second)];
          state['downloadAlbums'] = [job(2)];
        } else if (scenario == 'deduplicated') {
          state['downloads'] = [
            task('local', first),
            task('independent', second),
          ];
          state['downloadAlbums'] = [job(1)];
        } else if (scenario == 'orphan' || scenario == 'rotated') {
          state['downloads'] = [
            task('local', first),
            task('extra', second)
              ..['accountIdentity'] = scenario == 'rotated'
                  ? 'b' * 64
                  : 'anonymous',
          ];
          state['downloadAlbums'] = [job(1)];
        } else if (scenario == 'changedCatalogue') {
          state['downloads'] = [task('local', first)];
          final altered = job(1);
          altered['seen'][0] = 'xmly:999';
          state['downloadAlbums'] = [altered];
        } else if (scenario == 'newer') {
          state['downloads'] = [task('local', first)];
          state['downloadAlbums'] = [job(1)];
        } else if (scenario == 'removed') {
          state['downloads'] = [task('local', first)];
          state['downloadAlbums'] = [
            job(2)..['taskIds'] = ['local'],
          ];
        } else if (scenario == 'restoreEmpty') {
          state['downloads'] = [];
          state['downloadAlbums'] = [];
        }
      });
      final draft = await archive.inspect(backup);
      await archive.restore(draft);
      final j = storage.state['downloadAlbums'].single;
      expect(storage.state['downloads'], hasLength(2));
      expect(j['page'], scenario == 'changedCatalogue' ? 1 : 2);
      final preserve = const {
        'deduplicated',
        'rotated',
        'changedCatalogue',
      }.contains(scenario);
      expect(j['taskIds'], preserve ? ['local'] : ['local', 'extra']);
      await archive.inspect(await archive.export());
      final client = _Local('anonymous');
      final ledger = UsageLedger(
        storage: storage,
        clientFor: accounts.clientFor,
      );
      final ds = DownloadService(
        storage: storage,
        accounts: accounts,
        ledger: ledger,
        anonymous: client,
        transfer: (_, __, ___) async => throw StateError('disabled'),
      );
      try {
        await ledger.load();
        await ds.load();
        await ds.cancelAlbum('album1');
        expect(ds.albumJobs, isEmpty);
        expect(
          ds.tasks.map((t) => t.id),
          preserve
              ? [scenario == 'deduplicated' ? 'independent' : 'extra']
              : isEmpty,
        );
      } finally {
        await ds.close();
        client.close();
      }
    });
  }
  test('B16 restore prior archive with local file', () async {
    final accounts = AccountService(
      storage: storage,
      secrets: _Empty(),
      quiesceForRestore: () async {},
    );
    await accounts.load();
    addTearDown(accounts.close);
    final archive = ConfigArchive(storage: storage, accounts: accounts);
    final backup = await archive.export();
    final track = Track(id: '51', albumId: '5', title: 'recent');
    final file = File('${dir.path}/51.m4a');
    await file.writeAsBytes([1, 2]);
    await storage.transaction((s) {
      s['downloads'] = [
        DownloadTask(
          id: 'recent',
          accountIdentity: 'anonymous',
          track: track,
          rootDirectory: dir.path,
          settings: {},
          createdAt: DateTime.now(),
          state: DownloadState.completed,
          finalPath: file.path,
        ).toJson(),
      ];
      s['downloadAlbums'] = [
        DownloadAlbumJob(
          id: 'new',
          albumId: '5',
          title: 'title',
          accountIdentity: 'anonymous',
          rootDirectory: dir.path,
          settings: {},
          total: 300,
          seen: [for (var i = 1; i <= 300; i++) 'xmly:$i'],
          page: 2,
          state: 'paused',
        ).toJson(),
      ];
      s['queue'] = PlaybackQueue(
        tracks: [track],
        cursor: 0,
        sourceAlbumId: '',
      ).toJson();
    });
    final preview = await archive.inspect(backup);
    await archive.restore(preview);
    await archive.restore(await archive.inspect(backup));
    expect(storage.state['downloads'].single['finalPath'], file.path);
    expect(storage.state['downloadAlbums'].single['page'], 2);
    expect(
      PlaybackQueue.fromJson(storage.state['queue']).tracks.single.id,
      track.id,
    );
    expect(await file.exists(), isTrue);
    expect(preview.summary.join(), contains('播放队列'));
  });
  test(
    'restore keeps local queue and merges downloads across repeat imports',
    () async {
      final accounts = AccountService(
        storage: storage,
        secrets: _Empty(),
        quiesceForRestore: () async {},
      );
      await accounts.load();
      addTearDown(accounts.close);
      final archive = ConfigArchive(storage: storage, accounts: accounts);
      final first = Track(id: '51', albumId: '5'),
          second = Track(id: '52', albumId: '5');
      Map task(String id, Track track) => DownloadTask(
        id: id,
        accountIdentity: 'anonymous',
        track: track,
        rootDirectory: dir.path,
        settings: {},
        createdAt: DateTime.now(),
        state: DownloadState.paused,
      ).toJson();
      Map queue(Track track) =>
          PlaybackQueue(tracks: [track], cursor: 0, sourceAlbumId: '').toJson();
      await storage.transaction((state) {
        state['queue'] = queue(first);
        state['downloads'] = [task('original', first), task('other', second)];
        state['downloadAlbums'] = [
          DownloadAlbumJob(
            id: 'archive',
            albumId: '5',
            title: 'test',
            accountIdentity: 'anonymous',
            rootDirectory: dir.path,
            settings: {},
            total: 2,
            seen: [first.id, second.id],
            taskIds: ['original', 'other'],
          ).toJson(),
        ];
      });
      final backup = await archive.export();
      await storage.transaction((state) {
        state['queue'] = queue(second);
        state['downloads'] = [task('new', first)];
        state['downloadAlbums'] = [];
      });
      final draft = await archive.inspect(backup);
      await archive.restore(draft);
      expect(
        PlaybackQueue.fromJson(storage.state['queue']).tracks.single.id,
        second.id,
      );
      await archive.restore(draft, replaceQueue: true);
      expect(
        PlaybackQueue.fromJson(storage.state['queue']).tracks.single.id,
        first.id,
      );
      expect((storage.state['downloads'] as List).map((t) => t['id']), [
        'new',
        'other',
      ]);
      expect(storage.state['downloads'].last['needsConfirmation'], isTrue);
      expect(storage.state['downloadAlbums'].single['taskIds'], ['other']);
      expect(storage.state['downloadAlbums'].single['state'], 'paused');
      await archive.inspect(await archive.export());
    },
  );
  test(
    'automatic download stops on insufficient quota and retries later',
    () async {
      final base = Track(id: '1', albumId: '5'),
          a = Track(id: '2', albumId: '5'),
          b = Track(id: '3', albumId: '5');
      var rows = [base];
      var blocked = true;
      final tried = <String>[], added = <String>{};
      final service = AutoDownloadService(
        storage: storage,
        checkAccount: (_) {},
        loadCatalogue: (_, __, ___, ____) async => rows,
        hasTask: (_, id) => added.contains(id),
        enqueueNew: (_, t, __, ___) async {
          tried.add(t.id);
          if (blocked) throw const XmlyException('insufficient_quota', 'test');
          added.add(t.id);
        },
      );
      addTearDown(service.close);
      await service.setEnabled('a' * 64, '5', confirmed: true);
      rows = [base, a, b];
      await service.scanAll();
      expect(tried, [a.id]);
      expect(service.errors.single, contains('听时不足'));
      blocked = false;
      await service.scanAll();
      expect(added, {a.id, b.id});
      expect(service.errors, isEmpty);
    },
  );
  test('B16 auto download with unavailable episode', () async {
    final base = Track(id: '1', albumId: '5'),
        removed = Track(id: '2', albumId: '5'),
        third = Track(id: '3', albumId: '5');
    final results = <String>{}, tried = <String>[];
    var rows = [base];
    final service = AutoDownloadService(
      storage: storage,
      checkAccount: (_) {},
      loadCatalogue: (_, __, ___, ____) async => rows,
      hasTask: (_, id) => results.contains(id),
      enqueueNew: (_, t, __, ___) async {
        tried.add(t.id);
        if (t.id == removed.id)
          throw const XmlyException('content_removed', 'gone');
        results.add(t.id);
      },
    );
    addTearDown(service.close);
    final id = 'a' * 64;
    await service.setEnabled(id, '5', confirmed: true);
    rows = [base, removed, third];
    await service.scanAll();
    expect(results, {third.id});
    expect(service.errors.single, contains('1 集'));
    rows = [base, third];
    await service.scanAll();
    await service.scanAll();
    expect(results, {third.id});
    expect(tried, [removed.id, third.id]);
    expect(service.errors, isEmpty);
  });
  test('B16 newer history only supersedes the same chapter', () async {
    final local = _Local();
    addTearDown(local.close);
    final sent = <String>[];
    var pending = <String, dynamic>{
      for (final id in ['51', '52'])
        'xmly:$id': {
          'track': Track(id: id, albumId: '5').toJson(),
          'identity': local.identity,
          'started_at_ms': 100,
          'ended_at_ms': 3000,
          'position': 9.0,
          'attempted': true,
          'terminal': true,
        },
    };
    final service = OfficialProgress(
      client: () => local,
      enabled: () => true,
      readPending: (_) => pending,
      savePending: (_, v) async {
        pending = v;
      },
      historyFor: (client) => _History(client, sent.add, cloudId: 'xmly:52'),
    );
    var skipped = 0;
    await service.flush(retry: true, onSuperseded: () => skipped++);
    expect(skipped, 1);
    expect(sent, [local.identity]);
    expect(pending, isEmpty);
  });
  test('restore preview and records', () async {
    final accounts = AccountService(
      storage: storage,
      secrets: _Empty(),
      quiesceForRestore: () async {},
    );
    await accounts.load();
    addTearDown(accounts.close);
    final archive = ConfigArchive(storage: storage, accounts: accounts);
    await storage.transaction((state) {
      final older = <String, dynamic>{};
      ListeningHistory.save(older, Track(id: '51', title: 'A'), 95, 3000, 100);
      ListeningHistory.save(
        older,
        Track(id: '52', title: 'B'),
        100,
        3500,
        100,
        completed: true,
      );
      state['library']['anonymous'] = older;
    });
    final backup = await archive.export();
    await storage.transaction((state) {
      final library = <String, dynamic>{};
      ListeningHistory.save(
        library,
        Track(id: '51', title: 'A'),
        77,
        4000,
        100,
      );
      state['library']['anonymous'] = library;
    });
    final draft = await archive.inspect(backup);
    expect(draft.summary.join(), contains('合并收听历史'));
    await archive.restore(draft);
    final library = storage.state['library']['anonymous'];
    expect(library['listeningHistory']['xmly:51']['position'], 77);
    expect(library['playbackProgress']['xmly:51']['updatedAt'], 4000);
    expect(library['listeningHistory']['xmly:52']['title'], 'B');
    expect(library['playbackProgress']['xmly:52']['completed'], isTrue);
  });
  test('restore uses time even after a rewind and isolates accounts', () {
    final local = <String, dynamic>{}, remote = <String, dynamic>{};
    final first = Track(id: '51', title: 'A', albumId: '5'),
        second = Track(id: '52', title: 'B', albumId: '5');
    ListeningHistory.save(local, first, 20, 5000, 100);
    ListeningHistory.save(remote, first, 100, 2000, 100, completed: true);
    ListeningHistory.save(local, second, 30, 3000, 100);
    ListeningHistory.save(remote, second, 100, 4000, 100, completed: true);
    final result = ListeningHistory.restore(
      {'a': local, 'b': remote},
      {
        'a': remote,
        'c': {
          'playbackProgress': {
            'xmly:51': {'updatedAt': 6000, 'position': 10},
          },
        },
      },
    );
    expect(result['a']['listeningHistory']['xmly:51']['position'], 20);
    expect(result['a']['listeningHistory']['xmly:51']['completed'], isFalse);
    expect(result['a']['playbackProgress']['xmly:52']['completed'], isTrue);
    expect(result['b']['playbackProgress']['xmly:51']['position'], 100);
    expect(result['c']['playbackProgress']['xmly:51']['position'], 10);
  });
  test(
    'restore limits each account by time, even with unsorted legacy rows',
    () {
      final progress = {
        for (var i = 5001; i >= 1; i--)
          'xmly:$i': {'position': 1, 'updatedAt': i},
      };
      final result = ListeningHistory.restore({
        'a': {'playbackProgress': progress},
      }, {});
      final saved = result['a']['playbackProgress'] as Map;
      expect(saved.length, 5000);
      expect(saved.keys.first, 'xmly:2');
      expect(saved.keys.last, 'xmly:5001');
    },
  );
  for (final failFirst in [false, true]) {
    test(
      'manual retry respects consent and handles both accounts, partial failure=$failFirst',
      () async {
        final clients = [_Local('a'), _Local('b')];
        for (final client in clients) {
          addTearDown(client.close);
        }
        final sent = <String>[];
        var enabled = false;
        final pending = <String, Map<String, dynamic>>{
          for (final client in clients)
            client.identity: {
              'xmly:51': {
                'track': Track(id: 'xmly:51', albumId: '5').toJson(),
                'identity': client.identity,
                'started_at_ms': 100,
                'ended_at_ms': 3000,
                'position': 9.0,
                'attempted': client.identity == 'a',
                'terminal': true,
              },
            },
        };
        final progress = OfficialProgress(
          client: () => clients.first,
          retryClients: () => clients,
          enabled: () => enabled,
          readPending: (id) => pending[id]!,
          savePending: (id, v) async {
            pending[id] = v;
          },
          historyFor: (client) => _History(client, (identity) {
            sent.add(identity);
            if (failFirst && identity == 'a')
              throw const XmlyException('login_expired', 'expired');
          }),
        );
        await expectLater(
          progress.flush(retry: true),
          throwsA(isA<XmlyException>()),
        );
        enabled = true;
        await progress.flush();
        expect(sent, isEmpty);
        final retry = progress.flush(retry: true);
        if (failFirst) {
          await expectLater(
            retry,
            throwsA(
              isA<XmlyException>().having(
                (e) => e.code,
                'code',
                'history_sync_failed',
              ),
            ),
          );
        } else {
          await retry;
        }
        expect(sent, ['a', 'b']);
        expect(pending['a']!.isNotEmpty, failFirst);
        expect(pending['b'], isEmpty);
      },
    );
  }
}
