import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/services/agent/interactive_tools.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/problem.dart';

import '../support/fixtures.dart' show Memory;
import 'aimux_tools_test.dart' show sdkCall;
import 'aimux_sdk_test.dart' show sdkReply;

const questions = {
  'questions': [
    {
      'title': '选哪种格式？',
      'options': ['表格', '清单'],
    },
  ],
};
const card = {
  'title': '行程',
  'kind': 'checklist',
  'rows': [
    ['订票'],
    ['订房'],
  ],
};
void main() {
  final original = HttpOverrides.current;
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = original;
  test('交互工具尊重显式选择，整批校验拒绝无效卡片且不发起询问', () {
    final tools = const Gateway().withTools([
      'function',
      'ask_user',
      'show_result',
    ]);
    ToolExecutor executor(Gateway g, {bool probe = false, bool ask = true}) =>
        ToolExecutor(
          g,
          ToolActivity((_) {}),
          () => false,
          () async {},
          test: false,
          probe: probe,
          mcpTools: const [],
          askUser: ask ? (_) => fail('invalid batch') : null,
        );
    expect(
      executor(const Gateway().withTools(['function'])).definitions,
      isEmpty,
    );
    expect(executor(tools).definitions.map((d) => d['name']), [
      'ask_user',
      'show_result',
    ]);
    expect(
      executor(tools, ask: false).definitions.single['name'],
      'show_result',
    );
    expect(
      executor(tools.withTools(['ask_user', 'show_result'])).definitions,
      isEmpty,
    );
    expect(
      executor(tools, probe: true).definitions.single['name'],
      'calculate',
    );
    final ask = ToolCall('q', 'ask_user', questions);
    final e = executor(tools);
    for (final bad in [
      {...card, 'kind': 'html'},
      {
        ...card,
        'rows': [
          ['ok', 'extra'],
        ],
      },
      {
        ...card,
        'kind': 'chart',
        'rows': [
          ['a', 'NaN'],
        ],
      },
      {
        ...card,
        'rows': List.filled(31, ['a']),
      },
      {...card, 'action': 'open'},
      {...card, 'final': 'true'},
      {...card, 'final': null},
    ]) {
      expect(
        () => e.validate(0, [ask, ToolCall('c', 'show_result', bad)]),
        throwsA(isA<Problem>()),
      );
    }
    expect(e.validate(0, [ask]), [ask]);
    expect(
      () => executor(tools, ask: false).validate(0, [ask]),
      throwsA(isA<Problem>()),
    );
    expect(
      Question.parse({
        'questions': [
          {
            'title': '问题',
            'options': ['a', ' a'],
          },
        ],
      }),
      isNull,
    );
  });
  test('纯展示完成后保存卡片并结束，不再请求总结', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final g = Gateway(
      url: 'http://127.0.0.1:${server.port}/v1',
      key: 'synthetic',
    ).withTools(['function', 'show_result']);
    var count = 0;
    server.listen((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      req.response.add(
        utf8.encode(
          ++count == 1
              ? sdkCall(
                  'responses',
                  g.model,
                  name: 'show_result',
                  arguments: jsonEncode({...card, 'final': true}),
                )
              : sdkReply('responses', g.model),
        ),
      );
      await req.response.close();
    });
    final storage = Memory();
    await storage.save('gateway', Book([g]).toJson());
    final scope = ProviderContainer(
      overrides: [vaultProvider.overrideWithValue(storage)],
    );
    addTearDown(scope.dispose);
    final ready = Completer<void>();
    scope.listen(chatProvider, (_, s) {
      if (s.phase == ChatPhase.ready && !ready.isCompleted) ready.complete();
    }, fireImmediately: true);
    await ready.future.timeout(const Duration(seconds: 5));
    final c = scope.read(chatProvider.notifier);
    await c
        .submit(
          text: '展示清单',
          approve: (_) async => false,
          confirmTransfer: (_) async => true,
          onSubmitted: () {},
        )
        .timeout(const Duration(seconds: 10));
    expect(count, 1);
    final turn = Thread.from(
      jsonDecode(jsonEncode(c.current!.toJson())),
    ).turns.single;
    expect(turn.status.name, 'success');
    expect(turn.tools.single['card'], card);
    expect(turn.answer, isNotEmpty);
  });
  test('Responses 轮询问、切换会话、回答、卡片回传及停止', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Json>[];
    final g = Gateway(
      url: 'http://127.0.0.1:${server.port}/v1',
      key: 'synthetic',
    ).withTools(['function', 'ask_user', 'show_result']);
    server.listen((req) async {
      requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
      final body = switch (requests.length) {
        1 || 4 || 5 => sdkCall(
          'responses',
          g.model,
          name: 'ask_user',
          arguments: jsonEncode(questions),
        ),
        2 => sdkCall(
          'responses',
          g.model,
          name: 'show_result',
          arguments: jsonEncode(card),
        ).replaceAll('call_one', 'call_card'),
        _ => sdkReply('responses', g.model),
      };
      req.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      req.response.add(utf8.encode(body));
      await req.response.close();
    });
    final storage = Memory();
    await storage.save('gateway', Book([g]).toJson());
    final scope = ProviderContainer(
      overrides: [vaultProvider.overrideWithValue(storage)],
    );
    addTearDown(scope.dispose);
    final ready = Completer<void>();
    var waiting = Completer<UserPrompt>();
    scope.listen(chatProvider, (_, s) {
      if (s.phase == ChatPhase.ready && !ready.isCompleted) ready.complete();
      final prompt = scope.read(chatProvider.notifier).pendingPrompt;
      if (prompt != null && !waiting.isCompleted) waiting.complete(prompt);
    }, fireImmediately: true);
    await ready.future.timeout(const Duration(seconds: 5));
    final c = scope.read(chatProvider.notifier);
    Future<void> send() => c
        .submit(
          text: '安排出行',
          approve: (_) async => false,
          confirmTransfer: (_) async => true,
          onSubmitted: () {},
        )
        .timeout(const Duration(seconds: 12));
    final first = send();
    final prompt = await waiting.future.timeout(const Duration(seconds: 5));
    final thread = c.current!;
    expect(c.statusOf(thread), '待回答');
    prompt.choices.first.add(1);
    c.newChat();
    expect(c.pendingPrompt, isNull);
    c.open(thread);
    expect(c.pendingPrompt, same(prompt));
    prompt.finish();
    await first;
    expect(requests, hasLength(3));
    expect(requests[0]['tools'].map((m) => m['name']), [
      'ask_user',
      'show_result',
    ]);
    expect(
      jsonDecode(requests[1]['input'].last['output'])['answers'][0]['selected'],
      ['清单'],
    );
    expect(requests[2]['input'].last['call_id'], 'call_card');
    final restored = Thread.from(jsonDecode(jsonEncode(thread.toJson())));
    final events = restored.turns.single.tools;
    expect(events.first['status'], 'completed');
    expect(events.first['durationMs'], isA<int>());
    expect(events.last['card'], card);
    expect(restored.turns.single.answer, '测试回复');
    waiting = Completer<UserPrompt>();
    final second = send();
    final pending = await waiting.future.timeout(const Duration(seconds: 5));
    c.stop();
    await second;
    pending.finish(skip: true);
    expect(c.pendingPrompt, isNull);
    expect(requests, hasLength(4));
    waiting = Completer<UserPrompt>();
    final third = send();
    (await waiting.future.timeout(
      const Duration(seconds: 5),
    )).finish(skip: true);
    await third;
    expect(jsonDecode(requests.last['input'].last['output']), {
      'skipped': true,
    });
  }, skip: Platform.environment['LUMA_TEST_AIMUX'] != '1');
}
