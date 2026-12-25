import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  testWidgets('追加长代码只更新末尾分组，闭合时切换为语法高亮', (w) async {
    final source = '```rust\n${'fn first() {}\n' * 120}';
    Future<void> show(String text, {bool done = false}) => w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownView(
              streaming: !done,
              root: Node.tree(parseMessage((text, done))),
            ),
          ),
        ),
      ),
    );
    final first = find.textContaining('fn first').first;
    await show(source);
    await w.pumpAndSettle();
    final text = w.widget<Text>(first);
    await show('${source}fn last() {}');
    await w.pumpAndSettle();
    expect(w.widget<Text>(first), same(text));
    await show('${source}fn last() {}\n```', done: true);
    await w.pumpAndSettle();
    final highlighted = w.widget<Text>(first).textSpan! as TextSpan;
    expect(highlighted.children, isNotEmpty);
  });
  testWidgets('超长单段按视口显示，追加时复用已排版的开头', (w) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final source = '开头${'中文单段正文👩🏽‍💻' * 600}中间${'后半段正文' * 1600}结尾';
    Future<void> show(String text) => w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: MarkdownView(
              streaming: true,
              root: Node.tree(parseMessage((text, false))),
            ),
          ),
        ),
      ),
    );
    await show(source);
    await w.pumpAndSettle();
    final first = w.widget<Text>(find.textContaining('开头'));
    expect(find.textContaining('中间'), findsNothing);
    await show('$source续');
    await w.pumpAndSettle();
    expect(w.widget<Text>(find.textContaining('开头')), same(first));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await w.pumpAndSettle();
    expect(find.textContaining('结尾续'), findsOneWidget);
    expect(find.textContaining('开头'), findsNothing);
    expect(w.takeException(), isNull);
  });
  testWidgets('窄屏多行长文跳转后标题保持在视口，行距重排不丢位置', (w) async {
    final paragraph = '${'这是用于重排的长段落。' * 6}\n\n';
    final source = '# 开篇\n\n${paragraph * 150}## 目标章节\n\n${paragraph * 80}';
    await w.pumpWidget(TestPage(home: Reply(source, fullscreen: true)));
    for (var i = 0; i < 80 && find.byTooltip('章节目录').evaluate().isEmpty; i++) {
      await w.pump(const Duration(milliseconds: 40));
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await w.pumpAndSettle();
    await w.tap(find.byTooltip('章节目录'));
    await w.pumpAndSettle();
    await w.tap(
      find.descendant(of: find.byType(ListTile), matching: find.text('目标章节')),
    );
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('目标章节')).dy, inInclusiveRange(56, 125));
    await w.tap(find.byTooltip('行距'));
    await w.pumpAndSettle();
    await w.tap(find.text('1.85'));
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('目标章节')).dy, inInclusiveRange(56, 125));
  });

  testWidgets('键盘全选后复制包含屏幕外段落与代码分组换行', (w) async {
    String? copied;
    final messenger = w.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final text = List.generate(200, (i) => '内容$i').join('\n\n');
    final code = List.generate(100, (i) => 'line$i').join('\n');
    final paragraph = '无换行长段👩🏽‍💻' * 480;
    final source = '$text\n\n$paragraph\n\n```text\n$code\n```';
    await w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownView(root: Node.tree(parseMessage((source, true)))),
          ),
        ),
      ),
    );
    await w.pumpAndSettle();
    await w.tap(find.text('内容0'));
    await w.pumpAndSettle();
    await w.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await w.sendKeyEvent(LogicalKeyboardKey.keyA);
    await w.pumpAndSettle();
    await w.sendKeyEvent(LogicalKeyboardKey.keyC);
    await w.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await w.pumpAndSettle();
    expect(copied, contains('内容199'));
    expect(copied, contains(paragraph));
    expect(copied, contains(code));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('流式追加后稳定的普通段落、列表与引用复用显示组件', (w) async {
    Future<void> show(String tail) => w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: MarkdownView(
            streaming: true,
            root: Node.tree(
              parseMessage(('段落\n\n- 列表\n\n> 引用\n\n$tail', false)),
            ),
          ),
        ),
      ),
    );
    await show('尾');
    final nodes = {
      for (final text in ['段落', '列表', '引用'])
        text: w.widget<Text>(find.text(text)),
    };
    await show('尾部');
    for (final entry in nodes.entries) {
      expect(w.widget<Text>(find.text(entry.key)), same(entry.value));
    }
    expect(find.text('尾部'), findsOneWidget);
  });

  for (final kind in ['段落', '表格', '代码', '列表', '引用']) {
    testWidgets('长$kind 仅挂载视口附近的内容，顶部和底部都能到达', (w) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final source = switch (kind) {
        '段落' => List.generate(500, (i) => '条目$i').join('\n\n'),
        '列表' => List.generate(500, (i) => '- 条目$i').join('\n'),
        '引用' => List.generate(500, (i) => '> 条目$i').join('\n>\n'),
        '表格' =>
          '|列|值|\n|---|---|\n${List.generate(500, (i) => '|条目$i|值|').join('\n')}',
        _ => '```text\n${List.generate(500, (i) => '条目$i').join('\n')}\n```',
      };
      await w.pumpWidget(
        TestPage(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: MarkdownView(
                root: Node.tree(parseMessage((source, false))),
              ),
            ),
          ),
        ),
      );
      await w.pumpAndSettle();
      Finder row(int i) => find.textContaining('条目$i', findRichText: true);
      expect(row(0), findsWidgets);
      expect(row(250), findsNothing);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await w.pumpAndSettle();
      expect(row(499), findsWidgets);
      expect(
        w.getTopLeft(row(499).first).dy,
        inInclusiveRange(0, scroll.position.viewportDimension),
      );
      expect(row(0), findsNothing);
      expect(w.takeException(), isNull);
    });
  }
}
