import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/features/preview/preview.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import '../chat/session_test.dart' show Memory, g;

void main() {
  testWidgets('管理与导出在一级菜单左侧展开，返回先收起子菜单', (w) async {
    w.view.devicePixelRatio = 1;
    addTearDown(w.view.reset);
    final vault = Memory();
    await vault.save('gateway', Book([g]).toJson());
    final thread = Thread(g.url)
      ..turns.add(Turn('测试导出', 'demo')..answer = '正文');
    await vault.save('history', [thread.toJson()]);
    await w.pumpWidget(Luma(vault));
    await w.pumpAndSettle();
    final chat = ProviderScope.containerOf(
      w.element(find.byType(TextField)),
    ).read(chatProvider.notifier);
    chat.open(chat.all.single);
    for (final width in [398.0, 320.0, 440.0, 1360.0]) {
      w.view.physicalSize = Size(width, 880);
      await w.pumpAndSettle();
      final trigger = find.byTooltip('对话选项');
      final title = find.descendant(
        of: find.byType(prism.TextButton),
        matching: find.text('Luma'),
      );
      expect(
        w.getCenter(title).dx,
        closeTo(w.getCenter(find.byType(Exchange)).dx, 1),
      );
      final anchor = w.getRect(
        find
            .ancestor(of: trigger, matching: find.byType(prism.IconButton))
            .first,
      );
      await w.tap(trigger);
      await w.pumpAndSettle();
      final branch = find.text('管理与导出');
      final original = w.getRect(branch);
      await w.tap(branch);
      await w.pumpAndSettle();
      final menu = w.getRect(find.byKey(const ValueKey('usage-popup')));
      expect(menu.top, closeTo(anchor.bottom + 6, 2));
      expect(menu.left, lessThanOrEqualTo(anchor.center.dx));
      expect(menu.right, greaterThanOrEqualTo(anchor.center.dx));
      expect(find.text('导出 Markdown'), findsNothing);
      expect(find.text('导出对话记录'), findsOneWidget);
      expect(w.getRect(branch), original);
      final child = w.getRect(find.byKey(const ValueKey('submenu-popup')));
      expect(child.left, greaterThanOrEqualTo(15.9));
      expect(child.right, closeTo(menu.left - 6, 1));
      expect(w.getCenter(find.text('重命名')).dy, closeTo(original.center.dy, 2));
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(find.text('导出对话记录'), findsNothing);
      expect(branch, findsOneWidget);
      await w.tap(branch);
      await w.pumpAndSettle();
      await w.tap(find.text('重命名'));
      await w.pumpAndSettle();
      expect(branch, findsNothing);
      expect(find.text('重命名对话'), findsOneWidget);
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      await w.tap(trigger);
      await w.pumpAndSettle();
      await w.tap(branch);
      await w.pumpAndSettle();
      await w.tapAt(const Offset(2, 2));
      await w.pumpAndSettle();
      expect(branch, findsNothing);
      expect(find.text('重命名'), findsNothing);
      if (width == 398) {
        await w.tap(trigger);
        await w.pumpAndSettle();
        for (final open in [true, false, true]) {
          await w.tap(branch);
          await w.pumpAndSettle();
          expect(find.text('重命名'), open ? findsOneWidget : findsNothing);
        }
        await w.tap(find.text('在对话中查找'));
        await w.pumpAndSettle();
        expect(branch, findsNothing);
        expect(find.text('重命名'), findsNothing);
        expect(find.text('在对话中查找'), findsOneWidget);
        await w.binding.handlePopRoute();
        await w.pumpAndSettle();
      }
    }
  });
  testWidgets(
    'Previews respect the selected version, block, draft and adaptive width',
    (w) async {
      w.view.devicePixelRatio = 1;
      addTearDown(w.view.resetDevicePixelRatio);
      addTearDown(w.view.resetPhysicalSize);
      w.view.physicalSize = const Size(1300, 760);
      final vault = Memory();
      await vault.save('gateway', Book([g]).toJson());
      final turn = Turn('页面示例', 'demo')..answer = '第一版';
      turn.regenerate('demo', endpoint: g.url);
      turn.answer = '第二版';
      turn.finish();
      final thread = Thread(g.url)..turns.add(turn);
      await vault.save('history', [thread.toJson()]);
      await w.pumpWidget(Luma(vault));
      await w.pumpAndSettle();
      final field = find.byType(TextField);
      final chat = ProviderScope.containerOf(
        w.element(field),
      ).read(chatProvider.notifier);
      chat.open(chat.all.single);
      await w.pumpAndSettle();
      await w.enterText(field, '草稿');
      final editor = w.widget<TextField>(field).controller;
      Future<void> preview(int index) async {
        await openBlockPreview(
          w.element(find.byType(Exchange)),
          language: 'html',
          source: '<h1>第 $index 块</h1>',
          index: index,
        );
        await w.pumpAndSettle();
        expect(find.byTooltip('关闭预览'), findsOneWidget);
      }

      await preview(0);
      expect(find.text('聊天历史'), findsOneWidget);
      await w.tap(find.text('源码'));
      await w.pumpAndSettle();
      expect(find.text('<h1>第 0 块</h1>'), findsOneWidget);
      await preview(1);
      expect(find.text('<h1>第 0 块</h1>'), findsNothing);
      await w.tap(find.byTooltip('刷新预览'));
      await w.pumpAndSettle();
      await w.tap(find.byTooltip('全屏预览'));
      await w.pumpAndSettle();
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(find.byTooltip('关闭预览'), findsOneWidget);
      w.view.physicalSize = const Size(960, 740);
      await w.pumpAndSettle();
      expect(find.text('聊天历史'), findsNothing);
      expect(field, findsOneWidget);
      await w.showKeyboard(field);
      final focus = w.widget<TextField>(field).focusNode!;
      expect(focus.hasFocus, isTrue);
      w.view.physicalSize = const Size(375, 740);
      await w.pumpAndSettle();
      expect(field, findsNothing);
      expect(focus.hasFocus, isFalse);
      expect(focus.canRequestFocus, isFalse);
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(find.byTooltip('关闭预览'), findsNothing);
      expect(w.widget<TextField>(field).controller, same(editor));
      expect(editor!.text, '草稿');
      w.view.physicalSize = const Size(1300, 760);
      await w.pumpAndSettle();
      await preview(1);
      chat.current!.turns.single.answer = '撤销续写';
      chat.refresh();
      await w.pumpAndSettle();
      expect(find.byTooltip('关闭预览'), findsNothing);
      await preview(1);
      chat.current!.turns.single.selectVersion(0);
      chat.refresh();
      await w.pumpAndSettle();
      expect(find.byTooltip('关闭预览'), findsNothing);
      await preview(0);
      chat.newChat();
      await w.pumpAndSettle();
      expect(find.byTooltip('关闭预览'), findsNothing);
      expect(w.takeException(), isNull);
    },
  );
  testWidgets(
    'A shared chat survives drawer, sidebar, collapse and keyboard changes',
    (w) async {
      w.view.devicePixelRatio = 1;
      addTearDown(w.view.resetDevicePixelRatio);
      addTearDown(w.view.resetPhysicalSize);
      w.view.physicalSize = const Size(719, 740);
      final vault = Memory();
      await vault.save('gateway', Book([g]).toJson());
      await w.pumpWidget(Luma(vault));
      await w.pumpAndSettle();
      final field = find.byType(TextField);
      await w.enterText(field, '保留原有草稿');
      final editor = w.widget<TextField>(field).controller!;
      editor.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
      await w.pumpAndSettle();
      final chat = ProviderScope.containerOf(
        w.element(field),
      ).read(chatProvider.notifier);
      final before = chat.current;
      expect(find.text('聊天历史'), findsNothing);
      for (final width in [720.0, 960.0, 1280.0]) {
        w.view.physicalSize = Size(width, 740);
        await w.pumpAndSettle();
        expect(find.text('聊天历史'), findsOneWidget);
        expect(find.byTooltip('收起会话栏'), findsOneWidget);
        expect(w.widget<TextField>(field).controller, same(editor));
        expect(chat.current, same(before));
        expect(
          editor.selection,
          const TextSelection(baseOffset: 1, extentOffset: 3),
        );
        expect(w.takeException(), isNull);
      }
      await w.tap(find.byTooltip('收起会话栏'));
      await w.pumpAndSettle();
      expect(find.text('聊天历史'), findsNothing);
      await w.tap(find.byTooltip('展开会话栏'));
      await w.pumpAndSettle();
      expect(find.text('聊天历史'), findsOneWidget);
      w.view.physicalSize = const Size(375, 720);
      await w.pumpAndSettle();
      await w.tap(find.byTooltip('菜单'));
      await w.pumpAndSettle();
      expect(find.text('聊天历史'), findsOneWidget);
      expect(chat.current, same(before));
    },
  );
}
