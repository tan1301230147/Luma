import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;

import 'session_test.dart' show Memory;

const _a = Gateway(
  label: 'A',
  url: 'https://a.invalid/v1',
  rates: {
    defaultModel: [1, 1, 1],
  },
);
const _b = Gateway(label: 'B', url: 'https://b.invalid/v1');

/// Replace only the model transport. The scheduler, request planning, budget
/// checks, metering, version selection and history serialization run normally.
class _Api extends ModelApi {
  final _Chat chat;
  final cancelled = Completer<void>();
  _Api(this.chat, super.gateway, super.history, super.test);

  @override
  Future<void> send(ModelStep step) async {
    chat.requests.add(this);
    step.emit(chat.answer);
    if (chat.hold case final started?) {
      started.complete();
      await cancelled.future;
      return;
    }
    step.stream.observe({
      'type': chat.fail ? 'response.incomplete' : 'response.completed',
      'response': {
        'usage': {'input_tokens': 12, 'output_tokens': 8, 'cost_usd': .25},
      },
    });
  }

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
  ) => throw StateError('Unexpected tool request');

  List<Object?> get contents => input.map((m) => m['content']).toList();
}

class _DelayedStorage extends Memory {
  final deleting = Completer<void>(), release = Completer<void>();

  @override
  Future<void> save(String key, Object data) async {
    if (key == 'history' &&
        data is List &&
        data.isEmpty &&
        !deleting.isCompleted) {
      deleting.complete();
      await release.future;
    }
    await super.save(key, data);
  }
}

class _Chat {
  final storage = _DelayedStorage();
  final requests = <_Api>[];
  final confirmations = <String>[];
  int submitted = 0;
  String answer = '完整回答';
  bool fail = false;
  Completer<void>? hold;

  late final container = ProviderContainer(
    overrides: [
      vaultProvider.overrideWithValue(storage),
      createAgentProvider.overrideWithValue(
        (ledger) => Agent.withApi(
          (g, history, test) => _Api(this, g, history, test),
          ledger,
        ),
      ),
    ],
  );
  ChatController get controller => container.read(chatProvider.notifier);
  ChatState get state => container.read(chatProvider);
  Thread get thread => state.thread!;
  Ledger get ledger => container.read(ledgerProvider);

  Future<void> start() async {
    await storage.save('gateway', Book([_a, _b]).toJson());
    addTearDown(container.dispose);
    final loaded = Completer<ChatPhase>();
    container.listen(chatProvider, (_, next) {
      if (next.phase != ChatPhase.loading && !loaded.isCompleted) {
        loaded.complete(next.phase);
      }
    }, fireImmediately: true);
    expect(
      await loaded.future.timeout(const Duration(seconds: 5)),
      ChatPhase.ready,
    );
  }

