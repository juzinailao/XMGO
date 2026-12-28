import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/api/xmly_client.dart';
import 'package:xmgo/app.dart';
import 'package:xmgo/common/theme.dart';
import 'package:xmgo/common/widgets/glass_surface.dart';
import 'package:xmgo/models/xmly_models.dart';
import 'package:xmgo/pages/album_action_bar.dart';
import 'package:xmgo/pages/player_queue_panel.dart';
import 'package:xmgo/pages/shell_page.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/services/album_cache.dart';
import 'package:xmgo/services/app_runtime.dart';
import 'package:xmgo/services/auto_download_service.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/services/listening_history.dart';
import 'package:xmgo/services/player_service.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

void main() {
  testWidgets('landscape keeps query and category accessible above keyboard', (
    tester,
  ) async {
    await _mountAdaptiveShell(tester, const Size(667, 375), scale: 1.5);
    await tester.tap(find.byKey(const ValueKey('shellTab1')));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('catalogueSearchField'));
    await tester.enterText(search, '测试');
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    expect(
      find.byKey(const ValueKey('searchTab-album')).hitTestable(),
      findsOneWidget,
    );
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, '测试');
  });
  for (final surface in ['home', 'player', 'queue', 'older']) {
    testWidgets(
      'restored VIP album on $surface keeps the 200-track queue and progress',
      (tester) async {
        final rt = await _mountAdaptiveShell(tester, const Size(402, 874));
        final album = Album(
          id: '77071681',
          title: '命案凶手',
          total: 216,
          raw: const {'isPaid': true, 'uid': 123},
        );
        final legacy = PlaybackQueue(
          tracks: [
            for (int n = 1; n <= 200; n++)
              Track.fromApi(
                {
                  'trackId': n,
                  'title': '梦魔难除 ${n.toString().padLeft(3, '0')}',
                  'albumId': album.id,
                  'duration': 377,
                  'isPaid': true,
                  if (surface != 'older') 'isFree': n <= 10,
                },
                album: album,
                position: n,
              ),
          ],
          cursor: 53,
          sourceAlbumId: album.id,
          albumPage: 1,
          albumTotal: 216,
        );
        final restored = PlaybackQueue.fromJson(legacy.toJson());
        await tester.runAsync(() async {
          await rt.albumCache.load();
          await rt.albumCache.remember(
            AlbumPage(
              album: album,
              tracks: restored.tracks,
              page: 1,
              pageSize: 200,
              total: 216,
              ascending: true,
            ),
          );
        });
        rt.albumCache.addListener(rt.player.changed);
        rt.player.queue
          ..clear()
          ..addAll(restored.tracks);
        rt.player.queueSource = 'album';
        rt.player.sourceAlbumId = album.id;
        rt.player.cursor = restored.cursor;
        rt.player.position = 18;
        rt.player.changed();
        await tester.pumpAndSettle();
        if (surface == 'player' || surface == 'queue') {
          await tester.tap(find.textContaining('已听 '));
          await tester.pumpAndSettle();
          if (surface == 'queue') {
            await tester.tap(find.byTooltip('播放列表'));
            await tester.pumpAndSettle();
            final panel = find.byType(PlayerQueuePanel);
            final selected = find.descendant(
              of: panel,
              matching: find.text('梦魔难除 054'),
            );
            expect(selected.hitTestable(), findsOneWidget);
            expect(
              find.descendant(of: panel, matching: find.text('VIP')),
              findsWidgets,
            );
            expect(
              find.descendant(of: panel, matching: find.text('命案凶手')),
              findsOneWidget,
            );
            await tester.drag(
              find.byKey(const ValueKey('playerQueueScroll')),
              const Offset(0, -520),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('定位'));
            await tester.pumpAndSettle();
            expect(selected.hitTestable(), findsOneWidget);
            await tester.tap(find.byTooltip('队列管理'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('检查专辑更新'));
            await tester.pumpAndSettle();
            expect(rt.player.refreshedAlbum, album.id);
          }
        }
        expect(find.text('梦魔难除 054'), findsWidgets);
        expect(find.text('付费'), findsNothing);
        expect(
          find.text('VIP'),
          surface == 'home' || surface == 'older'
              ? findsNWidgets(3)
              : surface == 'player'
              ? findsNWidgets(2)
              : findsWidgets,
        );
        expect(rt.client.badgeReads, 1);
        expect(rt.player.cursor, 53);
        expect(rt.player.position, 18);
        expect(rt.player.queue, orderedEquals(restored.tracks));
        expect(rt.player.current!.isAuthorized, isNull);
        if (surface == 'older' || surface == 'home') {
          rt.player.cursor = 9;
          rt.player.changed();
          await tester.pumpAndSettle();
          expect(find.text('VIP'), findsOneWidget); // book only
          expect(find.text('付费'), findsNothing);
          expect(rt.client.badgeReads, 1);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('B16 shrink the two-pane player without an overflow frame', (
    tester,
  ) async {
    await _mountAdaptiveShell(tester, const Size(820, 1180));
    await tester.tap(find.text('已听 35%'));
    await tester.pumpAndSettle();
    for (final width in [320.0, 375.0, 504.0, 600.0]) {
      await _resize(tester, Size(width, 900));
      expect(
        tester.getCenter(find.byKey(const ValueKey('playerPlayPause'))).dx,
        closeTo(width / 2, 1),
      );
      await _resize(tester, const Size(820, 1180));
    }
  });

  for (final mode in [
    'history',
    'missing',
    'no history',
    'no files',
    'cloud',
    'cloudTwoDone',
    'cloudOutroDone',
    'cloudAlmostDone',
    'cloudUnknownDone',
    'cloudBeforeOutro',
    'cloudDone',
    'cloudBlank',
    'cloudOlder',
    'cloudMissing',
    'cloudMissingDone',
    'cloudEmptyDone',
    'allMissing',
    'removedAfterCheck',
    'emptyFile',
    'localDone',
  ]) {
    testWidgets('offline album resume with $mode', (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(820, 1180));
      rt.client.offline = true;
      rt.client.cloud = mode.startsWith('cloud');
      rt.client.scenario = mode;
      final boundary = const {
        'cloudOutroDone',
        'cloudBeforeOutro',
      }.contains(mode);
      final first = Track(
        id: '81',
        albumId: '21',
        album: '最近一',
        title: '第一条下载',
        orderNo: 1,
      );
      final second = Track(
        id: '82',
        albumId: '21',
        album: '最近一',
        title: '第二条下载',
        duration: 60,
        orderNo: 2,
      );
      final latest = Track(
        id: '999',
        albumId: '21',
        album: '最近一',
        title: '第300集',
        orderNo: 300,
      );
      final third = Track(
        id: '83',
        albumId: '21',
        title: '第三条下载',
        orderNo: 3,
        duration: 60,
      );
      for (final track in [
        first,
        second,
        if (mode == 'cloudTwoDone') third,
        latest,
      ]) {
        final path = '${rt.storage.directory}/${track.number}.m4a';
        final complete = track != latest && mode != 'no files';
        if (complete &&
            mode != 'allMissing' &&
            !((mode == 'missing' ||
                    mode == 'cloudMissing' ||
                    mode == 'cloudMissingDone') &&
                track == second)) {
          File(path).writeAsBytesSync(
            (mode == 'emptyFile' || mode == 'cloudEmptyDone') && track == second
                ? []
                : [1],
          );
        }
        rt.downloads.tasks.add(
          DownloadTask(
            id: track.id,
            accountIdentity: 'anonymous',
            track: track,
            rootDirectory: rt.storage.directory,
            settings: {},
            createdAt: DateTime.now(),
            state: complete ? DownloadState.completed : DownloadState.paused,
            finalPath: path,
          ),
        );
      }
      await tester.runAsync(() async {
        await rt.storage.transaction((state) {
          if (boundary)
            state['settings']['albumOverrides'] = {
              '21': {'skipOutroSeconds': 10},
            };
          final library = <String, dynamic>{};
          if (mode != 'no history') {
            final done = mode.endsWith('Done');
            ListeningHistory.save(
              library,
              first,
              mode == 'cloudOutroDone'
                  ? 50
                  : done
                  ? 60
                  : 5,
              mode == 'cloudOlder' ? 8000 : 1000,
              60,
              completed: done,
            );
            if (mode == 'cloudTwoDone') {
              ListeningHistory.save(
                library,
                second,
                60,
                1200,
                60,
                completed: true,
              );
              ListeningHistory.save(library, third, 9, 900, 60);
            }
            if (!rt.client.cloud && !done)
              ListeningHistory.save(library, second, 12, 1500, 60);
          }
          ListeningHistory.save(library, latest, 23, 2000, 60);
          state['library']['anonymous'] = library;
        });
      });
      await tester.tap(find.text('最近一'));
      await tester.pumpAndSettle();
      AlbumActionBar currentBar() =>
          tester.widget<AlbumActionBar>(find.byType(AlbumActionBar));
      Future<void> waitForFileCheck() async {
        for (var i = 0; i < 60 && currentBar().playLabel == '检查离线章节'; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pumpAndSettle();
        }
      }

      await waitForFileCheck();
      final bar = currentBar();
      expect(bar.playLabel, isNot(contains('第300集')));
      if (mode == 'removedAfterCheck') {
        expect(bar.playLabel, contains('第二条下载'));
        File('${rt.storage.directory}/${second.number}.m4a').deleteSync();
        await tester.runAsync(bar.onPlay! as Future<void> Function());
        await tester.pumpAndSettle();
        await waitForFileCheck();
        expect(rt.player.selectedId, isNull);
        expect(currentBar().playLabel, contains('第一条下载'));
        await tester.runAsync(currentBar().onPlay! as Future<void> Function());
        expect(rt.player.selectedId, first.id);
        return;
      }
      if (mode == 'no files' || mode == 'allMissing') {
        expect(bar.onPlay, isNull);
        expect(bar.playLabel, '暂无离线章节');
        return;
      }
      if (mode == 'cloudTwoDone') {
        expect(bar.playLabel, contains('第三条下载'));
        await tester.runAsync(bar.onPlay! as Future<void> Function());
        expect(rt.player.selectedId, third.id);
        expect(rt.player.historyStart, 9);
        return;
      }
      final secondExpected = const {
        'history',
        'cloud',
        'cloudBlank',
        'cloudOutroDone',
        'cloudUnknownDone',
        'cloudAlmostDone',
        'cloudDone',
        'localDone',
      }.contains(mode);
      if (secondExpected) expect(bar.playLabel, contains('第二条下载'));
      if (const {
        'missing',
        'cloudMissing',
        'emptyFile',
        'cloudMissingDone',
        'cloudEmptyDone',
      }.contains(mode))
        expect(bar.playLabel, contains('第一条下载'));
      await tester.runAsync(bar.onPlay! as Future<void> Function());
      await tester.pumpAndSettle();
      expect(rt.player.selectedId, secondExpected ? second.id : first.id);
      if (const {'missing', 'cloudMissing', 'emptyFile'}.contains(mode)) {
        final refreshed = tester.widget<AlbumActionBar>(
          find.byType(AlbumActionBar),
        );
        expect(refreshed.playLabel, contains('第一条下载'));
      }
      expect(rt.player.historyStart, switch (mode) {
        'no history' => null,
        'cloud' || 'cloudBlank' => 37,
        'history' => 12,
        'cloudBeforeOutro' => 45,
        'cloudMissingDone' || 'cloudEmptyDone' => 60,
        'cloudOutroDone' ||
        'cloudAlmostDone' ||
        'cloudUnknownDone' ||
        'cloudDone' ||
        'localDone' => 0,
        _ => 5,
      });
      if (secondExpected) {
        expect(rt.player.selected?.orderNo, 2);
        expect(rt.player.selected?.duration, 60);
      }
      expect(tester.takeException(), null);
    });
  }

  for (final n in [199, 200, 201, 205, 400, 402, -200]) {
    testWidgets('album page continues after completed chapter $n', (
      tester,
    ) async {
      final rt = await _mountAdaptiveShell(tester, const Size(820, 1180));
      final number = n.abs();
      rt.client
        ..cloud = true
        ..albumTotal = 402
        ..cloudChapter = number
        ..failNextPage = n < 0;
      await tester.runAsync(() async {
        await rt.storage.transaction((state) {
          state['settings']['playback'] = {'skipOutroSeconds': 10};
          final library = <String, dynamic>{};
          if (number != 205)
            ListeningHistory.save(
              library,
              Track(
                id: '${80 + number}',
                albumId: '21',
                title: '第$number集',
                duration: 60,
                orderNo: number,
              ),
              50,
              1000,
              60,
              completed: true,
            );
          state['library']['anonymous'] = library;
        });
      });
      await tester.tap(find.text('最近一'));
      await tester.pumpAndSettle();
      final bar = tester.widget<AlbumActionBar>(find.byType(AlbumActionBar));
      expect(bar.playLabel, contains(number == 402 ? '重播' : '续播'));
      await tester.runAsync(bar.onPlay! as Future<void> Function());
      await tester.pumpAndSettle();
      if (n < 0) {
        expect(rt.player.selectedId, isNull);
      } else {
        expect(
          rt.player.selectedId,
          'xmly:${80 + (number == 402 ? 402 : number + 1)}',
        );
        expect(rt.player.historyStart, number == 402 ? 50 : 0);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'album page finds a newer history row outside the current catalogue page',
    (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(820, 1180));
      rt.client.albumTotal = 350;
      await tester.runAsync(() async {
        await rt.storage.transaction((state) {
          final library = <String, dynamic>{};
          ListeningHistory.save(
            library,
            Track(id: '81', albumId: '21', title: '示例章节', orderNo: 1),
            5,
            1000,
            60,
          );
          ListeningHistory.save(
            library,
            Track(id: '999', albumId: '21', title: '第300集', orderNo: 300),
            23,
            2000,
            60,
          );
          (state['library'] as Map)['anonymous'] = library;
        });
      });
      await tester.tap(find.text('最近一'));
      await tester.pumpAndSettle();
      expect(find.textContaining('续播 · 第300集'), findsOneWidget);
      expect(find.textContaining('续播 · 示例章节'), findsNothing);
    },
  );

  testWidgets(
    'signed-out history refreshes when entered and when returning to the shelf',
    (tester) async {
      final runtime = await _mountAdaptiveShell(tester, const Size(402, 874));
      await tester.tap(find.byKey(const ValueKey('shellTab2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史'));
      await tester.pumpAndSettle();
      expect(find.text('暂无收听历史'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shellTab0')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await runtime.storage.transaction((state) {
          final library = <String, dynamic>{
            'playbackProgress': {
              'xmly:42': {'position': 35.0, 'updatedAt': 1000},
            },
          };
          ListeningHistory.save(
            library,
            Track(id: '52', title: '离线章节', albumId: '5'),
            12,
            2000,
            300,
          );
          (state['library'] as Map)['anonymous'] = library;
        });
      });
      await tester.tap(find.byKey(const ValueKey('shellTab2')));
      await tester.pumpAndSettle();
      expect(find.text('离线章节'), findsOneWidget);
      expect(find.textContaining('已听 0:35'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Startup reports its diagnostic code and can retry', (
    tester,
  ) async {
    var attempts = 0;
    final retry = Completer<AppRuntime>();
    await tester.pumpWidget(
      XmgoBootstrap(
        open: () {
          if (++attempts == 1) {
            throw const XmgoStartupFailure(
              'STARTUP-DIRECTORY',
              '无法访问 XMGO 的应用资料目录。',
            );
          }
          return retry.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('诊断编号 STARTUP-DIRECTORY'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump();
    expect(attempts, 2);
    expect(find.text('诊断编号 STARTUP-DIRECTORY'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('iOS without native glass retains a tappable Flutter surface', (
    tester,
  ) async {
    const channel = MethodChannel('xmgo/glass');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var checks = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'isSupported');
      checks++;
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var pressed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: XmGlassHost(
          child: Scaffold(
            body: XmGlassSurface(
              child: TextButton(
                onPressed: () => pressed = true,
                child: const Text('播放'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.byType(UiKitView), findsNothing);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(find.text('播放'));
    expect(pressed, isTrue);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  for (final brightness in Brightness.values) {
    testWidgets(
      'Home resumes playback and the player exposes its actions in ${brightness.name}',
      (tester) async {
        final narrow = brightness == Brightness.dark;
        tester.view.physicalSize = narrow
            ? const Size(320, 690)
            : const Size(402, 874);
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 45, bottom: 25);
        addTearDown(tester.view.reset);

        final directory = Directory.systemTemp.createTempSync('xmgo-ui-theme-');
        final storage = (await tester.runAsync(
          () => AppStorage.open(directory.path),
        ))!;
        final runtime = _PageRuntime(storage);
        addTearDown(() async {
          runtime.dispose();
          await storage.close();
          directory.deleteSync(recursive: true);
        });
        final theme = getThemeData(
          seedColor: const Color(AppAppearance.defaultSeedColor),
          brightness: brightness,
        ).copyWith(platform: TargetPlatform.iOS);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            darkTheme: theme,
            themeMode: brightness == Brightness.dark
                ? ThemeMode.dark
                : ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(narrow ? 1.5 : 1),
              ),
              child: child!,
            ),
            home: ShellPage(runtime: runtime, appearance: _Appearance()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('继续收听'), findsOneWidget);
        expect(find.text('章节'), findsNothing);
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('shellAccountEntry0')))
              .dx,
          closeTo(tester.getTopLeft(find.text('继续收听')).dx, 0.01),
        );
        expect(find.text('每日精选'), findsOneWidget);
        expect(find.text('最近更新'), findsOneWidget);
        expect(find.text('最近二'), findsOneWidget);
        if (!narrow) expect(find.text('最近三'), findsOneWidget);
        expect(find.text('榜单专辑'), findsNothing);
        expect(find.text('频道推荐'), findsNothing);
        expect(find.text('精彩推荐'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('miniPlaybackProgress')),
          findsOneWidget,
        );
        expect(runtime.client.browseSort, 2);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const ValueKey('resumePlayPause')));
        await tester.pumpAndSettle();
        expect(runtime.player.playing, isTrue);
        await tester.tap(find.text('已听 35%'));
        await tester.pumpAndSettle();
        expect(find.text('正在收听'), findsOneWidget);
        expect(find.text('第一集'), findsOneWidget);

        final next = find.byTooltip('下一集');
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(find.text('第二集'), findsOneWidget);

        final seek = find.byTooltip('前进 15 秒');
        await tester.ensureVisible(seek);
        await tester.tap(seek);
        await tester.pumpAndSettle();
        expect(runtime.player.position, 15);

        final speed = find.byTooltip('调整播放倍速 · 1.0×');
        await tester.ensureVisible(speed);
        await tester.tap(speed);
        await tester.pumpAndSettle();
        expect(find.text('全局倍速'), findsOneWidget);
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('更多播放选项'));
        await tester.pumpAndSettle();
        expect(find.text('播放设置'), findsOneWidget);
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();

        final bookmark = find.byTooltip('书签');
        await tester.ensureVisible(bookmark);
        await tester.tap(bookmark);
        await tester.pumpAndSettle();
        expect(runtime.player.bookmarks, [15]);

        final queue = find.byTooltip('播放列表');
        await tester.ensureVisible(queue);
        await tester.tap(queue);
        await tester.pumpAndSettle();
        expect(find.byType(PlayerQueuePanel), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'Tablet shell adapts to rotation, resizing and keyboard without losing state',
    (tester) async {
      final runtime = await _mountAdaptiveShell(tester, const Size(744, 1133));
      final rail = find.byKey(const ValueKey('shellNavigationRail'));
      final recent = find.text('最近更新');
      final featured = find.text('每日精选');
      final tab0 = find.byKey(const ValueKey('shellTab0'));
      final tab1 = find.byKey(const ValueKey('shellTab1'));
      final tab2 = find.byKey(const ValueKey('shellTab2'));
      for (final size in const [
        Size(744, 1133),
        Size(768, 1024),
        Size(810, 1080),
        Size(820, 1180),
        Size(834, 1112),
        Size(834, 1194),
        Size(834, 1210),
        Size(1024, 1366),
        Size(1032, 1376),
      ]) {
        for (final window in [size, size.flipped]) {
          await _resize(tester, window);
          final side = window.width >= 960;
          expect(rail, side ? findsOneWidget : findsNothing);
          expect(
            tester.getCenter(recent).dx,
            greaterThan(tester.getCenter(featured).dx),
          );
          expect(tester.getCenter(tab0).dx == tester.getCenter(tab2).dx, side);
          expect(tab1.hitTestable(), findsOneWidget);
          expect(find.byKey(const ValueKey('dockSeekSlider')), findsOneWidget);
        }
      }
      await tester.tap(tab1);
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('catalogueSearchField'));
      await tester.enterText(input, '水浒传');
      for (final size in const [
        Size(960, 720),
        Size(694, 768),
        Size(600, 820),
        Size(507, 768),
        Size(375, 1024),
        Size(320, 744),
      ]) {
        await _resize(tester, size);
        expect(tester.widget<TextField>(input).controller!.text, '水浒传');
        expect(input.hitTestable(), findsOneWidget);
      }
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      await tester.pumpAndSettle();
      expect(input.hitTestable(), findsOneWidget);
      tester.view.resetViewInsets();
      await _resize(tester, const Size(1194, 834));
      await tester.tap(tab2);
      await tester.pumpAndSettle();
      expect(find.text('我的收听'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shellAccountEntry2')));
      await tester.pumpAndSettle();
      await _resize(tester, const Size(390, 844));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('accountDrawerSurface')))
            .right,
        lessThan(390),
      );
      await tester.tapAt(const Offset(375, 300));
      await tester.pumpAndSettle();
      await tester.tap(tab0);
      await tester.pumpAndSettle();
      expect(runtime.player.position, 35);
      expect(
        find.byKey(const ValueKey('miniPlaybackProgress')),
        findsOneWidget,
      );
      expect(
        tester.getCenter(featured).dy,
        lessThan(tester.getCenter(recent).dy),
      );
    },
  );

  testWidgets('Player header keeps both button fills equally inset', (
    tester,
  ) async {
    await _mountAdaptiveShell(tester, const Size(402, 874));
    await _tap(tester, find.text('已听 35%'));
    final glass = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(XmGlassSurface),
    );
    Rect fill(String label) {
      final button = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == label,
      );
      expect(tester.getSize(button), const Size.square(48));
      return tester.getRect(
        find.descendant(of: button, matching: find.byType(Material)),
      );
    }

    for (final size in const [
      Size(402, 874),
      Size(320, 640),
      Size(1194, 834),
    ]) {
      await _resize(tester, size);
      final bar = tester.getRect(glass);
      final left = fill('收起播放器');
      final right = fill('更多播放选项');
      expect(left.size, right.size);
      expect(left.center.dy, right.center.dy);
      expect(left.left - bar.left, greaterThan(0));
      expect(left.left - bar.left, closeTo(bar.right - right.right, .01));
      expect(
        tester.getCenter(find.text('正在收听')).dx,
        closeTo(bar.center.dx, .01),
      );
    }
    await _tap(tester, find.byTooltip('更多播放选项'));
    expect(find.byType(MenuItemButton), findsWidgets);
    await tester.tapAt(const Offset(60, 250));
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('收起播放器'));
    expect(find.text('正在收听'), findsNothing);
  });

  group('Player pull down', () {
    final playback = find.byKey(const PageStorageKey('playerPlayback'));
    final header = find.text('正在收听');
    final surface = find.byKey(const ValueKey('playerReturnSurface'));

    testWidgets('follows the finger and keeps playing on the previous page', (
      tester,
    ) async {
      final rt = await _mountAdaptiveShell(tester, const Size(402, 874));
      await _tap(tester, find.byKey(const ValueKey('resumePlayPause')));
      await _tap(tester, find.text('已听 35%'));
      final drag = await tester.startGesture(tester.getCenter(playback));
      await drag.moveBy(const Offset(0, 160));
      await tester.pump();
      expect(tester.getTopLeft(surface).dy, greaterThan(70));
      await drag.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.text('已听 35%'), findsOneWidget);
      expect(rt.player.playing, isTrue);
      expect(rt.player.position, 35);
      expect(rt.player.cursor, 0);
    });

    for (final tab in [1, 2]) {
      testWidgets('returns to the original tab $tab from the dock', (
        tester,
      ) async {
        final rt = await _mountAdaptiveShell(tester, const Size(390, 844));
        await _tap(tester, find.byKey(ValueKey('shellTab$tab')));
        final input = find.byKey(const ValueKey('catalogueSearchField'));
        if (tab == 1) {
          await tester.enterText(input, '水浒传');
          await tester.pumpAndSettle();
        }
        await _tap(tester, find.text('第一集').last);
        expect(header, findsOneWidget);
        await tester.drag(header, const Offset(0, 190));
        await tester.pumpAndSettle();
        expect(header, findsNothing);
        expect(
          find.byKey(ValueKey('shellAccountEntry$tab')).hitTestable(),
          findsOneWidget,
        );
        if (tab == 1) expect(find.text('水浒传'), findsOneWidget);
        expect(rt.player.playing, isFalse);
        expect(rt.player.position, 35);
      });
    }

    testWidgets(
      'short, reversed and cancelled pulls stay open, fast pull closes',
      (tester) async {
        await _mountAdaptiveShell(tester, const Size(1194, 834));
        await _tap(tester, find.text('已听 35%'));
        await tester.drag(playback, const Offset(0, 46));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(surface).dy, 0);
        final reverse = await tester.startGesture(tester.getCenter(playback));
        await reverse.moveBy(const Offset(0, 160));
        await reverse.moveBy(const Offset(0, -145));
        await reverse.up();
        await tester.pumpAndSettle();
        final cancel = await tester.startGesture(tester.getCenter(playback));
        await cancel.moveBy(const Offset(0, 190));
        await tester.pump();
        await cancel.cancel();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(surface).dy, 0);
        await tester.fling(playback, const Offset(0, 88), 1400);
        await tester.pumpAndSettle();
        expect(header, findsNothing);
      },
    );

    testWidgets('scrolls a short window back to the top before collapsing', (
      tester,
    ) async {
      await _mountAdaptiveShell(tester, const Size(390, 844));
      await _tap(tester, find.text('已听 35%'));
      await _resize(tester, const Size(390, 440));
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: playback, matching: find.byType(Scrollable)).first,
      );
      await tester.drag(playback, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(0));
      await tester.drag(playback, const Offset(0, 250));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, closeTo(0, .1));
      expect(header, findsOneWidget);
      await tester.drag(playback, const Offset(0, 145));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
    });

    testWidgets(
      'seek and horizontal paging still work, comments do not dismiss',
      (tester) async {
        final rt = await _mountAdaptiveShell(tester, const Size(402, 874));
        await _tap(tester, find.text('已听 35%'));
        await tester.drag(find.byType(Slider).first, const Offset(70, 5));
        await tester.pumpAndSettle();
        expect(rt.player.position, greaterThan(35));
        await tester.drag(playback, const Offset(-360, 0));
        await tester.pumpAndSettle();
        expect(find.text('评论'), findsWidgets);
        await tester.dragFrom(const Offset(200, 260), const Offset(0, 230));
        await tester.pumpAndSettle();
        expect(header, findsOneWidget);
        await _tap(tester, find.byTooltip('收起播放器'));
        expect(header, findsNothing);
      },
    );
  });

  testWidgets(
    'Queue popup stays over the player and closes on selection or dismissal',
    (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(402, 874));
      await _showQueue(tester);
      final panel = find.byType(PlayerQueuePanel);
      expect(tester.getTopLeft(panel).dy, greaterThan(220));
      expect(find.text('正在收听'), findsOneWidget);
      expect(find.byKey(const ValueKey('playerContentTabs')), findsNothing);
      await tester.drag(panel, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      await tester.fling(
        find.byKey(const ValueKey('queueDragHandle')),
        const Offset(0, 400),
        1300,
      );
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await _tap(tester, find.byTooltip('播放列表'));
      await tester.tapAt(const Offset(120, 110));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(rt.player.position, 35);
      await _tap(tester, find.byTooltip('播放列表'));
      await _tap(
        tester,
        find.descendant(of: panel, matching: find.text('第二集')),
      );
      expect(rt.player.cursor, 1);
      expect(panel, findsNothing);
      expect(find.text('正在收听'), findsOneWidget);
      expect(find.text('第二集'), findsOneWidget);
      await tester.drag(
        find.byKey(const PageStorageKey('playerPlayback')),
        const Offset(-360, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('播放列表'), findsNothing);
      expect(find.text('评论'), findsWidgets);
    },
  );

  testWidgets(
    'Queue popup retains existing menu operations and clear confirmation',
    (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(390, 844));
      final player = rt.player;
      await _showQueue(tester);
      final menu = find.byTooltip('章节操作');
      await _tap(tester, menu.first);
      expect(find.text('下一集播放'), findsNothing);
      await tester.tapAt(const Offset(10, 100));
      await tester.pumpAndSettle();
      await _tap(tester, menu.last);
      await _tap(tester, find.text('下一集播放'));
      expect(player.nextQueued, player.queue.last.id);
      await _tap(tester, find.text('顺序播放'));
      await _tap(tester, find.text('单集循环'));
      expect(player.effectiveSettings.loopMode, 'single');
      await _tap(tester, find.text('倒序'));
      expect(player.cursor, 1);
      expect(player.current?.title, '第一集');
      await _tap(tester, menu.first);
      await _tap(tester, find.text('移出队列'));
      expect(player.queue.single.title, '第一集');
      await _tap(tester, find.byTooltip('队列管理'));
      expect(find.text('检查专辑更新'), findsNothing);
      await _tap(tester, find.text('清空队列'));
      await _tap(tester, find.text('取消'));
      expect(player.queue, hasLength(1));
      await _tap(tester, find.byTooltip('队列管理'));
      await _tap(tester, find.text('清空队列'));
      await _tap(tester, find.text('确认清空'));
      expect(player.queue, isEmpty);
      expect(find.text('队列为空'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mini player does not carry a failed command into a different episode',
    (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(390, 844));
      rt.player.failResume = true;
      await _tap(tester, find.byKey(const ValueKey('miniPlayPause')));
      expect(find.text('测试播放失败'), findsWidgets);
      await rt.player.playQueueItem(1);
      await tester.pumpAndSettle();
      expect(find.text('测试播放失败'), findsNothing);
      expect(rt.player.current?.title, '第二集');
    },
  );

  testWidgets('Queue popup lets the drag handle reorder without dismissing', (
    tester,
  ) async {
    final rt = await _mountAdaptiveShell(tester, const Size(402, 874));
    await _showQueue(tester);
    final handle = find.byTooltip('拖动调整顺序');
    final gesture = await tester.startGesture(tester.getCenter(handle.first));
    await tester.pump();
    final distance =
        tester.getCenter(handle.last).dy - tester.getCenter(handle.first).dy;
    for (var step = 0; step < 6; step++) {
      await gesture.moveBy(Offset(0, distance / 6));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(rt.player.queue.first.title, '第二集');
    expect(rt.player.current?.title, '第一集');
    expect(rt.player.position, 35);
    expect(find.byType(PlayerQueuePanel), findsOneWidget);
  });

  testWidgets(
    'Queue popup keeps errors visible and late completion cannot pop the player',
    (tester) async {
      final rt = await _mountAdaptiveShell(tester, const Size(390, 844));
      await _showQueue(tester);
      final chapter = find.descendant(
        of: find.byType(PlayerQueuePanel),
        matching: find.text('第二集'),
      );
      rt.player.failSelection = true;
      await _tap(tester, chapter);
      expect(find.text('无法播放测试章节'), findsOneWidget);
      expect(rt.player.cursor, 0);
      rt.player.failSelection = false;
      final done = rt.player.pendingSelection = Completer<void>();
      await tester.tap(chapter);
      await tester.pump();
      await _tap(tester, find.byTooltip('关闭队列'));
      done.complete();
      await tester.pumpAndSettle();
      expect(find.text('正在收听'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Queue popup supports large type and phone landscape without changing the mini queue',
    (tester) async {
      final rt = await _mountAdaptiveShell(
        tester,
        const Size(320, 680),
        scale: 1.5,
      );
      await _tap(tester, find.byTooltip('播放队列'));
      expect(find.byTooltip('移出队列'), findsWidgets);
      expect(find.byTooltip('关闭队列'), findsNothing);
      await _tap(tester, find.byTooltip('收起播放列表'));
      await _showQueue(tester);
      expect(find.byTooltip('关闭队列').hitTestable(), findsOneWidget);
      await _resize(tester, const Size(844, 390));
      expect(find.byTooltip('关闭队列').hitTestable(), findsOneWidget);
      await _tap(tester, find.byTooltip('关闭队列'));
      expect(rt.player.position, 35);
    },
  );

  testWidgets(
    'Tablet playback and queue survive single and double pane transitions',
    (tester) async {
      final runtime = await _mountAdaptiveShell(tester, const Size(1194, 834));
      await tester.tap(find.byKey(const ValueKey('dockPlayPause')));
      await tester.pumpAndSettle();
      expect(runtime.player.playing, isTrue);
      await tester.tap(find.text('已听 35%'));
      await tester.pumpAndSettle();
      final queueTab = find.descendant(
        of: find.byKey(const ValueKey('playerContentTabs')),
        matching: find.text('播放列表'),
      );
      expect(queueTab, findsNothing);
      await tester.tap(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      for (final size in const [
        Size(1194, 834),
        Size(820, 1180),
        Size(768, 1024),
        Size(320, 744),
        Size(1024, 768),
        Size(1376, 1032),
      ]) {
        await _resize(tester, size);
        final queue = find.byType(PlayerQueuePanel);
        expect(queue, findsOneWidget);
        final rect = tester.getRect(queue);
        expect(rect.center.dx, closeTo(size.width / 2, 1));
        expect(rect.center.dy, closeTo(size.height / 2, 5));
        expect(rect.width, lessThanOrEqualTo(510));
        expect(rect.left, greaterThan(0));
        expect(find.byTooltip('关闭队列').hitTestable(), findsOneWidget);
        expect(runtime.player.playing, isTrue);
        expect(runtime.player.position, 35);
      }
      await tester.tap(find.byTooltip('关闭队列'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerQueuePanel), findsNothing);
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(runtime.player.cursor, 1);
      await tester.tap(find.byTooltip('收起播放器'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dockPlayPause')), findsOneWidget);
    },
  );

  testWidgets(
    'Album information and chapters share wide windows and stack in split view',
    (tester) async {
      await _mountAdaptiveShell(tester, const Size(820, 1180));
      await tester.tap(find.text('最近一'));
      await tester.pumpAndSettle();
      final chapter = find.text('示例章节');
      final anchor = find.byKey(const ValueKey('albumAnchorLink'));
      for (final size in const [
        Size(820, 1180),
        Size(1194, 834),
        Size(507, 768),
        Size(768, 1024),
      ]) {
        await _resize(tester, size);
        expect(chapter, findsOneWidget);
        expect(anchor, findsOneWidget);
        if (size.width >= 760) {
          expect(
            tester.getRect(anchor).right,
            lessThan(tester.getRect(chapter).left),
          );
        } else {
          expect(
            tester.getRect(anchor).bottom,
            lessThan(tester.getRect(chapter).top),
          );
        }
      }
    },
  );

  testWidgets('Large type and phone landscape keep the compact navigation', (
    tester,
  ) async {
    await _mountAdaptiveShell(tester, const Size(744, 1133), scale: 1.5);
    expect(
      tester.getCenter(find.text('每日精选')).dy,
      lessThan(tester.getCenter(find.text('最近更新')).dy),
    );
    await _resize(tester, const Size(1133, 744));
    expect(find.byKey(const ValueKey('shellNavigationRail')), findsOneWidget);
    await _resize(tester, const Size(956, 440));
    expect(find.byKey(const ValueKey('shellNavigationRail')), findsNothing);
    expect(
      find.byKey(const ValueKey('shellTab1')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('Secondary pages open from the themed tabs on a compact phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 690);
    addTearDown(tester.view.reset);
    final directory = Directory.systemTemp.createTempSync('xmgo-ui-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final storage = (await tester.runAsync(
      () => AppStorage.open(directory.path),
    ))!;
    final runtime = _PageRuntime(storage);
    final appearance = AppAppearance(storage);
    final navigator = GlobalKey<NavigatorState>();
    try {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: getThemeData(
            seedColor: const Color(AppAppearance.defaultSeedColor),
            brightness: Brightness.light,
          ).copyWith(platform: TargetPlatform.iOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: ShellPage(runtime: runtime, appearance: appearance),
        ),
      );
      await tester.pumpAndSettle();

      final allAlbums = find.byKey(const ValueKey('homeBrowseAlbums'));
      await tester.ensureVisible(allAlbums);
      await tester.tap(allAlbums);
      await tester.pumpAndSettle();
      final category = find.byKey(const ValueKey('browseCategory0'));
      final order = find.byKey(const ValueKey('browseSort1'));
      expect(category, findsOneWidget);
      expect(tester.getTopLeft(category).dx, closeTo(20, 0.01));
      expect(
        tester.getTopLeft(order).dx,
        closeTo(tester.getTopLeft(category).dx, 0.01),
      );
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('shellTab1')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('catalogueSearchField')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('searchCategoryTabs')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('shellTab2')));
      await tester.pumpAndSettle();
      expect(find.text('我的收听'), findsOneWidget);
      await tester.tap(find.byTooltip('下载'));
      await tester.pumpAndSettle();
      expect(find.text('下载任务'), findsOneWidget);
      await tester.tap(find.text('已下载 0'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('shellTab3')), findsNothing);
      final gesture = await tester.startGesture(const Offset(7, 215));
      await gesture.moveBy(const Offset(24, 0));
      await gesture.moveBy(const Offset(82, 0));
      await tester.pump();
      final shifted = tester
          .widget<Transform>(find.byKey(const ValueKey('shellPageOffset')))
          .transform
          .getTranslation()
          .x;
      final drawer = tester.getRect(
        find.byKey(const ValueKey('accountDrawerSurface')),
      );
      expect(shifted, greaterThan(70));
      expect(drawer.right, closeTo(shifted, 1));
      await gesture.moveBy(const Offset(95, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('偏好设置'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('drawer-account')));
      await tester.pumpAndSettle();
      expect(find.text('Cookie 登录'), findsOneWidget);
      expect(find.text('短信登录'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      final downloadSettings = find.byKey(const ValueKey('drawer-download'));
      await tester.ensureVisible(downloadSettings);
      await tester.tap(downloadSettings);
      await tester.pumpAndSettle();
      expect(find.text('下载目录'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      const channel = MethodChannel('com.xmgo.player/app');
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final about = find.byKey(const ValueKey('drawer-about'));
      await tester.ensureVisible(about);
      await tester.pumpAndSettle();
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'version');
        return {'version': '2.3.4', 'build': '56'};
      });
      await _tap(tester, about);
      expect(find.text('版本 2.3.4（Build 56）'), findsOneWidget);
      expect(find.text('开源许可证'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      messenger.setMockMethodCallHandler(channel, null);
      await _tap(tester, about);
      expect(find.text('版本 2.3.4（Build 56）'), findsNothing);
      expect(find.text('开源许可证'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      final dismiss = await tester.startGesture(const Offset(242, 221));
      await dismiss.moveBy(const Offset(-184, 0));
      await dismiss.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawerPanelOffset')), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('shellPageOffset'))).dx,
        0,
      );
      expect(find.text('我的收听'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      appearance.dispose();
      runtime.dispose();
      await tester.runAsync(storage.close);
    }
  });
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _showQueue(WidgetTester tester) async {
  await _tap(tester, find.text('已听 35%'));
  final entry = find.byTooltip('播放列表');
  await tester.ensureVisible(entry);
  await _tap(tester, entry);
  expect(find.byType(PlayerQueuePanel), findsOneWidget);
}

Future<_PageRuntime> _mountAdaptiveShell(
  WidgetTester tester,
  Size size, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
  addTearDown(tester.view.reset);
  final directory = Directory.systemTemp.createTempSync('xmgo-resize-');
  final storage = (await tester.runAsync(
    () => AppStorage.open(directory.path),
  ))!;
  final runtime = _PageRuntime(storage);
  addTearDown(() async {
    runtime.dispose();
    await storage.close();
    directory.deleteSync(recursive: true);
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: getThemeData(
        seedColor: const Color(AppAppearance.defaultSeedColor),
        brightness: Brightness.light,
      ).copyWith(platform: TargetPlatform.iOS),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: ShellPage(runtime: runtime, appearance: _Appearance()),
    ),
  );
  await tester.pumpAndSettle();
  return runtime;
}

Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: 'window $size');
}

class _Appearance extends Fake implements AppAppearance {}

class _PageRuntime extends _Runtime {
  _PageRuntime(this.storage);

  @override
  final AppStorage storage;
  @override
  late final accounts = AccountService(
    storage: storage,
    secrets: _TestCredentials(),
  );
  @override
  late final albumCache = AlbumCache(storage.directory);
  @override
  late final ledger = UsageLedger(
    storage: storage,
    clientFor: accounts.clientFor,
  );
  @override
  final downloads = _DownloadList();
  @override
  final autoDownloads = _AutoDownloads();
  @override
  bool get closing => false;
  @override
  bool get restoreNeedsReload => false;
  @override
  bool get restoringBackup => false;
  @override
  bool get showHotWords => false;

  @override
  void dispose() {
    albumCache.dispose();
    super.dispose();
  }
}

class _DownloadList extends Fake implements DownloadService {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  final List<DownloadTask> tasks = [];
  @override
  List<DownloadAlbumJob> get albumJobs => const [];
}

class _AutoDownloads extends Fake implements AutoDownloadService {
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  List<String> get errors => const [];
}

class _TestCredentials implements CredentialStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

class _Runtime extends ChangeNotifier implements AppRuntime {
  @override
  void changed() => notifyListeners();
  @override
  final _Client client = _Client();
  @override
  XmlyClient get anonymous => client;
  @override
  late final _Player player = _Player(client, notifyListeners);
  @override
  int get libraryRevision => 0;

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player extends Fake implements PlayerService {
  _Player(this.currentClient, this.changed);

  @override
  Stream<void> get changes => const Stream.empty();
  @override
  String get libraryIdentity => 'anonymous';
  Track? selected;
  String? selectedId;
  double? historyStart;
  @override
  Future<void> playAlbum(
    String albumId,
    String trackId, {
    int? page,
    String? accountIdentity,
    Track? track,
    bool allowOfflineHistory = false,
    double? resumePosition,
    ({double position, int updatedAt, bool fromCloud})? historyProgress,
  }) async {
    selectedId = trackId;
    historyStart = historyProgress?.position;
  }

  @override
  Future<void> playTrack(
    Track track, {
    String? accountIdentity,
    double? resumePosition,
    ({double position, int updatedAt, bool fromCloud})? historyProgress,
    bool manualPosition = false,
  }) async {
    selected = track;
    selectedId = track.id;
    historyStart = historyProgress?.position;
  }

  final VoidCallback changed;
  final bookmarks = <double>[];
  @override
  final XmlyClient currentClient;
  @override
  final policy = PlaybackPolicy();
  @override
  var effectiveSettings = PlaybackSettings.parse({});
  @override
  final queue = [
    Track(id: '42', title: '第一集', album: '演示专辑', duration: 100),
    Track(id: '43', title: '第二集', album: '演示专辑', duration: 100),
  ];
  @override
  Track? get current => queue.isEmpty ? null : queue[cursor];
  @override
  int cursor = 0;
  @override
  int get playbackEpoch => cursor;
  @override
  int historyRevision = 0;
  @override
  String queueSource = 'custom';
  @override
  String sourceAlbumId = '';
  String? refreshedAlbum, nextQueued;
  bool failSelection = false;
  Completer<void>? pendingSelection;

  @override
  Future<void> refreshAlbumTail(
    String albumId, {
    bool speculative = false,
  }) async {
    refreshedAlbum = albumId;
  }

  @override
  Future<void> playQueueItem(int index) async {
    if (failSelection) throw const XmlyException('queue_changed', '无法播放测试章节');
    await pendingSelection?.future;
    cursor = index;
    position = 0;
    changed();
  }

  @override
  Future<void> setPlaybackMode(String mode) async {
    effectiveSettings = PlaybackSettings.parse({'loopMode': mode});
    changed();
  }

  @override
  Future<void> playNext(Track track, {String? accountIdentity}) async {
    nextQueued = track.id;
  }

  @override
  Future<void> moveQueueItem(int from, int to) async {
    final active = current;
    queue.insert(to, queue.removeAt(from));
    cursor = queue.indexOf(active!);
    changed();
  }

  @override
  Future<void> reverseQueue() async {
    final reversed = queue.reversed.toList();
    queue
      ..clear()
      ..addAll(reversed);
    cursor = queue.length - 1 - cursor;
    changed();
  }

  @override
  Future<void> removeQueueItem(int index) async {
    queue.removeAt(index);
    if (index < cursor) cursor--;
    changed();
  }

  @override
  Future<void> clearQueue() async {
    queue.clear();
    cursor = -1;
    position = 0;
    playing = false;
    changed();
  }

  @override
  String get queueSourceLabel => '自选队列';
  @override
  bool playing = false;
  @override
  bool get loading => false;
  @override
  bool get buffering => false;
  @override
  String? get error => null;
  @override
  String? get warning => null;
  @override
  String? get entitlementStatus => null;
  @override
  double position = 35;
  @override
  double get duration => current?.duration ?? 0;

  bool failResume = false;
  @override
  Future<void> resume() async {
    if (failResume) throw const XmlyException('audio_device', '测试播放失败');
    playing = true;
    changed();
  }

  @override
  Future<void> pause() async {
    playing = false;
    changed();
  }

  @override
  Future<void> next() async {
    cursor = 1;
    position = 0;
    changed();
  }

  @override
  Future<void> seek(double seconds, {int? expectedEpoch}) async {
    if (expectedEpoch != null && expectedEpoch != playbackEpoch) return;
    position = seconds;
    changed();
  }

  @override
  Future<void> seekForward() async {
    position += effectiveSettings.seekForwardSeconds;
    changed();
  }

  @override
  Future<void> bookmark() async => bookmarks.add(position);
}

class _Client extends XmlyClient {
  int badgeReads = 0;
  String scenario = '';
  bool cloud = false;
  @override
  bool get accountAvailable => cloud;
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
  bool offline = false;
  int albumTotal = 1;
  int? cloudChapter;
  bool failNextPage = false;
  int? browseSort;

  @override
  Future<AlbumPage> album(
    String albumId, {
    int page = 1,
    int pageSize = xmlyAlbumPageSize,
    bool ascending = true,
  }) async {
    if (offline || (failNextPage && page > 1))
      throw const XmlyException('network', 'offline');
    if (albumId == '77071681') {
      badgeReads++;
      final album = Album(
        id: albumId,
        total: 216,
        raw: const {'isPaid': true, 'vipFreeType': 1},
      );
      return AlbumPage(
        album: album,
        tracks: [
          for (int n = 1; n <= 200; n++)
            Track.fromApi(
              {'trackId': n, 'isPaid': true, 'isFree': n <= 10},
              album: album,
              position: n,
            ),
        ],
        page: page,
        pageSize: pageSize,
        total: 216,
        ascending: ascending,
      );
    }
    return AlbumPage(
      album: Album(
        id: albumId,
        title: '最近一',
        artist: '示例作者',
        total: albumTotal,
      ),
      tracks: cloudChapter == null
          ? [Track(id: '81', albumId: albumId, title: '示例章节', duration: 60)]
          : [
              for (
                int i = (page - 1) * pageSize + 1;
                i <= page * pageSize && i <= albumTotal;
                i++
              )
                Track.fromApi({
                  'trackId': 80 + i,
                  'albumId': 21,
                  'title': '第$i集',
                  'duration': 60,
                }, position: i),
            ],
      page: page,
      pageSize: pageSize,
      total: albumTotal,
      ascending: ascending,
    );
  }

  @override
  Future<String?> fetchManuscript(String trackId) async => null;

  @override
  Future<Track> track(String trackId, {bool force = false}) async =>
      Track(id: trackId, raw: const {'likes': 3});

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
    if (path == '/mobile/v1/album/info') {
      badgeReads++;
      expect(account, isFalse);
      expect(query?['albumId'], '77071681');
      return {
        'albumId': 77071681,
        'title': '命案凶手',
        'isPaid': true,
        'vipFreeType': 1,
      };
    }
    if (path.contains('/history/query/')) {
      return {
        'data': {
          'hasMore': false,
          'listenModels': [
            {
              'type': 1,
              'childId': cloudChapter != null
                  ? 80 + cloudChapter!
                  : scenario.endsWith('Done') || scenario == 'cloudBeforeOutro'
                  ? 81
                  : 82,
              'itemId': 21,
              'childTitle': scenario == 'cloudBlank'
                  ? ''
                  : scenario == 'cloudDone'
                  ? '第一条下载'
                  : '第二条下载',
              'breakSecond': cloudChapter != null
                  ? 50
                  : switch (scenario) {
                      'cloudOutroDone' => 50,
                      'cloudAlmostDone' => 59,
                      'cloudBeforeOutro' => 45,
                      'cloudTwoDone' ||
                      'cloudMissingDone' ||
                      'cloudEmptyDone' ||
                      'cloudDone' ||
                      'cloudUnknownDone' => 60,
                      _ => 37,
                    },
              'length':
                  scenario == 'cloudBlank' || scenario == 'cloudUnknownDone'
                  ? 0
                  : 60,
              'endedAt': 5000,
            },
          ],
        },
      };
    }
    if (path.startsWith('/comment-mobile/v1/track/comment/')) {
      return {
        'comment': {'pageId': 1, 'totalCount': 0, 'maxPageId': 0, 'list': []},
      };
    }
    if (path.contains('/subPages/')) {
      return {
        'data': {
          'subPages': [
            {'pageId': 1, 'title': '推荐'},
          ],
        },
      };
    }
    if (path.contains('/modules/')) {
      return {
        'data': {
          'modules': {
            'list': [
              {
                'moduleCode': 'contentPool',
                'title': '精选专题',
                'list': [
                  {'albumId': 11, 'albumTitle': '推荐专辑', 'trackCount': 20},
                ],
              },
            ],
          },
        },
      };
    }
    if (path == '/revision/category/v2/allCategory') {
      return {
        'data': {
          'categories': [
            {'id': 1, 'title': '音乐'},
          ],
        },
      };
    }
    if (path == '/revision/category/v2/albums') {
      browseSort = query?['sort'] as int?;
      return {
        'data': {
          'pageNum': 1,
          'pageSize': 20,
          'total': 3,
          'albums': [
            {'albumId': 21, 'albumTitle': '最近一'},
            {'albumId': 22, 'albumTitle': '最近二'},
            {'albumId': 23, 'albumTitle': '最近三'},
          ],
        },
      };
    }
    if (path == '/revision/rank/v3/cluster') {
      return {
        'data': {
          'clusterType': [
            {
              'rankClusterTypeCode': 'hot',
              'rankType': 2,
              'rankClusterTypeId': 1,
              'rankClusterCategories': [
                {'categoryId': 0, 'rankClusterId': 1, 'rankId': 1},
              ],
            },
          ],
        },
      };
    }
    if (path == '/revision/rank/v3/element') {
      return {
        'data': {
          'typeId': 1,
          'clusterId': 1,
          'rankList': [
            {
              'rankId': 1,
              'title': '热播榜',
              'count': 1,
              'albums': [
                {'id': 31, 'albumTitle': '榜单专辑'},
              ],
            },
          ],
        },
      };
    }
    throw StateError('Unexpected fixture request $path');
  }
}
