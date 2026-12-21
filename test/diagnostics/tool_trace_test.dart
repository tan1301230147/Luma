import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

import '../protocols/aimux_sdk_test.dart' show sdkReply;
import '../protocols/aimux_tools_test.dart' show sdkCall;

const _gateway = Gateway(
  key: 'synthetic-gateway-credential',
  url: 'https://example.invalid',
  rates: {
    defaultModel: [1, 1, 1],
  },
);
const _name = 'mcp_0123456789abcdef_read';

class _Api extends ModelApi {
  _Api() : super(_gateway, [], false);
  final calls = <ToolCall>[];
  final ids = <String>[];
  final appended = <String>[];

  @override
  Future<void> send(ModelStep step) async {
    ids.add(step.meter.id);
    RequestTrace.of(step.meter)
      ?..sent(utf8.encode('{"model":"demo"}'))
      ..receive(utf8.encode('data: [DONE]\n\n'))
      ..end();
    if (step.stream.step == 0) {
      step.calls.addAll(calls);
      step.meter.raw({'cost_usd': 1, 'input_tokens': 5, 'output_tokens': 10});
    } else {
      step.emit('完成');
    }
    step.stream.ended = true;
  }

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) => appended.addAll(results);

  @override
  void stop() => stopped = true;

  @override
  Future<void> close() async {}
}

