import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/shared/markdown/document.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  testWidgets('段落变成标题或表格、恢复流式时已读文字保持不透明', (w) async {
    Future<void> show(String source, {bool stream = true}) => w.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownView(
              root: Node.tree(parseMessage((source, !stream))),
              animate: stream,
              streaming: stream,
            ),
          ),
        ),
      ),
    );
    void opaque(String text) {
      final span = w
          .widget<RichText>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is RichText && widget.text.toPlainText() == text,
            ),
          )
          .text;
      span.visitChildren((part) {
        if (part is TextSpan && part.text != null) {
          expect(part.style?.color?.a ?? 1, 1, reason: text);
        }
        return true;
      });
    }

    await show('开头\n\n已有');
    await w.pumpAndSettle();
    await show('开头\n\n已有\n---');
    opaque('已有');
    await show('开头\n\n已有\n---\n\n项目|金额');
    await w.pumpAndSettle();
    const source = '开头\n\n已有\n---\n\n项目|金额\n---|---';
    await show(source);
    opaque('项目');
    opaque('金额');
    await show(source, stream: false);
    await w.pumpAndSettle();
    await show(source);
    opaque('开头');
    opaque('已有');
    opaque('金额');
    await w.pumpAndSettle();
    const marked = '$source\n\n**行内重点**\n\n```rust\nfn main() {}\n';
    await show(marked);
    await w.pumpAndSettle();
    await show('$marked```');
    opaque('行内重点');
    opaque('fn main() {}\n');
    await show('$marked```', stream: false);
    opaque('开头');
    opaque('行内重点');
    opaque('fn main() {}\n');
    await w.pumpAndSettle();
    final rows = List.generate(62, (i) => '|条目$i|').join('\n');
    final table = '|标题|\n|---|\n$rows';
    await show('|标题|\n|---|');
    await w.pumpAndSettle();
    await show(table);
    await w.pumpAndSettle();
    await show('$table\n|新增|');
    await w.pump();
    opaque('条目12');
    await w.pumpAndSettle();
  });
  testWidgets(
    'Streaming preserves prior glyphs, gradients new text and respects reduced motion',
    (t) async {
      Future<void> render(String text, {bool reduced = false}) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Scaffold(
                body: MarkdownView(
                  animate: true,
                  root: Node.tree([
                    ['+', 'paragraph'],
                    ['text', text],
                    ['-'],
                  ]),
                ),
              ),
            ),
          ),
        );
      }

      List<double> opacity(String expected) {
        final span = t
            .widget<RichText>(
              find
                  .descendant(
                    of: find.byType(MarkdownView),
                    matching: find.byType(RichText),
                  )
                  .first,
            )
            .text;
        expect(span.toPlainText(), expected);
        final result = <double>[];
        span.visitChildren((child) {
          if (child is TextSpan && child.text != null) {
            result.addAll(
              List.filled(child.text!.length, child.style?.color?.a ?? 1),
            );
          }
          return true;
        });
        return result;
      }

      await render('已读');
      await t.pumpAndSettle();
      await render('已读新的文字');
      await t.pump(const Duration(milliseconds: 85));
      final alpha = opacity('已读新的文字');
      expect(alpha.take(2), [1, 1]);
      expect(alpha[2], inExclusiveRange(0, 1));
      expect(alpha.last, lessThan(alpha[2]));
      await render('已读新的文字👩🏽‍💻中文继续滚动阅读内容');
      expect(
        opacity('已读新的文字👩🏽‍💻中文继续滚动阅读内容')[2],
        greaterThanOrEqualTo(alpha[2]),
      );
      await t.pumpAndSettle();
      expect(opacity('已读新的文字👩🏽‍💻中文继续滚动阅读内容'), everyElement(1.0));
      await render('无动画', reduced: true);
      expect(opacity('无动画'), [1, 1, 1]);
    },
  );
}
