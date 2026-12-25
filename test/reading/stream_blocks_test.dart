import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';
import '../support/test_page.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  for (final source in [
    '- [旧行](https://example.org/a)\n- 新',
    '> [旧行](https://example.org/a)\n>\n> 新',
    '|标题|\n|---|\n|[旧行](https://example.org/a)|\n|新',
  ]) {
    testWidgets('流式追加复用容器内的稳定行，链接与主题仍可更新 ${source[0]}', (w) async {
      Future<void> show(String text, {bool dark = false}) => w.pumpWidget(
        TestPage(
          dark: dark,
          home: Scaffold(
            body: MarkdownView(
              root: Node.tree(parseMessage((text, false))),
              streaming: true,
            ),
          ),
        ),
      );
      final old = find.text('旧行');
      // List items stretch to the column width. Hit the linked glyphs.
      Future<void> tapLink() =>
          w.tapAt(w.getTopLeft(old) + const Offset(8, 12));
      await show(source);
      final row = w.widget<Text>(old);
      await show('$source行');
      expect(w.widget<Text>(old), same(row));
      expect(find.text('新行'), findsOneWidget);
      await tapLink();
      await w.pumpAndSettle();
      expect(find.text('https://example.org/a'), findsOneWidget);
      await w.tap(find.text('取消'));
      await w.pumpAndSettle();
      await show(source.replaceAll('/a', '/b'), dark: true);
      await w.pumpAndSettle();
      expect(Theme.of(w.element(old)).brightness, Brightness.dark);
      await tapLink();
      await w.pumpAndSettle();
      expect(find.text('https://example.org/b'), findsOneWidget);
    });
  }
  testWidgets('流式末尾追加时复用原表格和代码，更新单元格、代码或完成排版时重新渲染', (w) async {
    Future<void> render(
      String suffix, {
      String cell = '甲',
      String code = 'print(1)',
      bool stream = true,
    }) async {
      final text = '|项目|\n|---|\n|$cell|\n\n```dart\n$code\n```\n\n$suffix';
      await w.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MarkdownView(
              root: Node.tree(parseMessage((text, !stream))),
              streaming: stream,
            ),
          ),
        ),
      );
    }

    MarkdownView table() =>
        w.widget<MarkdownView>(find.byType(MarkdownView).last);
    Text source() => w.widget<Text>(find.textContaining('print('));
    await render('附');
    final originalTable = table(), originalCode = source();
    await render('附注');
    expect(table(), same(originalTable));
    expect(source(), same(originalCode));
    expect(find.text('附注'), findsOneWidget);
    await render('附注', cell: '**甲**', code: 'print(2)');
    expect(table(), isNot(same(originalTable)));
    expect(table().root!.descendants('strong'), isNotEmpty);
    expect(find.textContaining('print(2)'), findsOneWidget);
    final changed = table();
    await render('附注', cell: '**甲**', code: 'print(2)', stream: false);
    expect(table(), isNot(same(changed)));
    expect(find.textContaining('print(2)'), findsOneWidget);
  });
}
