import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

List<String> messages(TracePreview pack) => [
  for (final line
      in const LineSplitter().convert(pack.files.values.single).map(jsonDecode))
    if (line['payload']['type'] == 'message')
      line['payload']['content'][0]['text'] as String,
];

void main() {
  const g = Gateway();
  late FileVault vault;
  late TraceStore store;
  late Thread thread;
  late Ledger ledger;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('luma-history-');
    addTearDown(() => root.delete(recursive: true));
    vault = FileVault(root);
    store = TraceStore(vault);
    thread = Thread(g.url);
    ledger = Ledger(vault)..trackHistory(thread);
    addTearDown(ledger.dispose);
  });

  Future<String> record(
    Turn turn,
    String text, {
    bool stop = false,
    bool saveUsage = true,
  }) async {
    final meter = Meter(
      g,
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    );
    final run = store.forThread(thread)!;
    final trace = run.begin(meter, 0)!;
    trace.sent(utf8.encode('{}'));
    final frame = jsonEncode({
      'type': 'response.output_text.delta',
      'delta': text,
    });
    trace.receive(utf8.encode('data: $frame\n\n'));
    trace.end();
    meter.raw({'input_tokens': 10, 'output_tokens': 4});
    final row = meter.finish(stop ? '已停止' : '成功');
    trace.finish(row.data);
    if (saveUsage) await ledger.add(row);
    run.endTurn(stopped: stop);
    await store.flush();
    turn.current.appendText(text);
    turn.finish(stopped: stop);
    return meter.id;
  }

  test('正式会话只写一份问答，单笔可取原文，清除诊断不破坏会话', () async {
    final history = ConversationStore(vault);
    final turn = Turn('唯一问题', g.model, status: AnswerStatus.streaming);
    thread.turns.add(turn);
    thread.draft = '私人草稿';
    await history.save([thread]);
    final meter = Meter(
      g,
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    );
    final run = store.forThread(thread)!;
    final trace = run.begin(meter, 0)!;
    trace.sent(utf8.encode('{}'));
    final frame = jsonEncode({
      'type': 'response.output_text.delta',
      'delta': '唯一回答',
    });
    trace.receive(utf8.encode('data: $frame\n\n'));
    turn.current.appendText('唯一回答');
    trace.end();
    meter.raw({'input_tokens': 10, 'output_tokens': 4});
    final row = meter.finish('成功');
    trace.finish(row.data);
    await ledger.add(row);
    run.endTurn();
    turn.finish();
    await history.save([thread]);
    await store.flush();
    final events = await vault.log.read(thread.id);
    expect(
      events
          .where((e) => e['payload']['type'] == 'message')
          .map((e) => e['payload']['content'][0]['text']),
      ['唯一问题', '唯一回答'],
    );
    final preview = await store.preview(
      thread,
      ledger.rows,
      requestId: meter.id,
    );
    expect(messages(preview), ['唯一问题', '唯一回答']);
    expect(preview.files.values.single, isNot(contains('私人草稿')));
    final whole = await store.preview(thread, ledger.rows);
    expect(messages(whole), ['唯一问题', '唯一回答']);
    expect(whole.files.values.single, isNot(contains('私人草稿')));
    await store.clear(thread.id);
    expect(await store.read(thread.id), isEmpty);
    expect(await vault.loadRows(), isEmpty);
    final reopened = (await ConversationStore(
      FileVault(vault.root),
    ).load()).single;
    expect(reopened.turns.single.answer, '唯一回答');
    expect(reopened.draft, '私人草稿');
  });

  test('混合采集的会话按原轮次补齐', () async {
    final a = Turn('Q1', g.model)..answer = 'A1';
    final b = Turn('Q2', g.model);
    final c = Turn('Q3', g.model)..answer = 'A3';
    thread.turns.addAll([a, b, c]);
    await record(b, 'A2');
    expect(messages(await store.preview(thread, ledger.rows)), [
      'Q1',
      'A1',
      'Q2',
      'A2',
      'Q3',
      'A3',
    ]);
  });

  test('旧回答多次续写补齐前文，单笔仍只含实际采集内容', () async {
    final t = Turn('Q', g.model)
      ..answer = '旧文'
      ..finish(stopped: true);
    thread.turns.add(t);
    t.beginContinuation();
    final first = await record(t, '续一', stop: true);
    t.beginContinuation();
    await record(t, '续二');
    expect(
      messages(await store.preview(thread, ledger.rows, requestId: first)),
      ['Q', '续一'],
    );
    final preview = await store.preview(thread, ledger.rows);
    expect(preview.missingUsage, 1);
    final all = messages(preview);
    expect(all, ['Q', '旧文', '续一', '续二']);
    expect(all.skip(1).join(), t.answer);
    t.undoContinuation();
    expect(messages(await store.preview(thread, ledger.rows)), [
      'Q',
      '旧文',
      '续一',
    ]);
  });

  test('请求详情已落盘但用量未写入，不能被内存账单或其他轮次掩盖', () async {
    final first = Turn('Q1', g.model);
    final second = Turn('Q2', g.model);
    thread.turns.addAll([first, second]);
    final id = await record(first, 'A1', saveUsage: false);
    final complete = await record(second, 'A2');
    final partial = await store.preview(thread, ledger.rows);
    expect(partial.missing, 0);
    expect(partial.missingUsage, 1);
    expect(
      (await store.preview(
        thread,
        ledger.rows,
        requestId: complete,
      )).missingUsage,
      0,
    );
    final memory = RecordRow({
      'id': id,
      'sessionId': thread.id,
      'turnId': first.id,
      'state': '成功',
    });
    expect(
      (await store.preview(thread, [memory], requestId: id)).missingUsage,
      1,
    );
    final child = thread.branchFrom(1);
    final inherited = await store.preview(child, ledger.rows);
    expect(inherited.missingUsage, 0);
    expect(inherited.missing, 0);
  });

  test('关闭详细采集时有用量就只提示缺详情，清除后关联按请求去重', () async {
    final turn = Turn('Q', g.model)..answer = 'A';
    thread.turns.add(turn);
    thread.debugLogging = false;
    final meter = Meter(
      g,
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    )..raw({'input_tokens': 0, 'output_tokens': 0});
    await ledger.add(meter.finish('成功'));
    final pack = await store.preview(thread, ledger.rows);
    expect(pack.missing, 1);
    expect(pack.missingUsage, 0);
    await ledger.clearSession(thread.id, () => store.clear(thread.id));
    final cleared = await store.preview(thread, ledger.rows);
    expect(cleared.missingUsage, 1);
    expect(cleared.missing, 1);
    expect(messages(cleared), ['Q', 'A']);
  });

  test('仅有预留记录不能算已保存用量，撤回后不再提示', () async {
    final t = Turn('待发送', g.model);
    thread.turns.add(t);
    final m = Meter(
      g,
      false,
      sessionId: thread.id,
      turnId: t.id,
      attemptId: t.current.id,
    );
    await ledger.add(m.finish('进行中'));
    final pending = await store.preview(thread, ledger.rows);
    expect(pending.missingUsage, 1);
    await ledger.discardUnsent(m.id);
    final cancelled = await store.preview(thread, ledger.rows);
    expect(cancelled.missingUsage, 0);
    expect(cancelled.missing, 0);
  });

  test('续写未写入用量且已撤销时，普通历史保留原文，单笔仍可核对', () async {
    final t = Turn('问题', g.model)
      ..answer = '前文'
      ..finish(stopped: true);
    thread.turns.add(t);
    t.beginContinuation();
    final id = await record(t, '撤销内容', saveUsage: false);
    t.undoContinuation();
    expect(messages(await store.preview(thread, [])), ['问题', '前文']);
    expect(messages(await store.preview(thread, [], requestId: id)), [
      '问题',
      '撤销内容',
    ]);
  });
}