  Future<void> send(
    String text, {
    bool retry = false,
    bool more = false,
    bool allow = true,
    Future<bool>? decision,
    Gateway? target,
  }) => controller.submit(
    text: text,
    retry: retry,
    more: more,
    override: target,
    approve: (_) async => false,
    confirmTransfer: (url) {
      confirmations.add(url);
      return decision ?? Future.value(allow);
    },
    onSubmitted: () => submitted++,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Chat chat;

  setUp(() async {
    chat = _Chat();
    await chat.start();
  });

  test(
    'A to B and back requires consent in both directions, cancellation preserves draft and history',
    () async {
      await chat.send('第一问');
      final c = chat.controller;
      await c.applyBook(Book([_a, _b], 1), preserveThread: true);
      c.updateDraft('第二问');
      await c.save(chat.thread);
      final snapshot = jsonEncode(chat.storage.values['history']);
      await chat.send('第二问', allow: false);
      expect(chat.confirmations, [_b.url]);
      expect(chat.submitted, 1);
      expect(chat.requests, hasLength(1));
      expect(chat.ledger.rows, hasLength(1));
      expect(chat.thread.draft, '第二问');
      expect(chat.thread.turns, hasLength(1));
      expect(jsonEncode(chat.storage.values['history']), snapshot);

      await chat.send('第二问');
      await chat.send('第三问');
      await c.applyBook(Book([_a, _b]), preserveThread: true);
      await chat.send('第四问');
      expect(chat.confirmations, [_b.url, _b.url, _a.url]);
      expect(chat.requests.map((r) => r.gateway.url), [
        _a.url,
        _b.url,
        _b.url,
        _a.url,
      ]);
      expect(chat.requests[1].contents, ['第一问', '完整回答', '第二问']);
      expect(chat.thread.draft, isEmpty);
    },
  );

  test(
    'A pending confirmation cannot send after switching conversations',
    () async {
      await chat.send('历史问题');
      final previous = chat.thread;
      final decision = Completer<bool>();
      final pending = chat.send(
        '历史问题',
        retry: true,
        target: _b,
        decision: decision.future,
      );
      expect(chat.confirmations, [_b.url]);
      chat.controller.newChat();
      chat.controller.updateDraft('另一条草稿');
      decision.complete(true);
      await pending;
      expect(chat.requests, hasLength(1));
      expect(chat.submitted, 1);
      expect(previous.turns.single.versions, hasLength(1));
      expect(chat.controller.current!.draft, '另一条草稿');
      expect(chat.controller.current!.turns, isEmpty);
    },
  );

  test(
    'Partial retry failure preserves the selected answer, draft and per-version charges after reload',
    () async {
      await chat.send('第一次');
      final original = chat.thread.turns.single.current;
      chat.controller.updateDraft('下一轮草稿');
      chat.answer = '未完成片段';
      chat.fail = true;
      await chat.send('下一轮草稿', retry: true, target: _b);
      final turn = chat.thread.turns.single;
      expect(chat.requests.last.contents, ['第一次']);
      expect(chat.confirmations, [_b.url]);
      expect(turn.versions, hasLength(2));
      expect(turn.current.id, original.id);
      expect(turn.answer, '完整回答');
      expect(turn.versions.last.answer, '未完成片段');
      expect(turn.versions.last.status, AnswerStatus.failed);
      expect(turn.versions.last.error, isNotEmpty);
      expect(chat.thread.draft, '下一轮草稿');
      final restored = (await chat.controller.store.load()).single;
      expect(restored.turns.single.current.id, original.id);
      expect(restored.turns.single.versions.last.answer, '未完成片段');
      expect(restored.draft, '下一轮草稿');
      final records = chat.ledger.forSession(restored.id);
      expect(records.map((r) => r.state), ['失败', '成功']);
      expect(records.map((r) => r.turnId).toSet(), {turn.id});
      for (final version in turn.versions) {
        final rows = chat.ledger.forReply(turn.id, attemptId: version.id);
        expect(rows.single.cost, .25);
        expect(rows.single.data['host'], Uri.parse(version.endpoint).host);
      }
      chat.fail = false;
      chat.answer = '下一轮回答';
      await chat.send('下一轮草稿');
      expect(chat.requests.last.contents, ['第一次', '完整回答', '下一轮草稿']);
      expect(chat.confirmations, [_b.url, _a.url]);
    },
  );

  test(
    'Stop releases busy state, rejects duplicate sends and preserves a resumable partial version',
    () async {
      chat.answer = '已收到';
      final started = chat.hold = Completer<void>();
      final pending = chat.send('进行中');
      await started.future.timeout(const Duration(seconds: 3));
      expect(chat.state.busy, isTrue);
      await chat.send('重复提交');
      chat.controller.newChat();
      expect(chat.requests, hasLength(1));
      expect(chat.submitted, 1);
      chat.controller.stop();
      await pending.timeout(const Duration(seconds: 3));
      expect(chat.state.busy, isFalse);
      final turn = chat.thread.turns.single;
      expect(turn.status, AnswerStatus.stopped);
      expect(turn.answer, '已收到');
      expect(chat.ledger.rows.single.state, '已停止');
      expect(
        (await chat.controller.store.load()).single.turns.single.status,
        AnswerStatus.stopped,
      );

      chat.hold = null;
      chat.answer = '后半段';
      await chat.send('', retry: true, more: true);
      expect(chat.requests.last.contents.take(2), ['进行中', '已收到']);
      expect(chat.requests.last.input.last['role'], 'user');
      expect(turn.versions.first.status, AnswerStatus.stopped);
      expect(turn.answer, '已收到后半段');
      expect(turn.status, AnswerStatus.success);
    },
  );

  test(
    'Exhausted per-turn budget blocks the next model call without a duplicate charge',
    () async {
      await chat.ledger.saveBudget(const CostBudget(turn: .25));
      await chat.send('限额问题');
      expect(chat.ledger.rows.single.cost, .25);
      await chat.send('', retry: true);
      expect(chat.requests, hasLength(1));
      expect(chat.ledger.rows, hasLength(1));
      expect(chat.state.busy, isFalse);
      expect(chat.thread.turns.single.answer, '完整回答');
      expect(chat.thread.turns.single.versions.last.error, contains('预算'));
      await chat.send('新一轮');
      expect(chat.requests, hasLength(2));
      expect(chat.ledger.rows, hasLength(2));
    },
  );

  test(
    'Switching drafts and sending temporarily never mixes history or persists temporary text',
    () async {
      final c = chat.controller;
      c.updateDraft('草稿甲');
      final first = c.current!;
      c.newChat();
      c.updateDraft('草稿乙');
      final second = c.current!;
      c.newChat(temporary: true);
      chat.answer = '临时回答';
      await chat.send('临时问题');
      c.open(first);
      expect(chat.thread.draft, '草稿甲');
      chat.answer = '常规回答';
      await chat.send(chat.thread.draft);
      c.open(second);
      expect(chat.thread.draft, '草稿乙');
      expect(chat.requests.last.contents, ['草稿甲']);
      final restored = await c.store.load();
      expect(restored, hasLength(2));
      expect(restored.singleWhere((t) => t.id == second.id).draft, '草稿乙');
      expect(restored.singleWhere((t) => t.id == first.id).draft, isEmpty);
      expect(jsonEncode(chat.storage.values), isNot(contains('临时')));
    },
  );

  test(
    'Local summary respects input cap and ignores failed replies and other drafts',
    () async {
      final c = chat.controller;
      final limited = _a.withOptions(const ModelOptions(inputBudget: 300));
      await c.applyBook(Book([limited, _b]));
      await c.toggleSummary();
      expect(chat.state.compress, isTrue);
      c.updateDraft('另一条草稿');
      c.newChat();
      chat.answer = '早先的回答' * 100;
      await chat.send('早先的问题');
      chat.fail = true;
      chat.answer = '失败片段';
      await chat.send('失败问题');
      chat.fail = false;
      chat.answer = '最终回答';
      await chat.send('新问题');
      final messages = chat.requests.last.input;
      final payload = jsonEncode(messages);
      expect(payload, contains('早先的问题'));
      expect(payload, contains('早先的回答'));
      expect(payload, isNot(contains('失败片段')));
      expect(payload, isNot(contains('失败问题')));
      expect(payload, isNot(contains('另一条草稿')));
      expect(messages.last['content'], endsWith('新问题'));
      expect(
        estimateMessageTokens(messages) +
            estimateTokens(limited.instructions) +
            16,
        lessThanOrEqualTo(300),
      );
      expect(chat.requests, hasLength(3));
    },
  );

  test(
    'Blank send is a no-op and cannot create an empty history item',
    () async {
      await chat.send('   ');
      expect(chat.requests, isEmpty);
      expect(chat.controller.all, isEmpty);
      expect(chat.controller.current, isNull);
      expect(chat.storage.values['history'], isNull);
    },
  );

  test(
    'A draft-only thread publishes its identity before a provider change clears the composer',
    () async {
      final c = chat.controller;
      final transitions = <(String?, String?)>[];
      chat.container.listen(chatProvider, (before, after) {
        if (before?.thread != after.thread) {
          transitions.add((before?.thread?.id, after.thread?.id));
        }
      });
      c.updateDraft('保留在原供应商下');
      final original = c.current!;
      await c.applyBook(Book([_a, _b], 1));
      expect(c.current, isNull);
      expect((await c.store.load()).single.draft, '保留在原供应商下');
      expect(transitions, [(null, original.id), (original.id, null)]);
    },
  );

  test('Stop at submission cancels work before a request is issued', () async {
    final c = chat.controller;
    await c.submit(
      text: '尚未发出',
      confirmTransfer: (_) async => true,
      approve: (_) async => false,
      onSubmitted: c.stop,
    );
    expect(chat.state.busy, isFalse);
    expect(chat.requests, isEmpty);
    expect(chat.ledger.rows, isEmpty);
    expect(chat.thread.turns.single.status, AnswerStatus.stopped);
    expect(
      (await c.store.load()).single.turns.single.status,
      AnswerStatus.stopped,
    );
  });

  test(
    'Deleting the current conversation during delayed I/O cannot resurrect its pending draft',
    () async {
      await chat.send('即将删除的对话');
      final c = chat.controller;
      c.updateDraft('稍后自动保存的草稿');
      final deletion = c.remove([chat.thread]);
      await chat.storage.deleting.future.timeout(const Duration(seconds: 3));
      // Simulate the lifecycle flush while storage is still waiting on removal.
      c.flush();
      chat.storage.release.complete();
      expect(await deletion, isTrue);
      expect(chat.state.thread, isNull);
      expect(c.all, isEmpty);
      expect(await c.store.load(), isEmpty);
      expect(chat.storage.values['history'], isEmpty);
      expect(chat.ledger.rows, hasLength(1));
    },
  );
}
