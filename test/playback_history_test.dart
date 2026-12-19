import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/services/listening_history.dart';
import 'package:xmgo/services/media_pipeline.dart';
import 'package:xmgo/services/official_progress.dart';
import 'package:xmgo/services/player_service.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

void main() {
  for (final scenario in [
    'openingRetry',
    'openingSeekRetry',
    'openingRestart',
    'failedRemoval',
    'failedClear',
    'itemFailureRetry',
    'itemFailureNext',
    'outputFailureRetry',
    'editLastAnchor',
    'editDrag',
    'editUndo',
    'editAppend',
    'editDistant',
    'editMixed',
    'editCustom',
    'editOtherOwner',
    'editDragLoop',
    'editHead',
    'reverse',
    'doubleReverse',
    'outpage',
    'distant',
    'sameOwner',
    'otherOwner',
    'delete',
    'deleteTail',
    'deleteHead',
    'deleteLoop',
    'deleteReverse',
    'zeroFile',
    'cloudCold',
    'cloudColdLocalNewer',
    'cloudColdDisabled',
    'cloudColdPaused',
    'cloudLateUpload',
    'cloudLateAhead',
    'cloudDeferred',
    'cloudDeferredSettled',
    'cloudDeferredSwitch',
    'cloudDeferredExit',
    'cloudDeferredExitDisabled',
    'cloudDeferredDisabled',
    'cloudSlow',
    'cloudFast',
    'cloudNoSync',
    'cloudSeek',
    'cloudSwitch',
    'cloudFailure',
    'cloudTimeout',
    'cloudStop',
    'cloudResume',
    'previousEdited',
    'freshAlbum',
    'outpageReverse',
    'outpageLoop',
    'untouched',
    'redundant',
    'move',
    'moveTail',
    'autoTail',
    'autoIntent_off',
    'autoIntent_single',
    'autoIntent_all',
    'autoIntent_shuffle',
    'loopTail',
    'custom',
    'lastPage',
    'mode',
    'preload',
  ]) {
    test('player $scenario', () async {
      final directory = await Directory.systemTemp.createTemp('xmgo-history-');
      final storage = await AppStorage.open(directory.path);
      final online = scenario.startsWith('cloud') ? _Online() : null;
      if (online != null) addTearDown(online.close);
      final accounts = online == null
          ? _PrefetchAccounts(storage)
          : _Login(storage, online);
      final count =
          const {
            'untouched',
            'redundant',
            'move',
            'moveTail',
            'autoTail',
            'loopTail',
            'custom',
            'lastPage',
            'mode',
            'preload',
          }.contains(scenario)
          ? 201
          : 402;
      final tracks = [
        for (var n = 1; n <= count; n++)
          Track.fromApi({
            'trackId': '5$n',
            'title': n == 1 ? '离线章节' : '下一集',
            'albumId': '5',
            'duration': 300,
          }, position: n),
      ];
      final client = _Catalogue(scenario, tracks);
      final driver = _Driver();
      final track = tracks.first;
      final path = (await File('${directory.path}/test.m4a').writeAsBytes([1]))
          .path;
      final downloads = _Downloads([
        for (final chapter in tracks)
          DownloadTask(
            id: 'local${chapter.number}',
            accountIdentity: 'anonymous',
            track: chapter,
            rootDirectory: directory.path,
            settings: {},
            createdAt: DateTime.now(),
            state: DownloadState.completed,
            finalPath: path,
          ),
      ]);
      final ledger = UsageLedger(
        storage: storage,
        clientFor: accounts.clientFor,
      );
      var now = DateTime.now();
      final player = PlayerService(
        clock: () => now,
        storage: storage,
        accounts: accounts,
        ledger: ledger,
        downloads: downloads,
        pipeline: _Pipeline(),
        anonymous: client,
        driver: driver,
      );
      addTearDown(() async {
        await player.close();
        await accounts.close();
        client.close();
        await storage.close();
        await directory.delete(recursive: true);
      });
      await accounts.load();
      await ledger.load();
      if (scenario.startsWith('opening') || scenario.startsWith('failed')) {
        await storage.transaction((state) {
          final library = <String, dynamic>{};
          ListeningHistory.save(
            library,
            track,
            120,
            now.millisecondsSinceEpoch - 10000,
            300,
          );
          state['library']['anonymous'] = library;
          state['queue'] = PlaybackQueue(
            tracks: tracks.take(3).toList(),
            cursor: 0,
            sourceAlbumId: '',
          ).toJson();
        });
        await player.load();
        await player.resume();
        expect(driver.start, 120);
        final epoch = player.playbackEpoch;
        Future<void> observe(AudioSnapshot event, bool Function() done) async {
          final change = player.changes.firstWhere((_) => done());
          driver.events.add(event);
          await change.timeout(const Duration(seconds: 4));
        }

        final target = switch (scenario) {
          'openingRestart' => 0.0,
          'openingSeekRetry' => 155.0,
          _ => 120.0,
        };
        if (target != 120) await player.seek(target);
        await observe(
          AudioSnapshot(epoch: epoch, buffering: true),
          () => player.buffering,
        );
        expect(player.position, target);
        // A second zero may arrive after AVPlayer learns the duration.
        await observe(
          AudioSnapshot(epoch: epoch, duration: 300),
          () => !player.buffering,
        );
        await observe(
          AudioSnapshot(epoch: epoch, buffering: true, duration: 300),
          () => player.buffering,
        );
        await observe(
          AudioSnapshot(epoch: epoch, error: '播放中断'),
          () => player.error != null,
        );
        if (scenario.startsWith('failed')) {
          await player.removeQueueItem(2);
          expect(player.error, '播放中断');
          if (scenario == 'failedRemoval') {
            await player.removeQueueItem(0);
          } else {
            await player.clearQueue();
            expect(player.error, isNull);
            await player.addToQueue(tracks[1]);
          }
          expect(player.current?.id, tracks[1].id);
          expect(player.error, isNull);
          expect(player.warning, isNull);
          expect(player.position, 0);
          return;
        }
        await player.resume();
        expect(driver.start, target);
        expect(player.error, isNull);
        await observe(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            playing: true,
            position: driver.start! + 5,
            duration: 300,
          ),
          () => player.playing,
        );
        await player.pause();
        final history =
            storage.state['library']['anonymous']['playbackProgress'];
        expect(history[track.id]['position'], target + 5);
        return;
      }
      await player.load();
      if (scenario == 'itemFailureRetry' ||
          scenario == 'itemFailureNext' ||
          scenario == 'outputFailureRetry') {
        await player.playAlbum(
          '5',
          '51',
          track: track,
          accountIdentity: 'anonymous',
        );
        Future<void> startAt(double position) async {
          final started = player.changes.firstWhere((_) => player.playing);
          driver.events.add(
            AudioSnapshot(
              epoch: player.playbackEpoch,
              position: position,
              duration: 300,
              playing: true,
            ),
          );
          await started.timeout(const Duration(seconds: 4));
        }

        // Reach the fourth chapter by the real completion path.
        for (var i = 0; i < 3; i++) {
          await startAt(10);
          final plays = driver.plays;
          final advanced = player.changes.firstWhere(
            (_) => driver.plays > plays,
          );
          driver.events.add(
            AudioSnapshot(
              epoch: player.playbackEpoch,
              position: 300,
              duration: 300,
              completed: true,
            ),
          );
          await advanced.timeout(const Duration(seconds: 4));
        }
        expect(player.current?.id, tracks[3].id);
        await startAt(42);
        final epoch = player.playbackEpoch;
        final plays = driver.plays;
        final inPlace = scenario == 'outputFailureRetry';
        final failed = AudioSnapshot(
          epoch: epoch,
          error: '音频测试故障',
          retryInPlace: inPlace,
        );
        final buffering = player.changes.firstWhere((_) => player.buffering);
        driver.events.add(
          AudioSnapshot(
            epoch: epoch,
            position: 42,
            duration: 300,
            buffering: true,
          ),
        );
        await buffering.timeout(const Duration(seconds: 4));
        final pauses = driver.pauses;
        final stopped = player.changes.firstWhere((_) => player.error != null);
        driver.events.add(failed);
        if (!inPlace) {
          // Simulate a repeated device error and a late completion on the same item.
          driver.events.add(failed);
          driver.events.add(
            AudioSnapshot(
              epoch: epoch,
              position: 300,
              duration: 300,
              completed: true,
            ),
          );
        }
        await stopped.timeout(const Duration(seconds: 4));
        await player.tick();
        expect(player.error, '音频测试故障');
        expect(player.playing, isFalse);
        expect(player.buffering, isFalse);
        expect(driver.pauses, pauses, reason: 'the driver already stopped');
        expect(player.position, 42);
        expect(driver.plays, plays);
        if (scenario == 'itemFailureNext') {
          await player.next();
          expect(player.current?.id, tracks[4].id);
        } else {
          await player.resume();
          expect(player.current?.id, tracks[3].id);
          if (!inPlace) expect(driver.start, 42);
        }
        expect(player.playbackEpoch == epoch, inPlace);
        expect(driver.plays, plays + 1);
        expect(driver.userInitiated, isTrue);
        if (!inPlace) driver.events.add(failed);
        await startAt(45);
        expect(player.error, isNull);
        expect(player.playing, isTrue);
        return;
      }
      if (scenario.startsWith('autoIntent_')) {
        await player.playUpdates([tracks[1], track], track.id);
        expect(driver.userInitiated, isTrue);
        await player.setPlaybackMode(scenario.split('_').last);
        final epoch = player.playbackEpoch;
        final playing = player.changes.firstWhere((_) => player.playing);
        driver.events.add(
          AudioSnapshot(
            epoch: epoch,
            playing: true,
            position: 10,
            duration: 300,
          ),
        );
        await playing.timeout(const Duration(seconds: 3));
        final plays = driver.plays;
        final advanced = player.changes.firstWhere((_) => driver.plays > plays);
        driver.events.add(
          AudioSnapshot(
            epoch: epoch,
            completed: true,
            position: 300,
            duration: 300,
          ),
        );
        await advanced.timeout(const Duration(seconds: 4));
        expect(driver.userInitiated, isFalse);
        await player.pause();
        await player.resume();
        expect(driver.userInitiated, isTrue);
        return;
      }
      if (online != null) {
        final owner = online.identity;
        await storage.transaction((state) {
          state['settings']['playback'] = {
            'syncHistory': scenario != 'cloudNoSync',
          };
        });
        Future<void> until(bool Function() ready) async {
          for (var i = 0; i < 300 && !ready(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(ready(), isTrue);
        }

        if (scenario.startsWith('cloudCold') ||
            scenario.startsWith('cloudLate') ||
            scenario.startsWith('cloudDeferred')) {
          final cold = scenario.startsWith('cloudCold');
          final late = scenario.startsWith('cloudLate');
          final deferred = scenario.startsWith('cloudDeferred');
          final disabled = scenario.endsWith('Disabled');
          online.noMatch = deferred;
          if (scenario == 'cloudLateAhead') online.remotePosition = 10;
          await storage.transaction((state) {
            final library = <String, dynamic>{};
            if (!deferred)
              ListeningHistory.save(
                library,
                track,
                30,
                now.millisecondsSinceEpoch -
                    (scenario == 'cloudColdLocalNewer' ? 10000 : 120000),
                300,
              );
            state['library'][owner] = library;
            state['queue'] = PlaybackQueue(
              tracks: [track],
              cursor: 0,
              sourceAlbumId: '',
              accountIdentities: {track.id: owner},
            ).toJson();
            state['settings']['playback'] = {
              'syncHistory': !disabled,
              'disableCloudResume': cold && disabled,
            };
          });
          Future<void> sample(double pos) async {
            now = now.add(const Duration(seconds: 1));
            final ready = player.changes.firstWhere(
              (_) => player.position == pos && player.playing,
            );
            driver.events.add(
              AudioSnapshot(
                epoch: player.playbackEpoch,
                position: pos,
                duration: 300,
                playing: true,
              ),
            );
            await ready.timeout(const Duration(seconds: 3));
          }

          if (cold && scenario != 'cloudColdPaused') {
            online.gate.complete();
            await player.reload();
            await player.resume();
            if (disabled) {
              expect(player.position, 30);
              expect(online.reads, 0);
              return;
            }
            if (scenario == 'cloudColdLocalNewer') {
              await until(() => online.reads > 0);
              await player.pause();
              expect(player.position, 30);
              expect(driver.lastSeek, isNull);
              return;
            }
            await until(() => player.position == 120);
            await sample(121);
            await player.pause();
            await until(() => online.writes == 1);
            expect(online.lastUpload, contains('"breakSecond":"121"'));
            return;
          }
          await player.playTrack(track, accountIdentity: owner);
          await online.requested.future.timeout(const Duration(seconds: 3));
          await sample(deferred ? 1 : 31);
          if (scenario == 'cloudDeferredSettled') {
            online.gate.complete();
            // The read returns between consecutive audio samples.
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          if (late) {
            await Future<void>.delayed(const Duration(milliseconds: 2250));
            online.gate.complete();
            await sample(32);
          }
          await player.pause();
          if (scenario == 'cloudDeferredSwitch') {
            await player.playTrack(tracks[1], accountIdentity: owner);
          } else if (scenario.startsWith('cloudDeferredExit')) {
            await player.quiesce();
          }
          if (scenario.startsWith('cloudDeferredExit') ||
              scenario == 'cloudDeferredSwitch') {
            final row =
                storage.state['library'][owner]['listeningHistory'][track.id];
            expect(row['position'], 1);
            expect(row['updatedAt'], now.millisecondsSinceEpoch);
            expect(online.writes, 0);
          }
          if (!online.gate.isCompleted) online.gate.complete();
          if (deferred) {
            await until(
              () =>
                  storage.state['library'][owner]?['playbackProgress']?[track
                      .id]?['position'] ==
                  1,
            );
            if (!disabled) await until(() => online.writes == 1);
            await player.pause();
            expect(online.writes, disabled ? 0 : 1);
            if (!disabled)
              expect(online.lastUpload, contains('"breakSecond":"1"'));
            if (scenario == 'cloudDeferredSwitch') {
              expect(player.current?.id, tracks[1].id);
              expect(online.lastUpload, contains('"childId":"51"'));
            }
            return;
          }
          if (!late) await until(() => player.position == 120);
          if (late) {
            await until(
              () =>
                  online.reads >= 2 &&
                  (storage.state['officialProgress'][owner] as Map?)?.isEmpty ==
                      true,
            );
            expect(online.writes, online.remotePosition == 10 ? 1 : 0);
            if (online.remotePosition == 10) return;
          }
          await player.quiesce();
          await player.reload();
          await player.resume();
          await until(() => player.position == 120);
          expect(online.writes, 0);
          return;
        }
        if (scenario == 'cloudFast') online.gate.complete();
        await player.playTrack(track, accountIdentity: owner);
        await online.requested.future.timeout(const Duration(seconds: 3));
        if (scenario == 'cloudFast') await until(() => driver.lastSeek == 120);
        if (scenario == 'cloudSeek') await player.seek(45);
        now = now.add(const Duration(seconds: 1));
        final pos = (driver.lastSeek ?? 0) + 1;
        final ready = player.changes.firstWhere(
          (_) => player.position == pos && player.playing,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: pos,
            duration: 300,
            playing: true,
          ),
        );
        await ready.timeout(const Duration(seconds: 3));
        await player.pause();
        if (scenario == 'cloudStop') {
          await player.quiesce();
          await player.reload();
          expect(player.position, 1);
          online.gate.complete();
          await player.resume();
          await until(() => player.position == 120);
          await until(
            () =>
                (storage.state['officialProgress'][owner] as Map?)?.isEmpty ==
                true,
          );
          expect(online.writes, 0);
          return;
        }
        if (scenario == 'cloudResume') await player.resume();
        if (scenario == 'cloudSwitch') {
          await player.playTrack(tracks[1], accountIdentity: 'anonymous');
          online.gate.complete();
          await player.pause();
          expect(player.current?.id, tracks[1].id);
          expect(driver.lastSeek, isNull);
          return;
        }
        if (scenario == 'cloudFailure') {
          online.gate.completeError(const XmlyException('network', 'mock'));
        } else if (!online.gate.isCompleted && scenario != 'cloudTimeout') {
          online.gate.complete();
        }
        dynamic saved() =>
            storage.state['library'][owner]?['playbackProgress']?[track
                .id]?['position'];
        if (scenario == 'cloudSeek' ||
            scenario == 'cloudFast' ||
            scenario == 'cloudFailure' ||
            scenario == 'cloudTimeout') {
          await until(() => saved() == pos);
          if (scenario == 'cloudTimeout') online.gate.complete();
          expect(
            driver.lastSeek,
            scenario == 'cloudSeek'
                ? 45
                : scenario == 'cloudFast'
                ? 120
                : null,
          );
          return;
        }
        await until(() => player.position == 120);
        if (scenario != 'cloudResume') expect(player.playing, isFalse);
        expect(saved(), isNot(1));
        expect(online.writes, 0);
        driver.lastSeek = null;
        await player.playTrack(track, accountIdentity: owner);
        await until(() => player.position == 120);
        expect(driver.start == 120 || driver.lastSeek == 120, isTrue);
        return;
      }
      if (scenario == 'zeroFile') {
        await File(path).writeAsBytes([]);
        await expectLater(
          player.playLocal(downloads.tasks.first.id),
          throwsA(
            isA<XmlyException>().having((e) => e.code, 'code', 'file_missing'),
          ),
        );
        expect(driver.uri, isNull);
        expect(driver.plays, 0);
        return;
      }
      if (scenario == 'mode') {
        await player.addToQueue(track);
        await storage.transaction((state) {
          state['settings']['playback'] = {
            'autoNext': false,
            'loopMode': 'off',
          };
          state['settings']['albumOverrides'] = {
            '5': {'autoNext': false, 'loopMode': 'off', 'skipOutroSeconds': 25},
          };
        });
        await player.applySettings();
        await player.setPlaybackMode('off');
        expect(player.effectiveSettings.autoNext, isFalse);
        expect(
          storage.state['settings']['albumOverrides']['5']['loopMode'],
          'off',
        );
        await player.setPlaybackMode('all');
        expect(player.effectiveSettings.loopMode, 'all');
        expect(player.effectiveSettings.autoNext, isFalse);
        expect(storage.state['settings']['playback']['autoNext'], isFalse);
        expect(
          storage.state['settings']['albumOverrides']['5']['autoNext'],
          isFalse,
        );
        expect(player.effectiveSettings.skipOutroSeconds, 25);
        return;
      }
      if (scenario == 'preload') {
        final next = tracks[1];
        downloads.tasks.removeWhere((e) => e.track.id == next.id);
        final other = 'b' * 64;
        await player.playUpdates(
          [next, track],
          track.id,
          accountIdentities: {track.id: 'anonymous', next.id: other},
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 257,
            duration: 300,
            playing: true,
          ),
        );
        expect(
          await Future.any([accounts.requested.future, client.requested.future])
              .timeout(const Duration(seconds: 3)),
          other,
        );
        return;
      }
      await player.playAlbum(
        '5',
        '51',
        track: track,
        accountIdentity: scenario == 'sameOwner' ? null : 'anonymous',
      );
      if (scenario.startsWith('edit')) {
        if (scenario == 'editLastAnchor') {
          await player.playAlbum(
            '5',
            tracks[400].id,
            track: tracks[400],
            accountIdentity: 'anonymous',
          );
          await player.playNext(tracks.first);
          await player.removeQueueItem(2);
          await player.removeQueueItem(0);
          await player.quiesce();
          await player.reload();
          expect(player.current?.orderNo, 1);
          await player.next();
          expect(player.current?.orderNo, 2);
          expect(player.queueSource, 'album');
          return;
        }
        if (scenario == 'editOtherOwner' || scenario == 'editCustom') {
          final foreign = scenario == 'editCustom';
          await player.addToQueue(
            foreign ? Track(id: '777', albumId: '7') : tracks[200],
            accountIdentity: foreign ? 'anonymous' : 'b' * 64,
          );
          await player.moveQueueItem(4, 12);
          expect(player.queueSource, 'custom');
          expect(player.albumPage, isNull);
          return;
        }
        if (scenario == 'editAppend' || scenario == 'editDistant') {
          await player.addToQueue(
            tracks[scenario == 'editAppend' ? 200 : 400],
            accountIdentity: 'anonymous',
          );
        } else if (scenario == 'editMixed') {
          await player.playNext(tracks[201]);
          await player.moveQueueItem(1, 3);
          await player.removeQueueItem(12);
        } else if (scenario == 'editHead') {
          await player.moveQueueItem(0, 199);
          expect(player.current?.orderNo, 1);
          expect(player.cursor, 199);
        } else {
          await player.moveQueueItem(8, 1);
          if (scenario == 'editUndo') await player.moveQueueItem(1, 8);
        }
        final expected = player.queue.map((t) => t.id).toList();
        expect(client.pages, [1]);
        await player.quiesce();
        await player.reload();
        await player.playQueueItem(player.queue.length - 1);
        if (scenario == 'editDragLoop') await player.setPlaybackMode('all');
        await player.next();
        expect(player.current?.orderNo, scenario == 'editAppend' ? 202 : 201);
        expect(player.queueSource, 'album');
        expect(player.queue.take(expected.length).map((t) => t.id), expected);
        if (scenario == 'editDistant') {
          await player.playQueueItem(
            player.queue.indexWhere((t) => t.orderNo == 400),
          );
          await player.next();
          expect(player.current?.orderNo, 402);
        }
        expect(
          player.queue.map((t) => t.id).toSet(),
          hasLength(player.queue.length),
        );
        return;
      }
      if (scenario == 'previousEdited') {
        await player.playAlbum('5', tracks[200].id, track: tracks[200]);
        await player.removeQueueItem(0);
        await player.playNext(tracks[199]);
        await player.previous();
        expect(player.current?.orderNo, 199);
        expect(player.queue.where((t) => t.orderNo == 200), hasLength(1));
        expect(player.queue.where((t) => t.orderNo == 201), isEmpty);
        return;
      }
      if (scenario == 'freshAlbum') {
        await player.removeQueueItem(90);
        await player.playNext(tracks[200]);
        await player.playAlbum('5', '51', track: track);
        await player.playQueueItem(199);
        await player.next();
        expect(player.current?.orderNo, 201);
        expect(player.queue[90].orderNo, 91);
        return;
      }
      if (scenario == 'outpageLoop' || scenario == 'outpageReverse') {
        await player.playNext(tracks[400]);
        await player.removeQueueItem(20);
        final expected = [
          ...player.queue,
          ...tracks.skip(200).where((t) => t.orderNo != 401),
        ].map((t) => t.id).toList();
        if (scenario == 'outpageLoop') {
          await player.playQueueItem(player.queue.length - 1);
          await player.setPlaybackMode('all');
          await player.next();
          expect(player.current?.orderNo, 201);
          expect(player.queue.map((t) => t.id), expected);
        } else {
          await player.reverseQueue();
          expect(player.queue.map((t) => t.id), expected.reversed);
        }
        return;
      }
      if (scenario == 'reverse' || scenario == 'doubleReverse') {
        await player.playNext(tracks[8]);
        final expected = [
          ...player.queue,
          ...tracks.skip(200),
        ].map((t) => t.id).toList();
        await player.reverseQueue();
        if (scenario == 'doubleReverse') await player.reverseQueue();
        expect(
          player.queue.map((t) => t.id),
          scenario == 'doubleReverse' ? expected : expected.reversed,
        );
        expect(player.current?.id, track.id);
        return;
      }
      if (scenario == 'otherOwner') {
        await player.playNext(tracks[8], accountIdentity: 'c' * 64);
        expect(player.queueSource, 'custom');
        expect(
          PlaybackQueue.fromJson(storage.state['queue'])
              .accountIdentities[tracks[8].id],
          'c' * 64,
        );
        return;
      }
      if (scenario.startsWith('delete') ||
          const {'outpage', 'distant', 'sameOwner'}.contains(scenario)) {
        final removed = switch (scenario) {
          'deleteHead' => 0,
          'deleteTail' => 199,
          _ => 90,
        };
        final deletion = scenario.startsWith('delete');
        final target =
            tracks[scenario == 'distant'
                ? 400
                : scenario == 'outpage'
                ? 200
                : 1];
        if (deletion) {
          await player.removeQueueItem(removed);
        } else {
          await player.playNext(target, accountIdentity: 'anonymous');
          expect(player.queue[1].id, target.id);
        }
        await player.quiesce();
        await player.reload();
        if (scenario == 'deleteReverse') {
          await player.reverseQueue();
          expect(
            player.queue.map((t) => t.id),
            tracks.reversed.where((t) => t != tracks[removed]).map((t) => t.id),
          );
          return;
        }
        await player.playQueueItem(
          player.queue.indexWhere(
            (t) => t.orderNo == (removed == 199 ? 199 : 200),
          ),
        );
        if (scenario == 'deleteLoop') await player.setPlaybackMode('all');
        await player.next();
        expect(player.current?.orderNo, scenario == 'outpage' ? 202 : 201);
        if (scenario == 'distant') {
          await player.playQueueItem(
            player.queue.indexWhere((t) => t.orderNo == 400),
          );
          await player.next();
          expect(player.current?.orderNo, 402);
        }
        expect(player.queue.where((t) => t.id == target.id), hasLength(1));
        if (deletion)
          expect(
            player.queue.map((t) => t.id),
            isNot(contains(tracks[removed].id)),
          );
        return;
      }
      if (scenario == 'custom') {
        final other = Track(id: '707', albumId: '707');
        await player.playNext(other);
        expect(player.queueSource, 'custom');
        expect(player.queue[1].id, other.id);
        expect(player.albumTotal, isNull);
        return;
      }
      if (scenario == 'lastPage') {
        await player.next();
        await player.playNext(tracks[199]);
        await player.refreshAlbumTail('5');
        await player.playNext(tracks.last);
        await player.refreshAlbumTail('5');
        expect(player.queue.length, 201);
        expect(player.queue[2].id, tracks.last.id);
        expect(player.queue[3].id, tracks[199].id);
        expect(client.pages, [1, 2, 2]);
        return;
      }
      final target = switch (scenario) {
        'move' => tracks[8],
        'autoTail' || 'moveTail' || 'loopTail' => tracks[199],
        _ => tracks[1],
      };
      if (scenario != 'untouched') await player.playNext(target);
      expect(player.queue[1].id, target.id);
      expect(player.queueSource, 'album');
      expect(player.albumTotal, 201);
      await player.quiesce();
      await player.reload();
      await player.playQueueItem(199);
      if (scenario == 'loopTail') await player.setPlaybackMode('all');
      if (scenario == 'autoTail') {
        final playing = player.changes.firstWhere(
          (_) => player.position == 120 && player.playing,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 120,
            duration: 300,
            playing: true,
          ),
        );
        await playing.timeout(const Duration(seconds: 3));
        final plays = driver.plays;
        final ready = player.changes.firstWhere(
          (_) => player.current?.orderNo == 201 && driver.plays > plays,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 300,
            duration: 300,
            completed: true,
          ),
        );
        await ready.timeout(const Duration(seconds: 4));
        expect(driver.userInitiated, isFalse);
      } else {
        await player.next();
        expect(driver.userInitiated, isTrue);
      }
      expect(player.current!.orderNo, 201);
      expect(
        player.queue.map((t) => t.id).toSet(),
        tracks.map((t) => t.id).toSet(),
      );
      expect(client.pages, scenario == "loopTail" ? [1, 1, 2] : [1, 2]);
    });
  }

  const global = {'skipIntroSeconds': 15, 'skipOutroSeconds': 30};
  final skip = PlaybackSettings.resolve(global);
  test('seeks in the body or intro still skip the outro exactly once', () {
    final policy = PlaybackPolicy();
    expect(policy.start(duration: 300, settings: skip), 15);
    for (final position in [60.0, 180.0, 5.0, 269.9]) {
      policy.manualSeek(position);
      expect(policy.introSeekPosition(position), isNull);
      expect(policy.observe(position), isFalse);
    }
    expect(policy.observe(270, allowCompletion: false), isFalse);
    expect(policy.observe(270), isTrue);
    expect(policy.observe(300, completed: true), isFalse);
  });
  test('seeking into the outro opts out until another seek or chapter', () {
    final p = PlaybackPolicy()..start(duration: 300, settings: skip);
    p.manualSeek(270);
    expect(p.observe(294), isFalse);
    p.manualSeek(20);
    expect(p.observe(270), isTrue);
    p.start(duration: 300, settings: skip);
    p.manualSeek(290);
    expect(p.observe(299), isFalse);
    expect(p.observe(300), isTrue);
    p.start(duration: 300, settings: skip);
    expect(p.observe(270), isTrue);
  });
  test(
    'first real duration and a source reopen preserve the chosen target',
    () {
      final p = PlaybackPolicy()..start(duration: 0, settings: skip);
      p.manualSeek(269);
      p.start(
        duration: 300,
        settings: skip,
        resumePosition: 271,
        manualReplay: true,
        manualSeekTarget: p.manualSeekTarget,
      );
      expect(p.observe(271), isTrue);
      p.start(duration: 0, settings: skip);
      p.manualSeek(280);
      expect(p.observe(281, duration: 300), isFalse);
      p.start(duration: 300, settings: skip, manualReplay: true);
      expect(p.observe(299), isFalse);
    },
  );
  test('album zero, album override, live edits and short-track guard', () {
    final p = PlaybackPolicy()
      ..start(
        duration: 300,
        settings: PlaybackSettings.resolve(global, {'skipOutroSeconds': 0}),
      );
    p.manualSeek(60);
    expect(p.observe(270), isFalse);
    p.updateSettings(
      PlaybackSettings.resolve(global, {'skipOutroSeconds': 20}),
    );
    expect(p.observe(279), isFalse);
    expect(p.observe(280), isTrue);
    p.start(duration: 45, settings: skip);
    expect(p.warning, isNotNull);
    expect(p.observe(44), isFalse);
  });

  test('merge per chapter, using listen time, source and visible accounts', () {
    final local = <String, dynamic>{};
    final t = Track(
      id: '41',
      albumId: '1',
      title: '第一集',
      intro: 'description',
      raw: {'extra': 'unused'},
    );
    ListeningHistory.save(local, t, 80, 2000, 100);
    ListeningHistory.save(
      local,
      Track(id: '42', albumId: '1', title: '第二集'),
      12,
      3000,
      100,
    );
    ListeningHistory.save(local, t, 10, 4000, 100);
    expect(local['playbackProgress']['xmly:41'], {
      'position': 10.0,
      'updatedAt': 4000,
    });
    expect(local['listeningHistory']['xmly:41'], isNot(contains('raw')));
    expect(local['listeningHistory']['xmly:41'], isNot(contains('intro')));
    final rows = ListeningHistory.merge(
      libraries: {
        'a': local,
        'removed': {
          'playbackProgress': {
            'xmly:57': {'position': 60, 'updatedAt': 9999},
          },
        },
        'anonymous': {
          'playbackProgress': {
            'xmly:44': {'position': 6, 'updatedAt': 1000},
            'invalid': {'position': 2, 'updatedAt': 999},
          },
        },
      },
      accounts: ['a', 'b'],
      cloud: [
        for (final id in [41, 42, 43])
          {
            'track_id': 'xmly:$id',
            'album_id': '1',
            'accountIdentity': 'b',
            'title': '云端$id',
            'position': 45,
            'updated_at': id == 42 ? 5 : 4,
          },
      ],
      knownTracks: [Track(id: '44', title: '旧版章节')],
    );
    expect(rows.map((r) => r.track.number), ['42', '41', '43', '44']);
    expect(rows.first.identity, 'b');
    expect(rows.first.fromCloud, isTrue);
    expect(rows[1].identity, 'a');
    expect(rows[1].position, 10);
    expect(rows[1].fromCloud, isFalse);
    expect(rows.last.track.title, '旧版章节');
  });

  test(
    'sync retains legacy pending chapters and revisits in listening order',
    () async {
      final c = XmlyClient();
      addTearDown(c.close);
      var now = DateTime(2026, 12, 14);
      var enabled = false;
      Map<String, dynamic> pending = {};
      final sync = _Offline(
        client: () => c,
        readPending: (_) => pending,
        savePending: (_, v) async {
          pending = v;
        },
        enabled: () => enabled,
        clock: () => now,
      );
      Future<void> listen(String id) async {
        sync.start(
          'player',
          Track(id: id, title: 'Chapter $id', albumId: '1', duration: 300),
          c.identity,
        );
        now = now.add(const Duration(seconds: 20));
        await sync.observe('player', 20, actual: true);
        await sync.observe('player', 20, terminal: true);
      }

      await listen('40');
      expect(pending, isEmpty);
      enabled = true;
      await listen('41');
      pending['1'] = pending.remove('xmly:41');
      await listen('42');
      await listen('43');
      await listen('41');
      expect(pending.values.map((v) => v['track']['id']), [
        'xmly:42',
        'xmly:43',
        'xmly:41',
      ]);
    },
  );

  test(
    'enabling or extending an outro does not retroactively override skipping',
    () {
      for (final before in [0, 10]) {
        final p = PlaybackPolicy()
          ..start(
            duration: 300,
            settings: PlaybackSettings.resolve({'skipOutroSeconds': before}),
          );
        p.manualSeek(275);
        p.updateSettings(skip);
        expect(p.observe(276), isTrue);
        expect(p.observe(299), isFalse);
      }
      final p = PlaybackPolicy()..start(duration: 300, settings: skip);
      p.manualSeek(287);
      p.updateSettings(PlaybackSettings.resolve({'skipOutroSeconds': 20}));
      expect(p.observe(295), isFalse);
    },
  );

  for (final scenario in [
    'offline',
    'offline_reopen',
    'offline_restored',
    'offline_manual',
    'online',
    'invalid_album',
    'slow',
    'duration',
    'paused_seek',
    'relocate',
  ]) {
    final offline = scenario.startsWith('offline');
    test('history playback with $scenario', () async {
      final directory = await Directory.systemTemp.createTemp('xmgo-history-');
      final storage = await AppStorage.open(directory.path);
      final accounts = AccountService(storage: storage, secrets: _Secrets());
      final tracks = [
        for (final n in [1, 2])
          Track.fromApi({
            'trackId': '5$n',
            'title': n == 1 ? '离线章节' : '下一集',
            'albumId': '5',
            'duration': 300,
          }, position: n),
      ];
      final client = _Catalogue(scenario, tracks);
      final driver = _Driver();
      final track = tracks.first;
      final downloads = _Downloads([
        for (final chapter in tracks)
          DownloadTask(
            id: 'local${chapter.number}',
            accountIdentity: 'anonymous',
            track: chapter,
            rootDirectory: directory.path,
            settings: {},
            createdAt: DateTime.now(),
            state: DownloadState.completed,
            finalPath: (await File(
              '${directory.path}/${chapter.number}.m4a',
            ).writeAsBytes([1])).path,
          ),
      ]);
      final ledger = UsageLedger(
        storage: storage,
        clientFor: accounts.clientFor,
      );
      var now = DateTime.now();
      final player = PlayerService(
        clock: () => now,
        storage: storage,
        accounts: accounts,
        ledger: ledger,
        downloads: downloads,
        pipeline: _Pipeline(),
        anonymous: client,
        driver: driver,
      );
      addTearDown(() async {
        await player.close();
        await accounts.close();
        client.close();
        await storage.close();
        await directory.delete(recursive: true);
      });
      await accounts.load();
      await ledger.load();
      await player.load();
      if (scenario == 'offline_restored') {
        await player.addToQueue(track);
        await player.reload();
        await player.setSkipSegments(introSeconds: 0, outroSeconds: 0);
        await player.seek(275);
        await player.setSkipSegments(introSeconds: 0, outroSeconds: 30);
        expect(storage.state['library']['anonymous'], isNull);
        await player.resume();
        expect(driver.start, 275);
        final updated = player.changes.firstWhere(
          (_) => player.position == 276,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 276,
            duration: 300,
            playing: true,
          ),
        );
        await updated.timeout(const Duration(seconds: 3));
        expect(player.playing, isFalse);
        return;
      }
      if (scenario == 'duration') {
        await player.setSkipSegments(introSeconds: 0, outroSeconds: 30);
      }
      await player.playAlbum(
        '5',
        '51',
        track: track,
        accountIdentity: 'anonymous',
        allowOfflineHistory: true,
        historyProgress: (
          position: scenario == "duration" ? 273.0 : 35.0,
          updatedAt: 2000,
          fromCloud: false,
        ),
      );
      expect(driver.uri, Uri.file(downloads.tasks.first.finalPath!));
      if (scenario == 'duration') {
        final ready = player.changes.firstWhere((_) => player.position == 273);
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 0,
            duration: 306,
            playing: true,
          ),
        );
        await ready.timeout(const Duration(seconds: 3));
        expect(driver.lastSeek, 273);
        return;
      }
      if (scenario == 'relocate') {
        expect(player.albumPage, 2);
        expect(player.current?.id, track.id);
        expect(client.pages, [1, 2]);
        return;
      }
      if (scenario == 'invalid_album' || scenario == 'slow') {
        expect(player.queue.length, 1);
        expect(driver.start, 35);
        return;
      }
      expect(player.queue.length, offline ? 1 : 2);
      expect(driver.start, 35);
      expect(storage.state['library']['anonymous'], isNull);
      final observed = player.changes.firstWhere((_) => player.position == 45);
      driver.events.add(
        AudioSnapshot(
          epoch: player.playbackEpoch,
          position: 45,
          duration: 300,
          playing: true,
        ),
      );
      await observed.timeout(const Duration(seconds: 3));
      await player.pause();
      final library = storage.state['library']['anonymous'];
      expect(library['playbackProgress'][track.id]['position'], 45);
      expect(library['listeningHistory'][track.id]['position'], 45);
      expect(library['listeningHistory'][track.id]['title'], '离线章节');
      expect(storage.state['officialProgress'], isEmpty);
      if (scenario == 'paused_seek') {
        await player.seek(235);
        final changed = player.changes.first;
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 235,
            duration: 300,
            playing: false,
          ),
        );
        await changed.timeout(const Duration(seconds: 3));
        await player.playTrack(tracks.last);
        final last =
            storage.state['library']['anonymous']['listeningHistory'][track.id];
        expect(last['position'], 45);
        expect(
          last['updatedAt'],
          library['listeningHistory'][track.id]['updatedAt'],
        );
        return;
      }

      await player.setSkipSegments(introSeconds: 0, outroSeconds: 30);
      await player.resume();
      Future<void> observe(double position) async {
        final ready = player.changes.firstWhere(
          (_) => player.position == position,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: position,
            duration: 300,
            playing: true,
          ),
        );
        await ready.timeout(const Duration(seconds: 3));
      }

      await player.seek(275);
      await observe(276);
      expect(player.playing, isTrue);
      await player.seekBackward();
      await player.seek(45);
      await player.seekForward();
      await observe(269);
      expect(player.playing, isTrue);
      if (offline) {
        await observe(270);
        expect(player.playing, isFalse);
        final revision = player.historyRevision;
        now = now.add(const Duration(seconds: 1));
        final lateEvent = player.changes.firstWhere(
          (_) => player.position == 300,
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 300,
            duration: 300,
            completed: true,
          ),
        );
        await lateEvent.timeout(const Duration(seconds: 3));
        for (var n = 0; n < 3; n++) {
          now = now.add(const Duration(seconds: 5));
          await player.tick();
          expect(player.historyRevision, revision);
        }
        await player.pause();
        expect(player.historyRevision, revision);
        if (scenario == 'offline_reopen' || scenario == 'offline_manual') {
          if (scenario == 'offline_reopen')
            await player.setSkipSegments(introSeconds: 0, outroSeconds: 0);
          await player.seek(275);
          await player.setSkipSegments(introSeconds: 0, outroSeconds: 30);
          await player.resume();
          expect(driver.start, 275);
          await observe(276);
          expect(player.playing, scenario == 'offline_manual');
          await player.pause();
          final saved = storage
              .state['library']['anonymous']['playbackProgress'][track.id];
          expect(saved['position'], 276);
          expect(saved['completed'] == true, scenario == 'offline_reopen');
          return;
        }
      } else {
        final advanced = player.changes.firstWhere(
          (_) =>
              player.current?.id == tracks.last.id &&
              driver.uri == Uri.file(downloads.tasks.last.finalPath!),
        );
        driver.events.add(
          AudioSnapshot(
            epoch: player.playbackEpoch,
            position: 270,
            duration: 300,
            playing: true,
          ),
        );
        await advanced.timeout(const Duration(seconds: 5));
        expect(player.cursor, 1);
      }
      expect(
        storage.state['library']['anonymous']['playbackProgress'][track
            .id]['completed'],
        isTrue,
      );
      expect(
        storage.state['library']['anonymous']['listeningHistory'][track
            .id]['position'],
        270,
      );
      if (!offline) {
        await player.setSkipSegments(introSeconds: 0, outroSeconds: 0);
        await player.playTrack(track);
        expect(
          driver.start,
          0,
          reason: 'An already completed chapter stays finished after disabling outro skip',
        );
      }
    });
  }
}