void main() {
  late TraceStore store;
  late Thread thread;
  late Agent agent;
  late _Api api;
  late DateTime now;
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('luma-tool-trace-');
    addTearDown(() => dir.delete(recursive: true));
    now = DateTime.utc(2026, 12, 21);
    store = TraceStore(FileVault(dir), now: () => now);
    thread = Thread(_gateway.url)
      ..turns.add(Turn('测试工具', _gateway.model))
      ..debugLogging = true;
    api = _Api();
    agent = Agent.withApi((_, _, _) => api)..trace = store.forThread(thread);
  });

  Future<void> run(
    McpCaller call, {
    Agent? runner,
    Gateway gateway = _gateway,
  }) => (runner ?? agent).run(
    gateway,
    [
      {'role': 'user', 'content': '测试工具'},
    ],
    (_) {},
    (_) {},
    sessionId: thread.id,
    turnId: thread.turns.single.id,
    attemptId: thread.turns.single.current.id,
    mcpTools: const [
      {
        'type': 'function',
        'name': _name,
        'inputSchema': {'type': 'object'},
      },
    ],
    callMcp: call,
  );

  Future<List<Json>> exported(String requestId) async {
    final pack = await store.preview(thread, [], requestId: requestId);
    final zip = ZipDecoder().decodeBytes(await pack.zip());
    final file = zip.findFile('requests/$requestId/tools.json');
    expect(file, isNotNull);
    return (jsonDecode(utf8.decode(file!.content)) as List).cast<Json>();
  }

  test(
    'AIMux Responses ZIP links the tool to the actual continuation',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final gateway = Gateway(
        url: 'http://127.0.0.1:${server.port}/v1',
        protocol: 'responses',
        key: _gateway.key,
      );
      final requests = <Json>[];
      const args = {'query': '北京', 'password': 'private-input'};
      const output = '{"weather":"晴","token":"private-result"}';
      server.listen((request) async {
        requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final reply = requests.length == 1
            ? sdkCall(
                'responses',
                gateway.model,
                name: _name,
                arguments: jsonEncode(args),
              )
            : sdkReply('responses', gateway.model);
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.add(utf8.encode(reply));
        await request.response.close();
      });
      final runner = Agent()..trace = store.forThread(thread);
      addTearDown(runner.stop);
      Json? received;
      await run(
        (_, input) async {
          received = input;
          return output;
        },
        runner: runner,
        gateway: gateway,
      ).timeout(const Duration(seconds: 12));
      expect(received, args);
      expect(requests, hasLength(2));
      expect(requests.last['input'].last['output'], output);
      final pack = await store.preview(thread, []);
      final zip = ZipDecoder().decodeBytes(await pack.zip());
      Json read(String path) =>
          jsonDecode(utf8.decode(zip.findFile(path)!.content));
      final records = read('index.json')['requests'] as List;
      expect(records.map((r) => r['step']), [0, 1]);
      expect(records.map((r) => r['toolCalls']), [1, 0]);
      final first = records.first['id'], next = records.last['id'];
      final calls = zip.findFile('requests/$first/tools.json')!;
      final tool = jsonDecode(utf8.decode(calls.content)).single;
      expect(tool['requestId'], first);
      expect(tool['id'], 'call_one');
      expect(tool['name'], _name);
      expect(tool['arguments'], {'query': '北京'});
      expect(tool['status'], 'completed');
      expect(jsonDecode(tool['result']), {'weather': '晴'});
      final continuation = read('requests/$next/request.json')['input'].last;
      expect(continuation['type'], 'function_call_output');
      expect(continuation['call_id'], tool['id']);
      expect(continuation['output'], tool['result']);
      final files = zip.map((entry) => utf8.decode(entry.content)).join();
      expect(files, isNot(contains('private-')));
      expect(files, isNot(contains(gateway.key)));
      expect(
        jsonEncode(await store.read(thread.id)),
        isNot(contains('private-')),
      );
    },
    skip: Platform.environment['LUMA_TEST_AIMUX'] != '1',
  );

  test('Completed calls are unique and scoped to the issuing request', () async {
    final first = ToolCall('a', _name, {'query': '合成'});
    api.calls.addAll([first, first, ToolCall('b', 'local_time', {})]);
    const value =
        '[{"title":"合成","fileData":"private-file","signature":"private-signature"}]';
    await run((_, _) async => value);
    expect(api.ids, hasLength(2));
    expect(api.appended, hasLength(2));
    expect(api.appended.first, value);
    final traces = await store.read(thread.id);
    final original = traces.singleWhere((r) => r['id'] == api.ids.first);
    final next = traces.singleWhere((r) => r['id'] == api.ids.last);
    expect(next['tools'] ?? [], isEmpty);
    final tools = (original['tools'] as List).cast<Json>();
    expect(tools.map((t) => t['id']), ['a', 'b']);
    expect(tools.map((t) => t['status']), everyElement('completed'));
    expect(tools.map((t) => t['requestId']), everyElement(api.ids.first));
    expect(jsonDecode(tools.first['result']), [
      {'title': '合成', 'fileData': '[已脱敏]'},
    ]);
    expect(tools.last['result'], api.appended.last);
    expect(jsonEncode(traces), isNot(contains('private-')));
    expect(await exported(api.ids.first), tools);
  });

  test('Overlapping runs can reuse a call ID without mixing traces', () async {
    final other = _Api();
    final second = Agent.withApi((_, _, _) => other)
      ..trace = store.forThread(thread);
    api.calls.add(ToolCall('same', _name, {'index': 1}));
    other.calls.add(ToolCall('same', _name, {'index': 2}));
    await run((_, _) async {
      await run((_, _) async => '第二项', runner: second);
      return '第一项';
    });
    final traces = await store.read(thread.id);
    expect(traces, hasLength(4));
    for (final (request, index, result) in [
      (api.ids.first, 1, '第一项'),
      (other.ids.first, 2, '第二项'),
    ]) {
      final tool = (await exported(request)).single;
      expect(tool['requestId'], request);
      expect(tool['seq'], 1);
      expect(tool['arguments']['index'], index);
      expect(tool['result'], result);
    }
  });

  test('Denied call retains prior results without a continuation', () async {
    api.calls.addAll([
      ToolCall('a', _name, {
        'query': '北京',
        'password': 'private-input',
        'nested': [
          {'apiKey': 'private-key'},
        ],
      }),
      ToolCall('b', _name, {'query': '上海'}),
      ToolCall('c', _name, {}),
    ]);
    await expectLater(
      run((_, args) async {
        if (args['query'] == '北京') {
          return '{"value":"晴","token":"private-token","info":"${_gateway.key}"}';
        }
        throw const Problem('已拒绝本次 MCP 工具调用', code: 'mcp_denied');
      }),
      throwsA(isA<Problem>().having((e) => e.code, 'code', 'mcp_denied')),
    );
    expect(api.appended, isEmpty);
    final trace = (await store.read(thread.id)).single;
    expect(trace['id'], api.ids.single);
    expect(trace['billing']['state'], '成功');
    expect(trace['request']['model'], 'demo');
    expect(trace['events'].single['data'], '[DONE]');
    expect(trace['tools'], hasLength(3));
    final tools = (trace['tools'] as List).cast<Json>();
    expect(tools.map((t) => t['id']), ['a', 'b', 'c']);
    expect(tools.map((t) => t['seq']), [1, 2, 3]);
    expect(tools.map((t) => t['status']), ['completed', 'denied', 'skipped']);
    expect(tools.first['requestId'], api.ids.single);
    expect(tools.first['name'], _name);
    expect(tools.first['type'], 'mcp');
    expect(tools.first['arguments']['query'], '北京');
    expect(tools.first['result'], contains('晴'));
    expect(tools[1]['code'], 'mcp_denied');
    expect(tools[1]['error'], contains('拒绝'));
    expect(tools[1].containsKey('result'), isFalse);
    expect(DateTime.parse(tools[1]['started']).isUtc, isTrue);
    expect(DateTime.parse(tools[1]['ended']).isUtc, isTrue);
    expect(jsonEncode(trace), isNot(contains('private-')));
    expect(jsonEncode(trace), isNot(contains(_gateway.key)));
  });

  test('A failed tool reports only the safe error, including in ZIP', () async {
    api.calls.add(ToolCall('a', _name, {}));
    await expectLater(
      run((_, _) async => throw StateError('private-transport-error')),
      throwsA(isA<Problem>()),
    );
    final trace = (await store.read(thread.id)).single;
    final tool = trace['tools'].single;
    expect(tool['status'], 'failed');
    expect(tool['error'], contains('MCP 工具调用失败'));
    expect(tool['code'], 'mcp');
    expect(jsonEncode(trace), isNot(contains('private-')));
    expect(await exported(api.ids.single), [tool]);
  });

  test(
    'Stop during approval saves cancellation and ignores late output',
    () async {
      api.calls.addAll([ToolCall('a', _name, {}), ToolCall('b', _name, {})]);
      final entered = Completer<void>();
      final response = Completer<String>();
      final operation = run((_, _) async {
        entered.complete();
        return response.future;
      });
      await entered.future.timeout(const Duration(seconds: 3));
      final pending = (await store.read(thread.id)).single;
      final preview = await store.preview(thread, []);
      agent.stop();
      try {
        await operation.timeout(const Duration(seconds: 1));
      } finally {
        response.complete('迟到的结果');
      }
      expect(pending['tools'].first['status'], 'running');
      expect(preview.incomplete, 1);
      final trace = (await store.read(thread.id)).single;
      expect(trace['id'], api.ids.single);
      expect(trace['tools'].first['status'], 'cancelled');
      expect(trace['tools'].first['code'], 'stopped');
      expect(trace['tools'].last['status'], 'skipped');
      expect((await store.preview(thread, [])).incomplete, 0);
      expect(jsonEncode(trace), isNot(contains('迟到')));
      expect(api.appended, isEmpty);
    },
  );

  test('Validation rejects the entire batch before execution', () async {
    api.calls.addAll([ToolCall('a', _name, {}), ToolCall('b', 'unknown', {})]);
    var executed = false;
    await expectLater(
      run((_, _) async {
        executed = true;
        return 'unexpected';
      }),
      throwsA(isA<Problem>()),
    );
    expect(executed, isFalse);
    final trace = (await store.read(thread.id)).single;
    expect(trace['billing']['state'], '失败');
    final tools = (trace['tools'] as List).cast<Json>();
    expect(tools.map((t) => t['status']), ['rejected', 'rejected']);
    expect(tools.last['name'], 'unknown');
    expect(tools.last['error'], contains('不可用'));
    expect(tools.last.containsKey('started'), isFalse);
  });

  test('Budget-blocked continuation retains completed local tool', () async {
    final ledger = Ledger(FileVault(dir));
    addTearDown(ledger.dispose);
    await ledger.saveBudget(const CostBudget(turn: 1));
    agent = Agent.withApi((_, _, _) => api, ledger)
      ..trace = store.forThread(thread);
    api.calls.add(ToolCall('time', 'local_time', {}));
    await expectLater(
      run((_, _) async => 'unexpected'),
      throwsA(isA<BudgetExceeded>()),
    );
    final trace = (await store.read(thread.id)).single;
    expect(trace['id'], api.ids.single);
    expect(trace['tools'].single['status'], 'completed');
    expect(trace['tools'].single['result'], api.appended.single);
  });

  test(
    'Oversized tool output is visibly omitted without changing execution',
    () async {
      api.calls.add(ToolCall('a', _name, {}));
      final value = '中' * (3 * 1024 * 1024);
      await run((_, _) async => value);
      expect(api.appended.single, value);
      final original = (await store.read(
        thread.id,
      )).singleWhere((t) => t['id'] == api.ids.first);
      expect(original['truncated'], isTrue);
      expect(original['incomplete'], isTrue);
      final tool = original['tools'].single;
      expect(tool['status'], 'completed');
      expect(tool['omitted'], ['result']);
      expect(tool.containsKey('result'), isFalse);
      expect(await exported(api.ids.first), [tool]);
    },
  );

  for (final action in ['clear', 'expire', 'remove']) {
    test('A late tool cannot recreate a trace after $action', () async {
      api.calls.add(ToolCall('a', _name, {}));
      await run((_, _) async {
        await store.read(thread.id);
        switch (action) {
          case 'clear':
            await store.clear(thread.id);
          case 'expire':
            now = now.add(TraceStore.retention);
            await store.prune();
          case 'remove':
            final dirTraces = Directory('${dir.path}/diagnostics');
            final onlyTrace = await dirTraces.list().single;
            await onlyTrace.delete();
        }
        return '执行完成';
      });
      expect(api.appended.single, '执行完成');
      expect(api.ids, hasLength(2));
      final remaining = await store.read(thread.id);
      if (action == 'clear') {
        expect(remaining, isEmpty);
      } else {
        expect(remaining.single['id'], api.ids.last);
      }
      expect(store.failed(thread.id), action == 'remove');
    });
  }

  test('Temporary and opted-out threads do not capture tool data', () async {
    for (final temporary in [true, false]) {
      thread = Thread(_gateway.url, temporary: temporary)
        ..turns.add(Turn('测试工具', _gateway.model))
        ..debugLogging = temporary;
      api = _Api()..calls.add(ToolCall('a', _name, {}));
      agent = Agent.withApi((_, _, _) => api)..trace = store.forThread(thread);
      await run((_, _) async => '仅回传');
      expect(api.appended, ['仅回传']);
      expect(await store.read(thread.id), isEmpty);
    }
  });
}
