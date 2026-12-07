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
import 'package:xmgo/pages/player_queue_panel.dart';
import 'package:xmgo/pages/shell_page.dart';
import 'package:xmgo/services/account_service.dart';
import 'package:xmgo/services/album_cache.dart';
import 'package:xmgo/services/app_runtime.dart';
import 'package:xmgo/services/auto_download_service.dart';
import 'package:xmgo/services/download_service.dart';
import 'package:xmgo/services/player_service.dart';
import 'package:xmgo/services/usage_ledger.dart';
import 'package:xmgo/storage/app_storage.dart';
import 'package:xmgo/storage/credential_store.dart';

void main() {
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
  List<DownloadTask> get tasks => const [];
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
  final _Client client = _Client();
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

  final VoidCallback changed;
  final bookmarks = <double>[];
  @override
  final XmlyClient currentClient;
  @override
  final policy = PlaybackPolicy();
  @override
  final effectiveSettings = PlaybackSettings.parse({});
  @override
  final queue = [
    Track(id: '42', title: '第一集', album: '演示专辑', duration: 100),
    Track(id: '43', title: '第二集', album: '演示专辑', duration: 100),
  ];
  @override
  Track get current => queue[cursor];
  @override
  int cursor = 0;
  @override
  int get playbackEpoch => cursor;
  @override
  String get queueSource => 'custom';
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
  double get duration => current.duration;

  @override
  Future<void> resume() async {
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
  Future<void> seekForward() async {
    position += effectiveSettings.seekForwardSeconds;
    changed();
  }

  @override
  Future<void> bookmark() async => bookmarks.add(position);
}

class _Client extends XmlyClient {
  int? browseSort;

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