class _Offline extends OfficialProgress {
  _Offline({
    required super.client,
    required super.readPending,
    required super.savePending,
    required super.enabled,
    required super.clock,
  });
  @override
  void schedule() {}
}

class _PrefetchAccounts extends AccountService {
  _PrefetchAccounts(AppStorage storage)
    : super(storage: storage, secrets: _Secrets());
  final requested = Completer<String>();
  @override
  Future<T> runWithAccount<T>(
    String identity,
    Future<T> Function(XmlyClient client) admit,
  ) async {
    requested.complete(identity);
    throw const XmlyException('network', 'mock');
  }
}

class _Login extends _PrefetchAccounts {
  _Login(AppStorage s, this.client) : super(s);
  final _Online client;
  @override
  XmlyClient clientFor(String identity) => client;
  @override
  List<String> get accountIds => [client.identity];
  @override
  XmlyClient get activeClient => client;
}

class _Online extends XmlyClient {
  final requested = Completer<void>(), gate = Completer<void>();
  int writes = 0, reads = 0, remotePosition = 120;
  bool noMatch = false;
  String lastUpload = '';
  @override
  String get identity => 'b' * 64;
  @override
  bool get accountAvailable => true;
  @override
  Map<String, String> context() => {
    'uid': '1',
    'token': 'mock',
    'device': 'android',
    'deviceId': 'fake',
    'version': 'test',
    'channel': 'test',
    'impl': 'com.ximalaya.ting.lite',
  };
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
    if (path.contains('/history/query/')) {
      reads++;
      if (!requested.isCompleted) requested.complete();
      await gate.future;
      return {
        'data': {
          'hasMore': false,
          'listenModels': [
            {
              'type': 1,
              'childId': noMatch ? 52 : 51,
              'itemId': 5,
              'childTitle': 'chapter',
              'length': 300,
              'breakSecond': remotePosition,
              'endedAt': DateTime.now().millisecondsSinceEpoch - 60000,
            },
          ],
        },
      };
    }
    if (path.contains('/history/merge/')) {
      writes++;
      lastUpload = data?['mergeRecords'] as String;
      return {
        'data': {'syncPoint': 1},
      };
    }
    throw StateError('no network');
  }
}

