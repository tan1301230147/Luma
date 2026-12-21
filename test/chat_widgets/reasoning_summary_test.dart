import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import 'package:luma_agent/features/reading/follow_chat.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('公开摘要随回答版本保存，展开收起时与正文分开', (w) async {
    final turn = Turn('问题', '模型')..answer = '正文';
    turn.versions[0] = AnswerVersion.from({
      ...turn.current.toJson(),
      'reasoningSummaries': {'1': '先核实条件'},
    });
    await w.pumpWidget(
      MaterialApp(
        theme: design(),
        home: Scaffold(body: Exchange(turn, false, null)),
      ),
    );
    expect(find.text('思考摘要'), findsOneWidget);
    expect(find.text('先核实条件'), findsNothing);
    await w.tap(find.text('思考摘要'));
    await w.pump();
    expect(find.text('先核实条件'), findsOneWidget);
    expect(turn.answer, '正文');
    await w.tap(find.text('思考摘要'));
    await w.pump();
    expect(find.text('先核实条件'), findsNothing);
  });

  testWidgets('无摘要不占位，生成中实时更新，切换版本隔离折叠状态', (w) async {
    final turn = Turn('问题', '模型', status: AnswerStatus.streaming);
    Future<void> frame() => w.pumpWidget(
      MaterialApp(
        theme: design(dark: true),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(1.7),
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: ListView(
                children: [
                  Exchange(turn, turn.status == AnswerStatus.streaming, null),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await frame();
    expect(find.text('思考摘要'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    turn.current.reasoningSummaries['1'] = '公开';
    await frame();
    expect(find.text('公开'), findsOneWidget);
    expect(
      w.getSize(find.widgetWithText(TextButton, '思考摘要')).height,
      greaterThanOrEqualTo(48),
    );
    turn.current.reasoningSummaries['1'] = '公开摘要';
    await frame();
    expect(find.text('公开摘要'), findsOneWidget);
    turn.answer = '正文';
    turn.finish();
    await frame();
    expect(find.text('公开摘要'), findsOneWidget);
    await w.tap(find.text('思考摘要'));
    await w.pump();
    expect(find.text('公开摘要'), findsNothing);
    turn.regenerate('新模型', endpoint: '');
    turn.current.reasoningSummaries['2'] = '新摘要';
    await frame();
    expect(find.text('新摘要'), findsOneWidget);
    expect(find.text('公开摘要'), findsNothing);
    expect(w.takeException(), isNull);
  });

  testWidgets('上翻后新增摘要与完成均不追底', (w) async {
    final turn = Turn('问题', '模型', status: AnswerStatus.streaming);
    late ScrollController scroll;
    Future<void> frame() async {
      await w.pumpWidget(
        MaterialApp(
          theme: design(),
          home: Scaffold(
            body: FollowChat((s) {
              scroll = s;
              return ListView(
                controller: s,
                children: [
                  Exchange(turn, turn.status == AnswerStatus.streaming, null),
                ],
              );
            }),
          ),
        ),
      );
      await w.pump();
      await w.pump();
    }

    turn.current.reasoningSummaries['1'] = '摘要段落\n' * 55;
    await frame();
    await w.drag(find.byType(ListView), const Offset(0, 140));
    await w.pump(const Duration(seconds: 1));
    await w.pump();
    final held = scroll.offset;
    expect(scroll.position.extentAfter, greaterThan(1));
    turn.current.reasoningSummaries['1'] = '摘要段落\n' * 65;
    await frame();
    expect(scroll.offset, held);
    turn.finish(stopped: true);
    await frame();
    expect(scroll.offset, held);
  });
}
