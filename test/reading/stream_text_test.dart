import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/shared/markdown/document.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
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
