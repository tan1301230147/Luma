import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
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
