import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmgo/common/widgets/glass_dialog.dart';
import 'package:xmgo/common/widgets/glass_menu.dart';
import 'package:xmgo/common/widgets/glass_surface.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Glass menus and dialogs retain their results in $brightness', (
      tester,
    ) async {
      String? selection;
      String? reply;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  XmGlassPopupMenuButton<String>(
                    tooltip: '操作',
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'play', child: Text('播放')),
                      PopupMenuItem(value: 'download', child: Text('下载')),
                    ],
                    onSelected: (value) => selection = value,
                  ),
                  XmGlassMenuAnchor(
                    builder: (context, controller, _) => TextButton(
                      onPressed: controller.open,
                      child: const Text('更多选项'),
                    ),
                    menuChildren: [
                      MenuItemButton(
                        onPressed: () => selection = 'queue',
                        child: const Text('加入队列'),
                      ),
                      MenuItemButton(
                        onPressed: () => selection = 'mode',
                        child: const Text('播放模式'),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () async {
                      reply = await showXmGlassDialog<String>(
                        context: context,
                        barrierDismissible: false,
                        builder: (context) => XmGlassAlertDialog(
                          title: const Text('编辑备注'),
                          content: const TextField(),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, 'saved'),
                              child: const Text('保存'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('打开弹窗'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('操作'));
      await tester.pumpAndSettle();
      expect(find.byType(XmGlassSurface), findsOneWidget);
      await tester.tap(find.text('下载'));
      await tester.pumpAndSettle();
      expect(selection, 'download');

      await tester.tap(find.text('更多选项'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
      await tester.tap(find.text('加入队列'));
      await tester.pumpAndSettle();
      expect(selection, 'queue');

      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
      await tester.tapAt(const Offset(10, 240));
      await tester.pumpAndSettle();
      expect(find.text('编辑备注'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '继续收听');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(reply, 'saved');
      expect(tester.takeException(), isNull);
    });
  }
}
