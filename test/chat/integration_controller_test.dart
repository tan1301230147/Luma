import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';
import 'package:luma_agent/services/skills/skill_store.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/infrastructure/api/tool_budget.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;

import '../support/fixtures.dart' show Memory;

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
    chat.tools.add(toolBudgetPayload(gateway, step.functions));
    chat.functions.add(step.functions.map((t) => t['name'] as String).toList());
    for (final chunk in chat.chunks) {
      step.emit(chunk);
    }
    if (chat.hold case final started?) {
      if (chat.finalOnly case final text?) {
        step.stream.observe({
          'type': 'response.incomplete',
          'response': {
            'incomplete_details': {'reason': 'max_output_tokens'},
            'output': [
              {
                'type': 'message',
                'role': 'assistant',
                'content': [
                  {'type': 'output_text', 'text': text},
                ],
              },
            ],
            'usage': {'input_tokens': 2, 'output_tokens': 5},
          },
        });
      }
      started.complete();
      await cancelled.future;
      return;
    }
    if (chat.disconnect) return;
    step.stream.observe({
      'type': chat.fail ? 'response.incomplete' : 'response.completed',
      'response': {
        if (chat.fail) 'incomplete_details': {'reason': 'max_output_tokens'},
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
  Completer<void>? pendingBook;

  @override
  Future<void> save(String key, Object data) async {
    if (key == 'gateway') await pendingBook?.future;
    if (key == 'rollouts' &&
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
  List<String> chunks = const ['完整回答'];
  set answer(String value) => chunks = [value];
  bool fail = false;
  bool disconnect = false;
  final functions = <List<String>>[];
  final tools = <String>[];
  Completer<void>? hold;
  String? finalOnly;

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

  Future<void> start({bool broken = false}) async {
    await storage.save('gateway', broken ? 'broken' : Book([_a, _b]).toJson());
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
  }) => controller.submit(
    text: text,
    retry: retry,
    more: more,
    approve: (_) async => false,
    confirmTransfer: (url) {
      confirmations.add(url);
      return decision ?? Future.value(allow);
    },
    onSubmitted: () => submitted++,
  );

  Future<Turn> truncate(String text) async {
    answer = text;
    fail = true;
    await send('原问题');
    fail = false;
    final turn = thread.turns.last;
    expect(turn.status, AnswerStatus.failed);
    expect(turn.canContinue, isTrue);
    return turn;
  }

  Future<void> resume(List<String> parts) {
    chunks = parts;
    return send('', retry: true, more: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Chat chat;

  setUp(() async {
    chat = _Chat();
    await chat.start();
  });

  test(
    'Restoring a broken provider document reloads grants before sending',
    () async {
      final h = _Chat();
      await h.storage.save('assistants', {
        'version': 2,
        'selected': 'default',
        'profiles': [const AssistantProfile(prompt: '原有角色').toJson()],
      });
      await h.start(broken: true);
      final c = h.controller;
      expect(c.damagedConfig, isTrue);
      expect(c.assistants.loaded, isFalse);
      await c.applyBook(Book([_a]));
      await h.send('修复后发送');
      expect(h.requests, hasLength(1));
      expect(h.requests.single.gateway.instructions, startsWith('原有角色'));
    },
  );

  test(
    'An unavailable assistant model cannot send to the same model elsewhere',
    () async {
      final c = chat.controller;
      await c.assistants.save(
        AssistantProfile(providerId: _b.id, model: _b.model),
      );
      await c.applyBook(Book([_a]));
      await chat.send('错误目标');
      expect(chat.requests, isEmpty);
      expect(chat.state.notice, contains('重新选择'));
    },
  );

  test(
    'Only current, approved model tools enter the prompt and function list',
    () async {
      final c = chat.controller;
      await c.skills.install(
        LumaSkill(
          name: 'demo',
          description: 'run',
          body: '流程示例',
          source: 'sample',
          scripts: const {'scripts/demo.py': 'print(1)'},
        ),
        enabled: true,
      );
      await c.assistants.save(
        AssistantProfile(skillIds: [c.skills.items.single.id]),
      );
      for (final (selected, names) in [
        (['local_time', 'skill_python', 'tool_search'], <String>[]),
        (['function', 'local_time'], ['local_time']),
        (['function', 'skill_python'], ['skill_python']),
        (
          ['function', 'skill_python', 'local_time'],
          ['local_time', 'skill_python'],
        ),
      ]) {
        await c.applyBook(Book([_a.withTools(selected)]));
        c.applyChatOptions('', true);
        await c.submit(
          text: '@demo',
          approve: (_) async => false,
          approveScript: (title, body) async => fail('No tool requested'),
          confirmTransfer: (_) async => true,
          onSubmitted: () {},
        );
        final gateway = chat.requests.last.gateway;
        expect(gateway.uses('web_search'), isFalse);
        expect(chat.functions.last, names);
        expect('流程示例'.allMatches(gateway.instructions), hasLength(1));
        expect(
          gateway.instructions.contains('skill_python'),
          names.contains('skill_python'),
        );
      }
      await chat.send('你好');
      expect(chat.functions.last, ['local_time']);
      expect(chat.requests.last.gateway.instructions, isNot(contains('流程示例')));
      expect(
        chat.requests.last.gateway.instructions,
        isNot(contains('skill_python')),
      );
    },
  );

  test(
    'A to B and back requires consent in both directions, cancellation preserves draft and history',
    () async {
      await chat.send('第一问');
      final c = chat.controller;
      await c.applyBook(Book([_a, _b], 1), preserveThread: true);
      c.updateDraft('第二问');
      await c.save(chat.thread);
      final snapshot = jsonEncode(chat.storage.values['rollouts']);
      await chat.send('第二问', allow: false);
      expect(chat.confirmations, [_b.url]);
      expect(chat.submitted, 1);
      expect(chat.requests, hasLength(1));
      expect(chat.ledger.rows, hasLength(1));
      expect(chat.thread.draft, '第二问');
      expect(chat.thread.turns, hasLength(1));
      expect(jsonEncode(chat.storage.values['rollouts']), snapshot);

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
      await chat.controller.applyBook(Book([_a, _b], 1), preserveThread: true);
      final pending = chat.send('历史问题', retry: true, decision: decision.future);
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
      await chat.controller.applyBook(Book([_a, _b], 1), preserveThread: true);
      await chat.send('下一轮草稿', retry: true);
      await chat.controller.applyBook(Book([_a, _b]), preserveThread: true);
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
      final running = chat.thread;
      await chat.send('重复提交');
      chat.controller.newChat();
      expect(chat.state.busy, isFalse);
      expect(chat.state.thread, isNull);
      chat.controller.stop();
      expect(chat.requests.single.stopped, isFalse);
      chat.controller.open(running);
      expect(chat.state.busy, isTrue);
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
      final versionId = turn.current.id;
      await chat.send('', retry: true, more: true);
      expect(chat.requests.last.contents.take(2), ['进行中', '已收到']);
      expect(chat.requests.last.input.last['role'], 'user');
      expect(turn.versions, hasLength(1));
      expect(turn.current.id, versionId);
      final rows = chat.ledger.forReply(turn.id, attemptId: versionId);
      expect(rows.map((r) => r.state), ['成功', '已停止']);
      expect(turn.answer, '已收到后半段');
      expect(turn.status, AnswerStatus.success);
    },
  );

  test(
    'Continuations survive another stop and a disconnect on the same ledger attempt',
    () async {
      final turn = await chat.truncate('开头');
      final id = turn.current.id;
      final started = chat.hold = Completer<void>();
      final pending = chat.resume(['第一段']);
      await started.future.timeout(const Duration(seconds: 3));
      expect(turn.status, AnswerStatus.streaming);
      expect(turn.answer, '开头第一段');
      chat.controller.stop();
      await pending.timeout(const Duration(seconds: 3));
      chat.hold = null;
      expect(turn.status, AnswerStatus.stopped);
      expect(turn.canContinue, isTrue);

      chat.disconnect = true;
      await chat.resume(['第二段']);
      expect(turn.answer, '开头第一段第二段');
      expect(turn.status, AnswerStatus.failed);
      expect(turn.canContinue, isTrue);

      chat.disconnect = false;
      await chat.resume(['结尾']);
      expect(chat.requests.last.contents.take(2), ['原问题', '开头第一段第二段']);
      expect(chat.thread.turns.single.id, turn.id);
      expect(turn.versions.single.id, id);
      expect(turn.answer, '开头第一段第二段结尾');
      expect(turn.status, AnswerStatus.success);
      expect(turn.canContinue, isFalse);
      final rows = chat.ledger.forReply(
        turn.id,
        sessionId: chat.thread.id,
        attemptId: id,
      );
      expect(rows.map((r) => r.id).toSet(), hasLength(4));
      expect(rows.map((r) => r.state), ['成功', '失败', '已停止', '失败']);
      expect(rows.first.cost, .25);
      expect(rows.last.cost, .25);
      await chat.resume(['不应再次发送']);
      expect(chat.requests, hasLength(4));
      expect(chat.ledger.rows, hasLength(4));
    },
  );

  test(
    'A text-only continuation preserves tool history, images, draft and reading position',
    () async {
      final turn = await chat.truncate('已有正文');
      final c = chat.controller;
      final anchor = ReadingAnchor(turnId: turn.id, offset: 148.5);
      turn.tools.add({'id': 'old-tool', 'name': 'calculate'});
      turn.note = '旧工具说明';
      turn.current.images.add({'name': '旧图.png'});
      c.updateDraft('下一轮草稿');
      c.updateAttachments([
        {'name': '待发送.txt'},
      ]);
      c.rememberPosition(chat.thread, anchor);
      await chat.resume(['新增正文']);

      expect(chat.functions.first, ['local_time', 'ask_user', 'show_result']);
      expect(chat.requests.first.gateway.uses('web_search'), isTrue);
      expect(chat.functions.last, isEmpty);
      expect(chat.requests.last.gateway.enabledTools, isEmpty);
      expect(chat.requests.last.input.map((m) => m['role']), [
        'user',
        'assistant',
        'user',
      ]);
      expect(chat.requests.last.contents.take(2), ['原问题', '已有正文']);
      expect(turn.answer, '已有正文新增正文');
      expect(chat.thread.anchor?.toJson(), anchor.toJson());
      final saved = (await c.store.load()).single;
      final version = saved.turns.single.versions.single;
      expect(version.id, turn.current.id);
      expect(version.tools.single['id'], 'old-tool');
      expect(version.note, '旧工具说明');
      expect(version.images.single['name'], '旧图.png');
      expect(saved.draft, '下一轮草稿');
      expect(saved.draftAttachments.single['name'], '待发送.txt');
      expect(saved.anchor?.toJson(), anchor.toJson());
      expect(c.gateway.uses('web_search'), isTrue);
    },
  );

  const prefix = '这是已有的长回答，重复开头只有完整重放时才能安全去除。';
  test(
    'Stop after a length frame retains the observed answer before the socket closes',
    () async {
      final turn = await chat.truncate(prefix);
      final started = chat.hold = Completer<void>();
      chat.finalOnly = '结尾';
      final pending = chat.resume([]);
      await started.future.timeout(const Duration(seconds: 3));
      chat.controller.stop();
      await pending;
      expect(turn.answer, '$prefix结尾');
      expect(turn.status, AnswerStatus.stopped);
      expect(chat.ledger.rows.first.total, 7);
    },
  );
  test(
    'A saved partial prefix is recoverable before a replay is confirmed',
    () async {
      final turn = await chat.truncate(prefix);
      final started = chat.hold = Completer<void>();
      final first = prefix.substring(0, 17);
      final pending = chat.resume([first]);
      await started.future.timeout(const Duration(seconds: 3));
      chat.controller.flush();
      final saved = (await chat.controller.store.load()).single.turns.single;
      chat.controller.stop();
      await pending;
      expect(saved.status, AnswerStatus.interrupted);
      expect(saved.answer, prefix + first);
      expect(saved.answer, turn.answer);
      saved.undoContinuation();
      expect(saved.answer, prefix);
    },
  );

  final first = prefix.substring(0, 17);
  for (final (name, old, chunks) in [
    ('short sentence', '再见。', ['再', '见。']),
    ('partial replay followed by different text', prefix, [first, '不同']),
    ('partial replay ending mid-prefix', prefix, [first]),
    (
      'open code fence',
      '~~~dart\nvoid main() {\n  print(',
      ['"你好"', ');\n}\n~~~'],
    ),
    ('unfinished table', '| 甲 | 乙 |\n|---|---|\n| 甲 |', [' 乙', ' |']),
  ]) {
    test('Continuation preserves all chunks for $name', () async {
      final turn = await chat.truncate(old);
      await chat.resume(chunks);
      expect(turn.answer, '$old${chunks.join()}');
      expect(turn.status, AnswerStatus.success);
      expect(turn.canUndoContinuation, isTrue);
    });
  }

  test(
    'A complete prefix across chunks is skipped once and undo survives reload without reversing charges',
    () async {
      final turn = await chat.truncate(prefix);
      final id = turn.current.id;
      final error = turn.error;
      await chat.resume([
        first.substring(0, 5),
        first.substring(5),
        '${prefix.substring(17)}新',
        '内容',
        prefix,
      ]);
      expect(turn.answer, '$prefix新内容$prefix');
      expect(turn.status, AnswerStatus.success);
      final c = chat.controller;
      c.newChat();
      await c.load();
      c.open(c.all.single);
      final restored = chat.thread.turns.single;
      expect(restored.canUndoContinuation, isTrue);
      await c.undoContinuation(restored);
      final saved = (await c.store.load()).single.turns.single;
      expect(saved.answer, prefix);
      expect(saved.error, error);
      expect(saved.canContinue, isTrue);
      expect(saved.canUndoContinuation, isFalse);
      expect(saved.versions.single.id, id);
      final rows = chat.ledger.forReply(saved.id, attemptId: id);
      expect(rows.map((r) => r.total), [20, 20]);
      expect(rows.map((r) => r.cost), [.25, .25]);
      expect(chat.requests, hasLength(2));
    },
  );

  for (final (name, chunks) in [
    ('no data', <String>[]),
    ('only whitespace', [' \n']),
    ('only replay', [prefix]),
  ]) {
    test('Continuation with $name remains retryable', () async {
      final turn = await chat.truncate(prefix);
      final id = turn.current.id;
      await chat.resume(chunks);
      expect(turn.answer, prefix);
      expect(turn.status, AnswerStatus.failed);
      expect(turn.canContinue, isTrue);
      expect(turn.canUndoContinuation, isFalse);
      await chat.resume(['新内容']);
      expect(turn.answer, '$prefix新内容');
      expect(turn.status, AnswerStatus.success);
      expect(turn.versions.single.id, id);
      expect(chat.ledger.forReply(turn.id, attemptId: id), hasLength(3));
    });
  }

  test(
    'Changing any part of the original target blocks continuation',
    () async {
      final turn = await chat.truncate('原回答');
      final snapshot = jsonEncode(turn);
      final c = chat.controller;
      for (final (field, value) in [
        ('id', 'replacement'),
        ('url', _b.url),
        ('protocol', 'chat'),
        ('model', _a.ids.last),
      ]) {
        final changed = Gateway.from({..._a.toJson(), field: value});
        await c.applyBook(Book([changed]), preserveThread: true);
        await chat.resume(['不应发出']);
        expect(chat.requests, hasLength(1), reason: field);
        expect(chat.state.notice, isNotEmpty, reason: field);
        expect(jsonEncode(turn), snapshot, reason: field);
      }
      expect(chat.submitted, 1);
      expect(chat.ledger.rows, hasLength(1));
      expect(chat.confirmations, isEmpty);
    },
  );

  test(
    'Continuation cannot send after credentials are removed from the same provider',
    () async {
      final c = chat.controller;
      await c.applyBook(Book([const Gateway(key: 'synthetic')]));
      final turn = await chat.truncate('保留的正文');
      final snapshot = jsonEncode(turn);
      await c.applyBook(Book([const Gateway()]), preserveThread: true);
      expect(c.gateway.id, turn.current.providerId);
      expect(c.gateway.ready, isFalse);
      await chat.resume(['不应发送']);
      expect(chat.requests, hasLength(1));
      expect(chat.submitted, 1);
      expect(chat.ledger.rows, hasLength(1));
      expect(jsonEncode(turn), snapshot);
    },
  );

  test(
    'Removing a custom provider key blocks sharing the original partial text',
    () async {
      final c = chat.controller;
      await c.applyBook(
        Book([
          Gateway.from({..._a.toJson(), 'key': 'synthetic'}),
        ]),
      );
      final turn = await chat.truncate('保留的正文');
      await c.applyBook(Book([_a]), preserveThread: true);
      await chat.resume(['不应发送']);
      expect(chat.requests, hasLength(1));
      expect(turn.answer, '保留的正文');
      expect(chat.ledger.rows, hasLength(1));
      expect(chat.state.notice, isNotEmpty);
    },
  );

  test(
    'Stopping an unsent continuation does not leave an unpriced request',
    () async {
      final turn = await chat.truncate('原回答');
      await chat.ledger.saveBudget(const CostBudget(turn: 5));
      void stopPending() {
        if (chat.ledger.rows.first.state == '进行中') chat.controller.stop();
      }

      chat.ledger.addListener(stopPending);
      await chat.resume(['未发出']);
      chat.ledger.removeListener(stopPending);
      expect(chat.requests, hasLength(1));
      expect(turn.status, AnswerStatus.stopped);
      expect(chat.ledger.rows, hasLength(1));
      await chat.resume(['恢复']);
      expect(chat.requests, hasLength(2));
      expect(turn.answer, '原回答恢复');
      expect(chat.ledger.rows, hasLength(2));
    },
  );

  test(
    'A blocked continuation spends no extra budget and preserves the interrupted answer',
    () async {
      await chat.ledger.saveBudget(const CostBudget(turn: .25));
      final turn = await chat.truncate('已有正文');
      final id = turn.current.id;
      await chat.resume(['不应发送']);
      expect(chat.requests, hasLength(1));
      expect(chat.ledger.rows.single.cost, .25);
      expect(turn.versions.single.id, id);
      expect(turn.answer, '已有正文');
      expect(turn.error, contains('预算'));
      expect(turn.canContinue, isTrue);
    },
  );

  test(
    'An interrupted legacy reply requires consent before its first continuation',
    () async {
      final old = Turn(
        '旧问题',
        _a.model,
        endpoint: _a.url,
        provider: _a.name,
        status: AnswerStatus.streaming,
      )..answer = '旧前文';
      await chat.storage.seedThreads([Thread(_a.url)..turns.add(old)]);
      final c = chat.controller;
      await c.load();
      c.open(c.all.single);
      final recovered = chat.thread.turns.single;
      expect(recovered.status, AnswerStatus.interrupted);
      expect(chat.requests, isEmpty);
      await chat.send('', retry: true, more: true, allow: false);
      expect(chat.confirmations, [_a.url]);
      expect(chat.ledger.rows, isEmpty);
      expect(chat.requests, isEmpty);
      expect(recovered.answer, '旧前文');
      expect(recovered.status, AnswerStatus.interrupted);
      await chat.resume(['新正文']);
      expect(chat.confirmations, [_a.url, _a.url]);
      expect(chat.requests.single.contents.take(2), ['旧问题', '旧前文']);
      expect(recovered.answer, '旧前文新正文');
      expect(recovered.versions.single.id, old.current.id);
    },
  );

  test(
    'Continuing a reselected version checks transfer consent and keeps its own charges on failure',
    () async {
      final turn = await chat.truncate('甲前文');
      final id = turn.current.id;
      chat.answer = '乙完整';
      await chat.controller.applyBook(Book([_a, _b], 1), preserveThread: true);
      await chat.send('', retry: true);
      await chat.controller.applyBook(Book([_a, _b]), preserveThread: true);
      final other = turn.current;
      expect(other.providerId, _b.id);
      expect(other.protocol, _b.protocol);
      turn.selectVersion(0);
      await chat.send('', retry: true, more: true, allow: false);
      expect(chat.confirmations, [_b.url, _a.url]);
      expect(chat.requests, hasLength(2));
      expect(turn.answer, '甲前文');

      final decision = Completer<bool>();
      final pending = chat.send(
        '',
        retry: true,
        more: true,
        decision: decision.future,
      );
      final c = chat.controller;
      await c.applyBook(Book([_b]), preserveThread: true);
      decision.complete(true);
      await pending;
      expect(chat.requests, hasLength(2));
      expect(chat.thread.lastEndpoint, _b.url);
      await c.applyBook(Book([_a, _b]), preserveThread: true);
      chat.fail = true;
      await chat.resume(['甲后文']);
      expect(chat.confirmations, [_b.url, _a.url, _a.url, _a.url]);
      expect(chat.thread.lastEndpoint, _a.url);
      expect(turn.current.id, id);
      expect(turn.answer, '甲前文甲后文');
      expect(turn.canContinue, isTrue);
      expect(turn.versions, hasLength(2));
      expect(other.answer, '乙完整');
      expect(c.statusOf(chat.thread), '失败');
      expect(chat.ledger.forReply(turn.id, attemptId: id), hasLength(2));
      expect(chat.ledger.forReply(turn.id, attemptId: other.id), hasLength(1));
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
    'A long current question is sent intact even above the local estimate',
    () async {
      final c = chat.controller;
      await c.applyBook(
        Book([
          _a.withOptions(
            const ModelOptions(contextWindow: 100, outputBudget: 30),
          ),
          _b,
        ]),
      );
      final prompt = '新的问题' * 100;
      await chat.send(prompt);
      expect(chat.requests.single.input.last['content'], prompt);
    },
  );

  test(
    'Local summary respects input cap and ignores failed replies and other drafts',
    () async {
      final c = chat.controller;
      final limited = _a.withOptions(
        // Keep the tool schema fixed so the 540-token input cap exercises summary truncation.
        const ModelOptions(
          contextWindow: 840,
          outputBudget: 300,
          enabledTools: ['function', 'local_time'],
        ),
      );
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
      expect(chat.tools.last, contains('local_time'));
      expect(payload, contains('早先的问题'));
      expect(payload, contains('早先的回答'));
      expect(payload, isNot(contains('失败片段')));
      expect(payload, isNot(contains('失败问题')));
      expect(payload, isNot(contains('另一条草稿')));
      expect(messages.last['content'], endsWith('新问题'));
      final stored = (await c.store.load()).singleWhere(
        (v) => v.id == chat.thread.id,
      );
      expect(stored.turns.last.current.compacted, contains('早先的问题'));
      expect(stored.turns.last.current.compacted, isNot(contains('失败片段')));
      expect(
        estimateMessageTokens(messages) +
            estimateTokens(chat.requests.last.gateway.instructions) +
            estimateTokens(chat.tools.last) +
            16,
        lessThanOrEqualTo(540),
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
      expect(chat.storage.values['rollouts'], isNull);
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
    'Saving the model for A cannot move B or clear its temporary options',
    () async {
      final c = chat.controller;
      c.updateDraft('乙');
      c.applyChatOptions('high', false);
      final b = chat.thread;
      c.newChat();
      c.updateDraft('甲');
      final a = chat.thread;
      final delayed = chat.storage.pendingBook = Completer<void>();
      final saving = c.applyBook(Book([_a, _b], 1), preserveThread: true);
      c.open(b);
      delayed.complete();
      await saving;
      expect(c.current, same(b));
      expect(c.gateway.url, _a.url);
      expect(c.gateway.effort, 'high');
      expect(c.gateway.uses('web_search'), false);
      c.open(a);
      expect(c.gateway.url, _b.url);
    },
  );

  test(
    'Leaving and returning invalidates an outstanding transfer approval',
    () async {
      await chat.send('第一问');
      final c = chat.controller;
      final thread = chat.thread;
      final decision = Completer<bool>();
      await c.applyBook(Book([_a, _b], 1), preserveThread: true);
      final pending = chat.send('第二问', decision: decision.future);
      c.newChat();
      c.open(thread);
      c.updateDraft('保留新草稿');
      decision.complete(true);
      await pending;
      expect(chat.requests, hasLength(1));
      expect(thread.draft, '保留新草稿');
    },
  );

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
      expect(chat.storage.values['rollouts'], isEmpty);
      expect(chat.ledger.rows, isEmpty);
    },
  );
}
