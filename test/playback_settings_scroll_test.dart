import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/common/theme.dart';
import 'package:xmgo/pages/backup_page.dart';
import 'package:xmgo/pages/download_settings_page.dart';
import 'package:xmgo/pages/playback_settings_page.dart';
import 'package:xmgo/services/app_runtime.dart';
import 'package:xmgo/services/player_service.dart';
import 'package:xmgo/storage/app_storage.dart';

class _Store extends Fake implements AppStorage {
  final saved = Completer<void>();

  @override
  final state = <String, dynamic>{'settings': <String, dynamic>{}};

  @override
  Future<void> transaction(void Function(Map<String, dynamic>) change) async {
    await saved.future;
    change(state);
  }
}

class _Player extends Fake implements PlayerService {
  @override
  PlaybackSettings get effectiveSettings => PlaybackSettings.parse({});
  @override
  double get duration => 0;
  @override
  Null get current => null;
  @override
  Future<bool> applySettings({bool updateSource = true}) async => true;
}

class _Runtime extends ChangeNotifier implements AppRuntime {
  @override
  final _Store storage = _Store();
  @override
  final player = _Player();
  @override
  bool restoreNeedsReload = false;
  int reloads = 0;
  @override
  Future<void> reloadAfterRestore() async {
    reloads++;
    restoreNeedsReload = false;
    notifyListeners();
  }

  @override
  void changed() => notifyListeners();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'restore failure offers a working retry and blocks a second import',
    (tester) async {
      final runtime = _Runtime()..restoreNeedsReload = true;
      addTearDown(runtime.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: BackupPage(runtime: runtime)),
        ),
      );
      expect(find.textContaining('不含登录凭据和音频文件'), findsOneWidget);
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, '恢复备份')).enabled,
        isFalse,
      );
      await tester.tap(find.text('重试加载'));
      await tester.pumpAndSettle();
      expect(runtime.reloads, 1);
      expect(find.text('重试加载'), findsNothing);
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, '恢复备份')).enabled,
        isTrue,
      );
    },
  );
  testWidgets('inactive flushes download preferences before debounce', (
    tester,
  ) async {
    final runtime = _Runtime();
    runtime.storage.saved.complete();
    addTearDown(runtime.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DownloadSettingsPage(runtime: runtime)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('parallelism')), '6');
    await tester.pump(const Duration(milliseconds: 50));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.idle();
    final saved = runtime.storage.state['settings']['download']?['parallelism'];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    expect(saved, 6);
  });
  for (final data in {
    'parallelism': '5',
    'retryLimit': '93',
    'minimumFreeMiB': '786',
    'filenamePattern': '{title}-ok',
  }.entries) {
    testWidgets('Download autosave keeps the active editor: ${data.key}', (
      tester,
    ) async {
      final runtime = _Runtime();
      addTearDown(runtime.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DownloadSettingsPage(runtime: runtime)),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(ValueKey(data.key));
      await tester.scrollUntilVisible(
        field,
        150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(tester.element(field), alignment: 0.45);
      await tester.pumpAndSettle();
      await tester.enterText(field, data.value);
      await tester.pump();
      EditableText input() => tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      final initial = input().controller;
      final y = tester.getCenter(field).dy;
      void check(String value) {
        expect(input().focusNode.hasFocus, isTrue);
        expect(input().controller, same(initial));
        expect(input().controller.text, value);
        expect(tester.getCenter(field).dy, closeTo(y, 0.1));
      }

      await tester.pump(const Duration(milliseconds: 420));
      await tester.pump();
      check(data.value);
      final latest = data.key == 'retryLimit' ? '934' : data.value;
      if (latest != data.value) await tester.enterText(field, latest);
      runtime.storage.saved.complete();
      await tester.pumpAndSettle();
      check(latest);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      check(latest);
      expect(
        runtime.storage.state['settings']['download'][data.key].toString(),
        latest,
      );
    });
  }

  for (final add in [true, false]) {
    testWidgets('Seconds step from draft, increase=$add', (tester) async {
      final runtime = _Runtime();
      addTearDown(runtime.dispose);
      runtime.storage.saved.complete();
      await tester.pumpWidget(
        MaterialApp(home: PlaybackSettingsPage(runtime: runtime)),
      );
      await tester.pumpAndSettle();
      final input = find.byType(TextFormField).first;
      final step = find.byWidgetPredicate(
        (w) =>
            w is IconButton && w.tooltip == (add ? '跳过片头增加 1 秒' : '跳过片头减少 1 秒'),
      );
      for (final invalid in ['', '3601', add ? '3600' : '0']) {
        await tester.enterText(input, invalid);
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(step).onPressed, isNull);
      }
      await tester.enterText(input, '35');
      await tester.pumpAndSettle();
      await tester.tap(step);
      await tester.pumpAndSettle();
      final expected = add ? 36 : 34;
      expect(
        runtime.storage.state['settings']['playback']['skipIntroSeconds'],
        expected,
      );
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .controller
            .text,
        '$expected',
      );
    });
  }

  for (final quick in [false, true]) {
    for (final width in [320.0, 390.0, 430.0]) {
      testWidgets(
        'Speed stays anchored while saving (quick=$quick, width=$width)',
        (tester) async {
          final runtime = _Runtime();
          addTearDown(runtime.dispose);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, quick ? 580 : 844);
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: getThemeData(
                seedColor: const Color(AppAppearance.defaultSeedColor),
                brightness: quick ? Brightness.dark : Brightness.light,
              ).copyWith(platform: TargetPlatform.iOS),
              home: PlaybackSettingsPage(
                runtime: runtime,
                quick: quick,
                albumId: quick ? '5' : null,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final slider = find.byKey(const ValueKey('speed'));
          await tester.scrollUntilVisible(
            slider,
            180,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await Scrollable.ensureVisible(
            tester.element(slider),
            alignment: 0.4,
          );
          await tester.pumpAndSettle();
          final control = tester.widget<Slider>(slider);
          expect(
            (control.max - control.min) / control.divisions!,
            closeTo(0.05, .00001),
          );
          final rect = tester.getRect(slider);
          void expectAnchored() {
            expect(slider, findsOneWidget);
            expect(tester.getCenter(slider).dy, closeTo(rect.center.dy, 0.1));
          }

          final drag = await tester.startGesture(
            Offset(rect.left + rect.width * .25, rect.center.dy),
          );
          await drag.moveTo(
            Offset(rect.left + rect.width * .8, rect.center.dy),
          );
          await tester.pump(const Duration(milliseconds: 32));
          expectAnchored();
          final chosen = tester.widget<Slider>(slider).value;
          expect(chosen, greaterThan(1));
          await drag.up();
          await tester.pump();
          expectAnchored();
          expect(tester.widget<Slider>(slider).onChanged, isNull);
          await tester.pump(const Duration(milliseconds: 100));
          expectAnchored();
          runtime.storage.saved.complete();
          await tester.pumpAndSettle();
          expectAnchored();
          expect(tester.widget<Slider>(slider).onChanged, isNotNull);
          final settings = runtime.storage.state['settings'];
          final saved = quick
              ? settings['albumOverrides']['5']
              : settings['playback'];
          expect(saved['speed'], closeTo(chosen, .001));
        },
      );
    }
  }
}
