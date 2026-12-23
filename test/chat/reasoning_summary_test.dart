import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;

import '../support/fixtures.dart' show Memory;

const _gateway = Gateway(url: 'https://summary.invalid/v1');
const _timeout = Duration(seconds: 5);

class _Api extends ModelApi {
  final Future<void> Function(ModelStep) respond;
  final cancelled = Completer<void>();
  _Api(this.respond, super.gateway, super.history, super.test);

  @override
  Future<void> send(ModelStep step) =>
      Future.any([respond(step), cancelled.future]).timeout(_timeout);

  @override
  void stop() {
    stopped = true;
    if (!cancelled.isCompleted) cancelled.complete();
  }

  @override
  Future<void> close() async {}

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) {
    input.add({'role': 'tool', 'content': results.single});
  }
}

Json _delta(String text, int sequence, {int index = 0}) => {
  'type': 'response.reasoning_summary_text.delta',
  'item_id': 'rs_1',
  'output_index': 0,
  'summary_index': index,
  'sequence_number': sequence,
  'delta': text,
};

Json _item(String text) => {
  'type': 'reasoning',
  'id': 'rs_1',
  'encrypted_content': 'private-encrypted',
  'content': [
    {'type': 'reasoning_text', 'text': 'private-reasoning'},
  ],
  'summary': [
    {'type': 'summary_text', 'text': text},
    {'type': 'reasoning_text', 'text': 'private-content'},
  ],
};

Json _completed([List<Json> items = const []]) => {
  'type': 'response.completed',
  'response': {'output': items},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Future<void> Function(ModelStep) respond;
  late ChatController chat;
  late Memory storage;
  late List<_Api> requests;

  setUp(() async {
    storage = Memory();
    await storage.save('gateway', Book([_gateway]).toJson());
    requests = [];
    final container = ProviderContainer(
      overrides: [
        vaultProvider.overrideWithValue(storage),
        createAgentProvider.overrideWithValue(
          (ledger) => Agent.withApi((g, history, test) {
            final api = _Api(respond, g, history, test);
            requests.add(api);
            return api;
          }, ledger),
        ),
      ],
    );
    addTearDown(container.dispose);
    final ready = Completer<ChatPhase>();
    container.listen(chatProvider, (_, next) {
      if (next.phase != ChatPhase.loading && !ready.isCompleted) {
        ready.complete(next.phase);
      }
    }, fireImmediately: true);
    expect(await ready.future.timeout(_timeout), ChatPhase.ready);
    chat = container.read(chatProvider.notifier);
  });

  Future<void> submit(String text) => chat
      .submit(
        text: text,
        approve: (_) async => false,
        confirmTransfer: (_) async => true,
        onSubmitted: () {},
      )
      .timeout(_timeout);

  test('增量与末帧合并，版本存档仅含公开摘要，后续请求仅传正文', () async {
    late String id;
    respond = (step) async {
      id = step.meter.id;
      step.stream.observe(_delta('公开', 1));
      step.emit('正文');
      step.stream.observe(_completed([_item('公开摘要')]));
    };
    await submit('第一问');
    final turn = chat.current!.turns.single;
    expect(turn.answer, '正文');
    expect(turn.current.toJson()['reasoningSummaries'], {id: '公开摘要'});
    expect(jsonEncode(storage.values), isNot(contains('private-')));
    expect(jsonEncode(storage.values), contains('公开摘要'));
    respond = (step) async {
      step.emit('继续回答');
      step.stream.observe(_completed());
    };
    await submit('第二问');
    expect(jsonEncode(requests.last.input), contains('正文'));
    expect(jsonEncode(requests.last.input), isNot(contains('公开摘要')));
    expect(chat.current!.turns.last.current.reasoningSummaries, isEmpty);
  });

  test('切走后摘要仍归原会话，停止后保留已收文本并忽略迟到事件', () async {
    final started = Completer<ModelStep>();
    final release = Completer<void>();
    respond = (step) {
      started.complete(step);
      return release.future;
    };
    final first = submit('甲');
    final step = await started.future.timeout(_timeout);
    final a = chat.current!;
    step.stream.observe(_delta('甲', 1));
    expect(a.turns.single.current.reasoningSummaries.values, ['甲']);
    chat.newChat();
    respond = (other) async {
      step.stream.observe(_delta('摘要', 2));
      other.emit('乙回答');
      other.stream.observe(_completed([_item('乙摘要')]));
    };
    await submit('乙');
    final b = chat.current!;
    chat.open(a);
    chat.stop();
    step.stream.observe(_delta('迟到', 3));
    release.complete();
    await first;
    expect(a.turns.single.current.reasoningSummaries.values, ['甲摘要']);
    expect(a.turns.single.status, AnswerStatus.stopped);
    expect(a.turns.single.answer, isEmpty);
    expect(b.turns.single.current.reasoningSummaries.values, ['乙摘要']);
    expect(b.turns.single.answer, '乙回答');
    expect(requests, hasLength(2));
  });

  test('工具续调复用相同条目编号时，按本机请求流水保存各段摘要', () async {
    final ids = <String>[];
    respond = (step) async {
      ids.add(step.meter.id);
      if (ids.length == 1) {
        step.stream.observe(_delta('工具前', 1));
        step.calls.add(ToolCall('time-1', 'local_time', '{}'));
      } else {
        step.stream.observe(_delta('工具后', 1));
        step.emit('已获取时间');
      }
      step.stream.observe(_completed());
    };
    await submit('现在几点');
    final turn = chat.current!.turns.single;
    expect(turn.answer, '已获取时间');
    expect(ids, hasLength(2));
    expect(turn.current.reasoningSummaries, {
      ids.first: '工具前',
      ids.last: '工具后',
    });
    expect(jsonEncode(requests.single.input), isNot(contains('工具前')));
  });

  test('仅摘要无正文时，仍按空回答处理', () async {
    respond = (step) async => step.stream.observe(_completed([_item('公开摘要')]));
    await submit('无正文');
    final turn = chat.current!.turns.single;
    expect(turn.status, AnswerStatus.failed);
    expect(turn.current.reasoningSummaries.values, ['公开摘要']);
    expect(turn.answer, isEmpty);
  });
}
