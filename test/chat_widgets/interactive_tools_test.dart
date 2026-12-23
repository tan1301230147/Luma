import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/services/agent/interactive_tools.dart';
import 'package:luma_agent/features/chat/widgets/question_panel.dart';
import 'package:luma_agent/features/chat/widgets/tool_activity_card.dart';
import 'package:luma_agent/features/chat/widgets/result_card.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import 'package:luma_agent/data.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  Widget frame(Widget body, {bool dark = false}) => TestPage(
    dark: dark,
    home: Scaffold(body: SizedBox(width: 320, height: 460, child: body)),
  );
  testWidgets('窄屏多题、推荐不默认选中、自由输入、多选及跳过', (w) async {
    w.useAccessibility(scale: 1.3);
    final prompt = UserPrompt([
      const Question('格式', ['表格', '清单'], false, true),
      const Question('重点', ['预算', '距离'], true, false),
    ], 'example.invalid');
    await w.pumpWidget(frame(QuestionPanel(prompt, onStop: () {}), dark: true));
    expect(find.text('推荐'), findsOneWidget);
    expect(w.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await w.tap(find.text('表格'));
    await w.pump();
    await w.enterText(find.byType(TextFormField).first, '手写格式');
    await w.pump();
    expect(prompt.choices.first, isEmpty);
    for (final label in ['预算', '距离', '提交回答']) {
      await w.ensureVisible(find.text(label));
      await w.pumpAndSettle();
      await w.tap(find.text(label));
      await w.pump();
    }
    expect(prompt.ready, isTrue);
    final answers = jsonDecode(await prompt.response)['answers'];
    expect(answers[0]['text'], '手写格式');
    expect(answers[1]['selected'], ['预算', '距离']);
    final skipped = UserPrompt(prompt.questions, 'example.invalid');
    await w.pumpWidget(
      frame(QuestionPanel(skipped, key: ObjectKey(skipped), onStop: () {})),
    );
    await w.ensureVisible(find.text('跳过'));
    await w.pumpAndSettle();
    await w.tap(find.text('跳过'));
    expect(await skipped.response, '{"skipped":true}');
  });
  testWidgets('结果卡片在窄屏可排序、显示全零图表和时间线', (w) async {
    w.useAccessibility(scale: 1.3);
    for (final kind in ['table', 'chart', 'timeline']) {
      final data = ResultData.parse({
        'title': '行程',
        'kind': kind,
        'columns': ['项目', '费用'],
        'rows': [
          ['车票', kind == 'chart' ? '0' : '100'],
          ['门票', kind == 'chart' ? '0' : '20'],
        ],
      })!;
      await w.pumpWidget(
        frame(
          SingleChildScrollView(child: ResultCard(data, key: ValueKey(kind))),
        ),
      );
      expect(find.text('车票'), findsOneWidget);
      if (kind == 'table') {
        await w.tap(find.text('费用'));
        await w.pumpAndSettle();
        expect(
          w.getTopLeft(find.text('车票')).dy,
          greaterThan(w.getTopLeft(find.text('门票')).dy),
        );
      }
      if (kind == 'chart') {
        expect(
          w
              .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator).first,
              )
              .value,
          0,
        );
      }
      expect(w.takeException(), isNull);
    }
  });
  testWidgets('清单勾选在回答中保存，工具状态展示耗时和待回答', (w) async {
    w.useAccessibility(scale: 1.3);
    final turn = Turn('行程', 'demo')..answer = '好了';
    turn.tools.addAll([
      {
        'type': 'ask_user',
        'id': 'a',
        'status': 'completed',
        'label': '已提交回答',
        'durationMs': 1250,
      },
      {
        'type': 'show_result',
        'id': 'b',
        'status': 'completed',
        'card': {
          'kind': 'checklist',
          'title': '行程',
          'rows': [
            ['订票'],
            ['订房'],
          ],
        },
      },
    ]);
    var saved = 0;
    await w.pumpWidget(
      frame(
        SingleChildScrollView(
          child: Exchange(turn, false, null, onChanged: () => saved++),
        ),
      ),
    );
    expect(find.textContaining('秒'), findsOneWidget);
    await w.ensureVisible(find.text('订房'));
    await w.tap(find.text('订房'));
    await w.pump();
    expect(saved, 1);
    expect(
      Turn.from(jsonDecode(jsonEncode(turn.toJson()))).tools.last['checked'],
      [1],
    );
    await w.pumpWidget(
      frame(
        const ToolActivityCard({
          'type': 'ask_user',
          'status': 'running',
        }, waiting: true),
      ),
    );
    expect(find.text('待回答'), findsOneWidget);
  });
}