class _Catalogue extends XmlyClient {
  final requested = Completer<String>();
  @override
  Future<ResolvedAudio> resolve(
    String trackId, {
    bool force = false,
    bool preferCached = false,
    String? quality,
    int mediaAuthRetries = 3,
    bool Function()? isActive,
  }) async {
    requested.complete(identity);
    throw const XmlyException('network', 'mock');
  }

  _Catalogue(this.scenario, this.tracks);
  final String scenario;
  final pages = <int>[];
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
    if (scenario != 'relocate' || !path.endsWith('/play/v1/show'))
      throw StateError('Unexpected request');
    return {
      'data': {
        'albumId': 5,
        'sort': 0,
        'pageNum': 8,
        'pageSize': 30,
        'tracksAudioPlay': [
          {'albumId': 5, 'trackId': 51},
        ],
      },
    };
  }

  final List<Track> tracks;
  @override
  Future<AlbumPage> album(
    String albumId, {
    int page = 1,
    int pageSize = xmlyAlbumPageSize,
    bool ascending = true,
  }) async {
    pages.add(page);
    if (scenario == 'slow') return Completer<AlbumPage>().future;
    if (scenario.startsWith('offline'))
      throw const XmlyException('network', 'offline');
    if (scenario == 'invalid_album')
      throw const XmlyException('invalid_album', 'unavailable');
    if (scenario == 'relocate') {
      return AlbumPage(
        album: Album(id: albumId, total: 300),
        tracks: [
          Track.fromApi({
            'trackId': page == 1 ? '50' : '51',
            'albumId': albumId,
            'duration': 300,
          }, position: page == 1 ? 1 : 211),
        ],
        page: page,
        pageSize: pageSize,
        total: 300,
        ascending: true,
      );
    }
    return AlbumPage(
      album: Album(id: albumId, title: '专辑', total: tracks.length),
      tracks: tracks.skip((page - 1) * pageSize).take(pageSize).toList(),
      page: page,
      pageSize: pageSize,
      total: tracks.length,
      ascending: ascending,
    );
  }
}

class _Downloads extends Fake implements DownloadService {
  _Downloads(this.tasks);
  @override
  final List<DownloadTask> tasks;
  @override
  DownloadTask task(String id) => tasks.singleWhere((task) => task.id == id);
  @override
  Stream<void> get changes => const Stream.empty();
}

class _Pipeline extends Fake implements MediaPipeline {}

class _Secrets extends Fake implements CredentialStore {}

class _Driver implements AudioDriver {
  final events = StreamController<AudioSnapshot>.broadcast();
  Uri? uri;
  double? start, lastSeek;
  @override
  Stream<AudioSnapshot> get snapshots => events.stream;
  @override
  Future<void> open(
    Uri localUri, {
    required int epoch,
    double startPosition = 0,
    double expectedDuration = 0,
  }) async {
    uri = localUri;
    start = startPosition;
  }

  int plays = 0;
  bool? userInitiated;
  @override
  Future<void> play({required bool userInitiated}) async {
    this.userInitiated = userInitiated;
    plays++;
  }

  int pauses = 0;
  @override
  Future<void> pause() async {
    pauses++;
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(double seconds) async {
    lastSeek = seconds;
  }

  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> close() => events.close();
}
