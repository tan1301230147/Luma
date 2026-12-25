import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

void main() {
  test('导出真实 Rollout 结构的合成对话，关联工具续调与用量', () async {
    final root = await Directory.systemTemp.createTemp('luma-viewer-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final store = TraceStore(vault);
    const g = Gateway(
      key: 'viewer-synthetic-key',
      url: 'https://example.invalid',
      model: 'gpt-5',
      responses: true,
    );
    const question = '查询合成样例的日期';
    const answer = '合成样例日期为十二月二十一日。';
    const summary = '检查日期字段';
    const call = 'call_synthetic_date';
    final turn = Turn(question, g.model);
    final thread = Thread(g.url)..turns.add(turn);
    final history = ConversationStore(vault);
    await history.save([thread]);
    final run = store.forThread(thread)!;
    final rows = <RecordRow>[];
    for (var step = 0; step < 2; step++) {
      final meter = Meter(
        g,
        false,
        sessionId: thread.id,
        turnId: turn.id,
        attemptId: turn.current.id,
      );
      final trace = run.begin(meter, step)!;
      await store.flush();
      trace.sent(
        utf8.encode(
          jsonEncode({
            'input': [
              {'role': 'user', 'content': question},
              if (step == 1)
                {
                  'type': 'function_call_output',
                  'call_id': call,
                  'output': '2026-12-21',
                },
            ],
          }),
        ),
      );
      final delta = step == 0
          ? {
              'type': 'response.reasoning_summary_text.delta',
              'item_id': 'r1',
              'summary_index': 0,
              'output_index': 0,
              'delta': summary,
            }
          : {'type': 'response.output_text.delta', 'delta': answer};
      trace.receive(utf8.encode('data: ${jsonEncode(delta)}\n\n'));
      trace.end();
      meter.raw({
        'input_tokens': 100 * (step + 1),
        'output_tokens': 30 * (step + 1),
      });
      final row = meter.finish('成功');
      rows.add(row);
      await vault.putRow(row.data);
      if (step == 1) turn.answer = answer;
      trace.finish(row.data);
      if (step == 0) {
        trace.planTools([(call, 'lookup_date', '{"item":"sample"}')]);
        trace.toolStarted(0, 'local');
        trace.toolCompleted(0, '2026-12-21');
      }
      await store.flush();
    }
    turn.finish();
    await history.save([thread]);
    run.endTurn();
    await store.flush();
    final restored = (await ConversationStore(FileVault(root)).load()).single;
    final pack = await store.preview(restored, rows);
    expect(pack.requests, 2);
    expect(pack.incomplete, 0);
    expect(pack.missing, 0);
    expect(pack.writeFailed, isFalse);
    final name = pack.files.keys.single;
    final text = pack.files.values.single;
    expect(text, isNot(contains(g.key)));
    final events = const LineSplitter().convert(text).map(jsonDecode).toList();
    final payloads = events.map((e) => e['payload']);
    expect(
      payloads.singleWhere((p) => p['type'] == 'task_started')['turn_id'],
      turn.id,
    );
    expect(
      payloads.singleWhere((p) => p['type'] == 'task_complete')['turn_id'],
      turn.id,
    );
    expect(payloads.last['type'], 'task_complete');
    expect(
      payloads.singleWhere((p) => p['type'] == 'user_message')['message'],
      question,
    );
    final messages = payloads.where((p) => p['type'] == 'message');
    expect(
      payloads
          .singleWhere((p) => p['type'] == 'reasoning')['summary']
          .single['text'],
      summary,
    );
    expect(messages.map((p) => p['content'].single['text']), [
      question,
      answer,
    ]);
    final invocation = payloads.singleWhere(
      (p) => p['type'] == 'function_call',
    );
    final result = payloads.singleWhere(
      (p) => p['type'] == 'function_call_output',
    );
    expect(invocation['call_id'], call);
    expect(result['call_id'], call);
    expect(result['output'], '2026-12-21');
    expect(
      payloads
          .where((p) => p['type'] == 'token_count')
          .last['info']['total_token_usage']['total_tokens'],
      390,
    );
    final fixture = Platform.environment['LUMA_VIEWER_FIXTURE'];
    if (fixture != null) {
      await File('$fixture/$name').writeAsString(text);
    }
  });
}
