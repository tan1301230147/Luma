import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;
import 'package:luma_agent/services/attachments/attachments.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';
import 'package:luma_agent/services/skills/skill_python.dart';
import 'package:luma_agent/services/skills/skill_store.dart';

const _gateway = Gateway(
  url: 'https://parallel.invalid/v1',
  rates: {
    defaultModel: [1, 1, 1],
  },
);
const _timeout = Duration(seconds: 5);

/// Only the transport is controlled. Each step waits for a test to deliver its
/// final frame or stop it. Old steps stay accessible to simulate late events.
class _Api extends ModelApi {
  final void Function(_Request) started;
  _Request? request;

  _Api(this.started, super.gateway, super.history, super.test);

  @override
  Future<void> send(ModelStep step) {
    final next = request = _Request(this, step);
    started(next);
    return next.release.future;
  }

  @override
  void stop() {
    stopped = true;
    final pending = request?.release;
    if (pending != null && !pending.isCompleted) pending.complete();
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

class _Request {
  final _Api api;
  final ModelStep step;
  final release = Completer<void>();
  _Request(this.api, this.step);

  void finish({double cost = .10}) {
    step.stream.observe({
      'type': 'response.completed',
      'response': {
        'usage': {'input_tokens': 12, 'output_tokens': 8, 'cost_usd': cost},
      },
    });
    release.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FileVault vault;
  late ProviderContainer container;
  late ChatController c;
  late Completer<_Request> started;
  late List<_Request> requests;
  late List<Future<void>> tasks;

  Future<ProviderContainer> load() async {
    final scope = ProviderContainer(
      overrides: [
        vaultProvider.overrideWithValue(vault),
        createAgentProvider.overrideWithValue(
          (ledger) => Agent.withApi((g, history, test) {
            return _Api(
              (request) {
                requests.add(request);
                started.complete(request);
              },
              g,
              history,
              test,
            );
          }, ledger),
        ),
      ],
    );
    addTearDown(scope.dispose);
    final ready = Completer<ChatPhase>();
    scope.listen(chatProvider, (_, next) {
      if (next.phase != ChatPhase.loading && !ready.isCompleted) {
        ready.complete(next.phase);
      }
    }, fireImmediately: true);
    expect(await ready.future.timeout(_timeout), ChatPhase.ready);
    return scope;
  }

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('luma_parallel_');
    addTearDown(() => root.delete(recursive: true));
    vault = FileVault(root);
    addTearDown(() => TraceStore.from(vault)!.flush().timeout(_timeout));
    await vault.save('gateway', Book([_gateway]).toJson());
    started = Completer<_Request>();
    requests = [];
    tasks = [];
    addTearDown(() => Future.wait(tasks).timeout(_timeout));
    container = await load();
    c = container.read(chatProvider.notifier);
  });

  Future<_Request> nextStep() async {
    final step = await started.future.timeout(_timeout);
    started = Completer<_Request>();
    return step;
  }

  Future<void> submit(String text, {ScriptConsent? approveScript}) {
    final task = c.submit(
      text: text,
      approve: (_) async => false,
      approveScript: approveScript,
      confirmTransfer: (_) async => true,
      onSubmitted: () {},
    );
    tasks.add(task);
    return task;
  }

  test('Temporary options cannot restore model-disabled search', () async {
    await c.applyBook(
      Book([
        _gateway.withTools(['function', 'local_time']),
      ]),
    );
    c.applyChatOptions('low', true);
    expect(c.gateway.uses('web_search'), isFalse);
  });

  test(
    'Withdrawing an assistant grant interrupts a pending script approval',
    () async {
      await c.skills.install(
        LumaSkill(
          name: 'sample',
          description: 'test',
          body: 'demo',
          source: 'synthetic',
          scripts: const {'scripts/demo.py': 'print(1)'},
        ),
        enabled: true,
      );
      await c.assistants.save(
        AssistantProfile(skillIds: [c.skills.items.single.id]),
      );
      final shown = Completer<void>();
      final decision = Completer<bool>();
      final request = submit(
        '@sample',
        approveScript: (_, _) {
          shown.complete();
          return decision.future;
        },
      );
      final a = await nextStep();
      a.step.calls.add(
        ToolCall('script', 'skill_python', {
          'entry': 'sample/scripts/demo.py',
          'args': [],
          'stdin': '',
        }),
      );
      a.finish();
      await shown.future.timeout(_timeout);
      await c.assistants.save(const AssistantProfile());
      final interrupted = a.api.stopped;
      decision.complete(false);
      await request.timeout(_timeout);
      expect(interrupted, isTrue);
      expect(requests, hasLength(1));
    },
  );

  test(
    'B starts before A gets its first token and finishes first after interleaved replies',
    () async {
      final other = AssistantProfile(
        id: 'other',
        name: '乙助手',
        providerId: _gateway.id,
        model: _gateway.models.last,
        prompt: '乙指令',
      );
      await c.assistants.save(other);
      final first = submit('问题甲');
      final a = await nextStep();
      final threadA = c.current!;
      c.newChat();
      expect(c.current, isNull);
      await c.switchAssistant(other);
      final second = submit('问题乙');
      final b = await nextStep();
      final threadB = c.current!;
      expect(c.statusOf(threadA), '生成中');
      expect(c.statusOf(threadB), '生成中');
      expect(a.api.gateway.model, defaultModel);
      expect(a.api.gateway.instructions, isNot(contains('乙指令')));
      expect(b.api.gateway.model, other.model);
      expect(b.api.gateway.instructions, startsWith('乙指令'));
      expect(b.api.input.single['content'], '问题乙');
      b.step.emit('乙一');
      a.step.emit('甲一');
      for (final (step, query) in [(a.step, '甲'), (b.step, '乙')]) {
        step.stream.activity.update(
          'tool',
          'web_search',
          'completed',
          query: query,
        );
      }
      b.step.emit('乙二');
      b.finish(cost: .25);
      await second.timeout(_timeout);
      expect(c.busy, isFalse);
      expect(c.statusOf(threadB), '已完成');
      expect(threadA.turns.single.status, AnswerStatus.streaming);
      c.updateDraft('乙草稿');
      a.step.emit('甲二');
      a.finish();
      await first.timeout(_timeout);
      expect(c.current, same(threadB));
      expect(c.current!.draft, '乙草稿');
      expect(c.ledger.rows.map((r) => r.id).toSet(), hasLength(2));
      for (final (thread, name, cost) in [
        (threadA, '甲', .10),
        (threadB, '乙', .25),
      ]) {
        final turn = thread.turns.single;
        expect(turn.answer, '$name一$name二');
        expect(turn.tools.single['query'], name);
        final row = c.ledger.forSession(thread.id).single;
        expect(row.turnId, turn.id);
        expect(row.attemptId, turn.current.id);
        expect(row.model, thread == threadA ? defaultModel : other.model);
        expect(row.cost, cost);
        expect(row.state, '成功');
      }
    },
  );

  test('Stopping A drops late events while B keeps streaming', () async {
    final first = submit('甲');
    final a = await nextStep();
    final threadA = c.current!;
    a.step.emit('部分');
    c.newChat();
    expect(c.current, isNull);
    final second = submit('乙');
    final b = await nextStep();
    final threadB = c.current!;
    c.open(threadA);
    a.step.stream.observe({
      'usage': {'input_tokens': 10, 'output_tokens': 2, 'cost_usd': .1},
    });
    c.stop();
    a.step.stream.observe({
      'usage': {'input_tokens': 42, 'output_tokens': 12, 'cost_usd': .9},
    });
    a.step.emit('停止后');
    await first.timeout(_timeout);
    expect(a.api.stopped, isTrue);
    expect(b.api.stopped, isFalse);
    expect(c.statusOf(threadA), '已停止');
    expect(c.statusOf(threadB), '生成中');
    expect(threadA.turns.single.answer, '部分');
    expect(threadA.turns.single.status, AnswerStatus.stopped);
    expect(c.ledger.forSession(threadA.id).single.state, '已停止');
    expect(c.ledger.forSession(threadA.id).single.cost, .1);
    c.open(threadB);
    expect(c.busy, isTrue);
    b.step.emit('完整');
    b.finish();
    await second.timeout(_timeout);
    a.step.emit('迟到');
    b.step.emit('重复尾帧');
    b.step.stream.activity.update('late', 'web_search', 'completed');
    expect(threadA.turns.single.answer, '部分');
    expect(threadB.turns.single.answer, '完整');
    expect(threadB.turns.single.tools, isEmpty);
    expect(c.ledger.forSession(threadB.id).single.state, '成功');
  });

  test(
    'Deleting the current chat resets options and undo restores them',
    () async {
      final defaults = c.gateway.effort;
      c.applyChatOptions('high', false);
      c.updateDraft('甲');
      final a = c.current!;
      expect(await c.remove([a]), isTrue);
      expect(c.gateway.effort, defaults);
      expect(c.gateway.uses('web_search'), isTrue);
      c.updateDraft('乙');
      expect(await c.restore([a]), isTrue);
      c.open(a);
      expect(c.gateway.effort, 'high');
      expect(c.gateway.uses('web_search'), isFalse);
      expect((await c.store.load()).map((t) => t.draft), ['乙', '甲']);
    },
  );

  test(
    'Deleting a running thread cannot restore its file when it finishes',
    () async {
      final first = submit('待删除');
      final a = await nextStep();
      final removed = c.current!;
      a.step.emit('草稿片段');
      expect(await c.remove([removed]), isTrue);
      expect(c.current, isNull);
      c.updateDraft('保留');
      final retained = c.current!;
      a.step.emit('迟到');
      await first.timeout(_timeout);
      c.flush();
      expect(a.api.stopped, isTrue);
      expect((await c.store.load()).single.draft, '保留');
      expect((await vault.log.read(retained.id)).first['type'], 'session_meta');
      expect(c.ledger.forSession(removed.id), isEmpty);
      expect(await vault.loadRows(), isEmpty);
    },
  );

  test(
    'Drafts, reading anchors and temporary options belong to each thread',
    () async {
      c.updateDraft('甲');
      c.applyChatOptions('high', false);
      final first = submit('甲');
      final a = await nextStep();
      final threadA = c.current!;
      c.updateDraft('甲草稿');
      c.rememberPosition(
        threadA,
        ReadingAnchor(turnId: threadA.turns.single.id, offset: 32),
      );
      c.newChat();
      c.updateDraft('乙草稿');
      final threadB = c.current!;
      c.applyChatOptions('low', true);
      expect(c.gateway.effort, 'low');
      c.open(threadA);
      expect(c.current!.draft, '甲草稿');
      expect(c.gateway.effort, 'high');
      expect(c.gateway.uses('web_search'), false);
      expect(c.current!.anchor!.offset, 32);
      c.open(threadB);
      expect(c.gateway.effort, 'low');
      expect(c.gateway.uses('web_search'), true);
      expect(c.current!.draft, '乙草稿');
      expect(c.current!.anchor, isNull);
      a.step.emit('后台完成');
      a.finish();
      await first.timeout(_timeout);
      expect(c.current, same(threadB));
      expect(c.gateway.effort, 'low');
      expect(a.api.gateway.effort, 'high');
      final saved = await c.store.load();
      expect(saved.singleWhere((t) => t.id == threadA.id).anchor!.offset, 32);
      expect(saved.singleWhere((t) => t.id == threadB.id).draft, '乙草稿');
    },
  );

  test(
    'A tool continuation keeps its budget and identifiers after B reaches its limit',
    () async {
      await c.ledger.saveBudget(const CostBudget(session: .50));
      final first = submit('甲的时间');
      final a = await nextStep();
      final threadA = c.current!;
      c.newChat();
      expect(c.current, isNull);
      final second = submit('乙');
      final b = await nextStep();
      final threadB = c.current!;
      b.step.emit('用尽乙预算');
      b.finish(cost: .50);
      await second.timeout(_timeout);
      a.step.calls.add(ToolCall('clock', 'local_time', {}));
      a.finish();
      final continuation = await nextStep();
      expect(continuation.api.input.last['role'], 'tool');
      expect(continuation.api.input.first['content'], '甲的时间');
      // The first request is closed, but its parent answer is still streaming.
      a.step.emit('上一请求的迟到片段');
      a.step.stream.activity.update('late', 'web_search', 'completed');
      a.step.stream.observe({
        'type': 'response.output_item.done',
        'item': {'type': 'web_search_call', 'id': 'late'},
      });
      await submit('超出乙预算').timeout(_timeout);
      expect(threadB.turns.last.error, contains('预算'));
      expect(c.ledger.forSession(threadB.id).single.cost, .50);
      continuation.step.emit('时间');
      continuation.finish(cost: .15);
      await first.timeout(_timeout);
      final turn = threadA.turns.single;
      expect(turn.answer, '时间');
      expect(turn.tools.single['status'], 'completed');
      expect(threadB.turns.first.tools, isEmpty);
      final rows = c.ledger.forSession(threadA.id);
      expect(rows.map((r) => r.cost), [.15, .10]);
      expect(rows.map((r) => r.id).toSet(), hasLength(2));
      expect(rows.map((r) => r.turnId).toSet(), {turn.id});
      expect(rows.map((r) => r.attemptId).toSet(), {turn.current.id});
      expect(requests, hasLength(3));
    },
  );

  test(
    'Temporary attachments survive switching while their request runs and stay out of history',
    () async {
      final store = AttachmentStore(vault.root);
      Future<Json> attach(String text) async {
        final bytes = utf8.encode(text);
        final files = await store.importFiles([
          (
            name: '$text.txt',
            length: () async => bytes.length,
            open: () => Stream.value(bytes),
          ),
        ]);
        c.updateAttachments(files);
        return files.single;
      }

      c.newChat(temporary: true);
      final temporary = c.current!;
      final fileA = await attach('临时附件');
      final first = submit('临时问题');
      final a = await nextStep();
      c.newChat();
      expect(c.current, isNull);
      final fileB = await attach('常规附件');
      final second = submit('常规问题');
      final b = await nextStep();
      expect(jsonEncode(a.api.input), contains('临时附件'));
      expect(jsonEncode(b.api.input), contains('常规附件'));
      expect(jsonEncode(b.api.input), isNot(contains('临时')));
      expect(utf8.decode(await store.read(fileA)), '临时附件');
      expect(c.visibleThreads, contains(temporary));
      expect(c.all, isNot(contains(temporary)));
      a.step.emit('临时回答');
      a.finish();
      await first.timeout(_timeout);
      expect(c.busy, isTrue);
      b.step.emit('常规回答');
      b.finish();
      await second.timeout(_timeout);
      expect(c.all, isNot(contains(temporary)));
      final saved = (await c.store.load()).single;
      expect(saved.turns.single.attachments.single, fileB);
      expect(jsonEncode(await vault.log.read(saved.id)), isNot(contains('临时')));
      expect((await vault.log.read(saved.id)).first['type'], 'session_meta');
      expect(jsonEncode(await vault.loadRows()), isNot(contains('临时')));
    },
  );

  test(
    'Restart restores both partial answers as interrupted without resending',
    () async {
      final first = submit('甲');
      final a = await nextStep();
      a.step.emit('片段甲');
      c.newChat();
      expect(c.current, isNull);
      final second = submit('乙');
      final b = await nextStep();
      b.step.emit('片段乙');
      await c.save(c.current!);
      final restarted = (await load()).read(chatProvider.notifier);
      expect(
        restarted.all.map((t) => t.turns.single.answer),
        unorderedEquals(['片段甲', '片段乙']),
      );
      for (final thread in restarted.all) {
        restarted.open(thread);
        expect(restarted.busy, isFalse);
        expect(thread.turns.single.status, AnswerStatus.interrupted);
      }
      expect(requests, hasLength(2));
      a.finish();
      b.finish();
      await Future.wait([first, second]).timeout(_timeout);
    },
  );

  for (final stop in [false, true]) {
    test(
      'Only visible A may ask for approval and B continues after ${stop ? 'stop' : 'refusal'}',
      () async {
        await c.skills.install(
          LumaSkill(
            name: 'sample',
            description: 'test',
            body: 'demo',
            source: 'synthetic',
            scripts: const {'scripts/demo.py': 'print(1)'},
          ),
          enabled: true,
        );
        await c.assistants.save(
          AssistantProfile(skillIds: [c.skills.items.single.id]),
        );
        final shown = <Thread?>[];
        final decision = Completer<bool>();
        final first = submit(
          '@sample',
          approveScript: (_, _) {
            shown.add(c.current);
            return decision.future;
          },
        );
        final a = await nextStep();
        final threadA = c.current!;
        c.newChat();
        final second = submit('乙');
        final b = await nextStep();
        final threadB = c.current!;
        final waiting = Completer<void>();
        container.listen(chatProvider, (_, _) {
          if (c.statusOf(threadA) == '待确认' && !waiting.isCompleted) {
            waiting.complete();
          }
        });
        a.step.calls.add(
          ToolCall('script', 'skill_python', {
            'entry': 'sample/scripts/demo.py',
            'args': [],
            'stdin': '',
          }),
        );
        a.finish();
        await waiting.future.timeout(_timeout);
        expect(c.statusOf(threadB), '生成中');
        expect(shown, isEmpty);
        c.setChatVisible(false);
        c.open(threadA);
        await Future<void>.delayed(Duration.zero);
        expect(shown, isEmpty);
        c.setChatVisible(true);
        c.setChatVisible(true);
        await Future<void>.delayed(Duration.zero);
        expect(shown, [threadA]);
        if (stop) {
          c.stop();
          await first.timeout(_timeout);
          decision.complete(true);
          expect(c.statusOf(threadA), '已停止');
        } else {
          decision.complete(false);
          await first.timeout(_timeout);
          expect(c.statusOf(threadA), '失败');
          expect(threadA.turns.single.tools.single['status'], 'failed');
        }
        expect(b.api.stopped, isFalse);
        c.open(threadB);
        expect(c.busy, isTrue);
        b.step.emit('乙已完成');
        b.finish();
        await second.timeout(_timeout);
        expect(c.statusOf(threadB), '已完成');
        expect(threadB.turns.single.tools, isEmpty);
        expect(requests, hasLength(2));
      },
    );
  }
}
