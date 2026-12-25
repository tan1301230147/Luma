import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/viewports.dart';
import '../support/fixtures.dart' show Memory, g;
import 'input_replay.dart';

void expectComposerActions(WidgetTester w, String action) {
  final add = w.getRect(find.byTooltip('添加附件'));
  final submit = w.getRect(find.byTooltip(action));
  expect(add.width, greaterThanOrEqualTo(48));
  expect(submit.width, greaterThanOrEqualTo(48));
  expect(add.center.dy, closeTo(submit.center.dy, .1));
  expect(add.right, closeTo(submit.left, .1));
  expect(submit.right, closeTo(w.getRect(find.byType(TextField)).right, .1));
}

void main() {
  setUpMobileViewport();
  for (final attached in [false, true]) {
    testWidgets('缩到单行高度后保留引用换行和组字，附件=$attached', (w) async {
      addTearDown(w.view.resetViewInsets);
      final vault = Memory();
      await vault.save('gateway', Book([g]).toJson());
      await vault.save('theme', {'mode': 'light', 'zoom': 130});
      await w.pumpWidget(Luma(vault));
      await w.pumpAndSettle();
      final field = find.byType(TextField);
      final chat = ProviderScope.containerOf(
        w.element(field),
      ).read(chatProvider.notifier);
      if (attached) {
        chat.updateAttachments([
          {'name': '示例.txt', 'size': 10, 'kind': 'text'},
        ]);
        await w.pumpAndSettle();
      }
      const draft = '> 第一行\n> 第二行\n\n继续';
      await w.enterText(field, draft);
      await w.pumpAndSettle();
      final editor = w.widget<TextField>(field).controller!;
      w.view.viewInsets = FakeViewPadding(
        bottom: Viewports.mobile.height - (attached ? 245 : 300),
      );
      await w.pumpAndSettle();
      expect(w.takeException(), isNull);
      expect(editor.text, draft);
      final composing = TextEditingValue(
        text: '${draft}zhong',
        selection: TextSelection.collapsed(offset: draft.length + 5),
        composing: TextRange(start: draft.length, end: draft.length + 5),
      );
      w.testTextInput.updateEditingValue(composing);
      await w.pump();
      expect(editor.value, composing);
      expect(chat.current!.draft, composing.text);
      expect(w.getSize(field).height, lessThanOrEqualTo(70));
      expectComposerActions(w, '发送');
      if (attached) expect(find.byTooltip('移除附件 示例.txt'), findsOneWidget);
      w.testTextInput.enterText('$draft中文\n下一行');
      await w.pumpAndSettle();
      expect(editor.text, '$draft中文\n下一行');
      w.view.resetViewInsets();
      await w.pumpAndSettle();
      expect(chat.current!.draft, editor.text);
      expect(chat.current!.draftAttachments, hasLength(attached ? 1 : 0));
      expect(w.takeException(), isNull);
      await w.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('当前回答继续生成时上一轮的已排版正文不重复构建', (w) async {
    final page = InputReplay(w);
    await page.start();
    page.request.step.emit('短回复');
    await page.parsed('短回复');
    final bodies = find.byType(MarkdownView);
    expect(bodies, findsNWidgets(2));
    final previous = w.widget<MarkdownView>(bodies.first);
    page.request.step.emit('继续');
    await page.parsed('短回复继续');
    expect(w.widget<MarkdownView>(bodies.first), same(previous));
    expect(page.body.root!.plainText, '短回复继续');
    expectComposerActions(w, '停止生成');
    await w.tap(find.byTooltip('停止生成'));
    await w.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('已完成的回复切换窗口尺寸和键盘焦点时保留草稿、选区和底部跟随', (w) async {
    final page = InputReplay(w);
    await page.start();
    final text = '已完成的回答。\n\n' * 60;
    page.request.step.emit(text);
    page.request.finish();
    await page.parsed(text);
    final input = find.byType(TextField);
    await w.enterText(input, '继续提问');
    const selected = TextSelection(baseOffset: 1, extentOffset: 3);
    page.field.controller!.selection = selected;
    await w.pump();
    for (final size in [Viewports.desktop, Viewports.mobile]) {
      w.useViewport(size);
      await w.pumpAndSettle();
      expectComposerActions(w, '发送');
      final field = w.widget<TextField>(input);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection, selected);
      expect(page.follow.scroll.position.extentAfter, lessThanOrEqualTo(1));
    }
    await w.sendKeyEvent(LogicalKeyboardKey.tab);
    await w.pumpAndSettle();
    expect(page.field.focusNode!.hasFocus, isFalse);
    await w.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await w.sendKeyEvent(LogicalKeyboardKey.tab);
    await w.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await w.pumpAndSettle();
    expect(page.field.focusNode!.hasFocus, isTrue);
    expect(page.field.controller!.text, '继续提问');
    expect(page.follow.widget.thread!.draft, '继续提问');
    expect(page.follow.scroll.position.extentAfter, lessThanOrEqualTo(1));
    expect(page.follow.widget.thread!.anchor, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('上翻后组字、取消和键盘高度变化不重建未变化的长回复，后续分片仍能显示与停止', (w) async {
    final page = InputReplay(w);
    await page.start();
    final text = '用于复测上翻、输入和取消。\n\n' * 55;
    page.request.step.emit(text);
    await page.parsed(text);
    await page.pause();
    final offset = page.follow.scroll.offset;
    final input = page.field.controller!;
    final original = page.body;
    await w.tap(find.byType(TextField));
    await w.pump();
    w.testTextInput.updateEditingValue(InputReplay.composing);
    // Leave the same 464 logical pixels above the keyboard on every phone.
    for (final inset in [
      96.0,
      240.0,
      w.view.physicalSize.height / w.view.devicePixelRatio - 464,
    ]) {
      w.view.viewInsets = FakeViewPadding(bottom: inset);
      await w.pump();
      expect(input.value, InputReplay.composing);
      expect(page.follow.scroll.offset, closeTo(offset, 1));
    }
    expect(w.widget<TextField>(find.byType(TextField)).maxLines, 2);
    w.testTextInput.updateEditingValue(InputReplay.draft);
    await w.pump();
    page.field.focusNode!.unfocus();
    w.view.resetViewInsets();
    await w.pump();
    expect(page.body, same(original));
    expect(w.widget<TextField>(find.byType(TextField)).maxLines, 4);
    expect(input.value, InputReplay.draft);
    expect(page.follow.widget.thread!.draft, InputReplay.draft.text);
    expect(page.follow.scroll.offset, closeTo(offset, 1));
    page.request.step.emit('新分片');
    // The controller publishes a partial reply before the parser's next batch.
    await w.pump(const Duration(milliseconds: 50));
    expect(page.body, same(original));
    await page.parsed('$text新分片');
    expect(page.body.root!.plainText, endsWith('新分片'));
    expect(page.follow.scroll.offset, closeTo(offset, 1));
    await w.tap(find.byTooltip('停止生成'));
    await w.pumpAndSettle();
    expect(page.request.stopped, isTrue);
    expect(input.value, InputReplay.draft);
    expect(page.follow.scroll.offset, closeTo(offset, 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
