import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/follow_chat.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:luma_agent/style.dart';

void main() {
  testWidgets('聊天上翻后目录固定在视口并可跳转', (w) async {
    final text = '# 第一章\n\n${'段落\n\n' * 50}## 第二章\n\n${'结尾\n\n' * 50}';
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FollowChat(
            (c) => ListView(controller: c, children: [Reply(text)]),
          ),
        ),
      ),
    );
    final toc = find.byTooltip('章节目录');
    for (var i = 0; i < 60 && toc.evaluate().isEmpty; i++) {
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await w.pump(const Duration(milliseconds: 20));
    }
    // Leave the final two-line usage footer unobstructed.
    expect(w.getBottomRight(toc).dy, lessThanOrEqualTo(600 - 72));
    await w.drag(find.byType(ListView), const Offset(0, 320));
    await w.pumpAndSettle();
    expect(toc.hitTestable(), findsOneWidget);
    await w.tap(toc);
    await w.pumpAndSettle();
    await w.tap(
      find.descendant(of: find.byType(ListTile), matching: find.text('第二章')),
    );
    await w.pumpAndSettle();
    expect(w.getTopLeft(find.text('第二章')).dy, inInclusiveRange(0, 50));
  });

  test('only non-credentialed HTTPS links can leave the reader', () {
    expect(sourceLink('https://example.org/a?b=c#d')?.host, 'example.org');
    for (final value in [
      'javascript:bad()',
      'file:///demo',
      'https://',
      'https://@',
      'http://example.org',
      'https://a@b.dev/',
      'https://bad host/',
      'https://host:88888',
      'data:text/plain,hello',
      'https:\\\\example.org',
    ]) {
      expect(sourceLink(value), isNull, reason: value);
    }
  });

  testWidgets('source link previews the destination and permits cancel', (
    w,
  ) async {
    final root = Node.tree(parseMessage(('[出处](https://example.org/a)', true)));
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MarkdownView(root: root)),
      ),
    );
    expect(find.byType(AlertDialog), findsNothing);
    await w.tap(find.text('出处'));
    await w.pumpAndSettle();
    expect(find.text('https://example.org/a'), findsOneWidget);
    await w.tap(find.text('取消'));
    await w.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('quote the actual selection using the platform toolbar', (
    w,
  ) async {
    String? selection;
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MarkdownView(
              root: null,
              fallback: 'Luma',
              onQuote: (v) => selection = v,
            ),
          ),
        ),
      ),
    );
    await w.longPress(find.text('Luma'));
    await w.pumpAndSettle();
    await w.tap(find.text('引用'));
    await w.pumpAndSettle();
    expect(selection, 'Luma');
  });

  testWidgets('quote a table selection directly from the expanded view', (
    w,
  ) async {
    String? quote;
    final root = Node.tree(parseMessage(('|项目|\n|---|\n|Luma|', true)));
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownView(root: root, onQuote: (v) => quote = v),
        ),
      ),
    );
    await w.tap(find.byTooltip('全屏查看表格'));
    await w.pumpAndSettle();
    await w.longPress(find.text('Luma'));
    await w.pumpAndSettle();
    expect(find.text('引用'), findsOneWidget);
    await w.tap(find.text('引用'));
    await w.pumpAndSettle();
    expect(quote, 'Luma');
    expect(find.byTooltip('全屏查看表格'), findsOneWidget);
  });

  for (final (size, dark, scale) in [
    (const Size(320, 700), false, 1.0),
    (const Size(812, 375), true, 1.8),
  ]) {
    testWidgets('code wrap, full-screen table, math and TSV $size', (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = size;
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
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
      final root = Node.tree(
        parseMessage((
          r'''公式 $\frac{a}{b}$。

|项目|数量|备注|
|---|---|---|
|苹果|3|**洗净**|

```javascript
const word = "a long, single line of code that would not fit on the mobile screen";
```''',
          true,
        )),
      );
      await w.pumpWidget(
        MaterialApp(
          theme: design(dark: dark),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: SingleChildScrollView(child: MarkdownView(root: root)),
            ),
          ),
        ),
      );
      expect(find.byType(Math), findsOneWidget);
      Future<void> tap(String tooltip) async {
        final button = find.byTooltip(tooltip);
        await w.ensureVisible(button);
        await w.pumpAndSettle();
        await w.tap(button);
        await w.pumpAndSettle();
      }

      await tap('全屏查看表格');
      await tap('复制为 TSV');
      expect(copied, '项目\t数量\t备注\n苹果\t3\t洗净');
      await w.pageBack();
      await w.pumpAndSettle();
      await tap('全屏查看代码');
      await tap('自动换行');
      expect(find.byTooltip('取消自动换行'), findsOneWidget);
      await tap('复制代码');
      expect(copied, root.descendants('block').single.plainText);
      expect(w.takeException(), isNull);
    });
  }

  testWidgets('immersive reader jumps to a chapter and changes spacing', (
    w,
  ) async {
    double? lineHeight;
    final content = '# 第一章\n\n${'段落\n\n' * 38}## 第二章\n\n${'结尾\n\n' * 42}';
    await w.pumpWidget(
      MaterialApp(
        home: Reply(
          content,
          fullscreen: true,
          onLineHeight: (v) => lineHeight = v,
        ),
      ),
    );
    for (var i = 0; i < 40 && find.byTooltip('章节目录').evaluate().isEmpty; i++) {
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await w.pump(const Duration(milliseconds: 20));
    }
    final chapter = find.text('第二章');
    expect(w.getTopLeft(chapter).dy, greaterThan(600));
    await w.tap(find.byTooltip('章节目录'));
    await w.pumpAndSettle();
    await w.tap(find.descendant(of: find.byType(ListTile), matching: chapter));
    await w.pumpAndSettle();
    expect(w.getTopLeft(chapter).dy, inInclusiveRange(56, 120));
    await w.tap(find.byTooltip('行距'));
    await w.pumpAndSettle();
    await w.tap(find.text('1.85'));
    await w.pumpAndSettle();
    expect(lineHeight, 1.85);
    expect(w.getTopLeft(chapter).dy, inInclusiveRange(56, 120));
  });
  testWidgets('long destinations remain fully inspectable and cancellable', (
    w,
  ) async {
    w.view.devicePixelRatio = 1;
    w.view.physicalSize = const Size(320, 580);
    addTearDown(w.view.resetPhysicalSize);
    addTearDown(w.view.resetDevicePixelRatio);
    final href = 'https://example.org/${'ab' * 250}';
    final root = Node.tree(parseMessage(('[出处]($href)', true)));
    await w.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MarkdownView(root: root)),
      ),
    );
    await w.tap(find.text('出处'));
    await w.pumpAndSettle();
    expect(w.takeException(), isNull);
    await w.tap(find.text('取消'));
    await w.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
