import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/ask.dart';
import 'package:luma_agent/services/agent/document_title.dart';
import 'package:luma_agent/services/agent/problem.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  group('功能模型', () {
    late HttpServer server;
    late Ledger ledger;
    late Gateway g;
    var count = 0;
    setUp(() async {
      count = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = await Directory.systemTemp.createTemp('connection-test-');
      addTearDown(() => dir.delete(recursive: true));
      ledger = Ledger(FileVault(dir));
      g = Gateway(
        protocol: 'chat',
        model: 'gpt-4o-mini',
        url: 'http://127.0.0.1:${server.port}/v1',
        key: 'test',
      );
    });
    tearDown(() async {
      await server.close(force: true);
    });
    void serve(FutureOr<void> Function(HttpResponse) handler) {
      server.listen((req) async {
        await req.drain<void>();
        count++;
        final res = req.response;
        res.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        await handler(res);
        await res.close();
      });
    }

    test('分享标题使用独立无工具请求，仅计入会话，重读后仍可核对成本', () async {
      final thread = Thread(g.url)
        ..turns.add(
          Turn('private question', g.model)
            ..answer = 'private history'
            ..finish(),
        );
      final turn = thread.turns.single;
      late Json body;
      server.listen((req) async {
        count++;
        body = jsonDecode(await utf8.decoder.bind(req).join());
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        req.response.add(
          utf8.encode(sdkReply('chat', g.model, answer: '{"t":"测试回复"}')),
        );
        await req.response.close();
      });
      final gateway = Gateway.from({
        ...g.toJson(),
        'prompt': 'private prompt',
        'rates': {
          g.model: [1, 2, 0],
        },
      });
      ledger.setBook(Book([gateway]));
      ledger.trackHistory(thread);
      final title = await generateDocumentTitle(
        Ask(ledger),
        gateway,
        '${'一' * 600}excluded',
        thread: thread,
        turnId: turn.id,
      );
      expect(title, '测试回复');
      expect(body['messages'], hasLength(2));
      expect(body['messages'][1]['content'], '一' * 600);
      expect(body['max_completion_tokens'] ?? body['max_tokens'], 64);
      expect(count, 1);
      expect(body['messages'][0]['role'], 'system');
      expect(body.containsKey('tools'), isFalse);
      expect(body.containsKey('tool_choice'), isFalse);
      expect(body.containsKey('parallel_tool_calls'), isFalse);
      expect(jsonEncode(body), isNot(contains('private')));
      expect(jsonEncode(body), isNot(contains('excluded')));
      expect(jsonEncode(body), contains('文件名'));
      expect(ledger.forReply(turn.id), isEmpty);
      final again = Ledger(ledger.vault)..setBook(Book([gateway]));
      await again.load();
      final row = again.forSession(thread.id).single;
      expect(row.isTitle, isTrue);
      expect(row.attemptId, isNull);
      final table = const LineSplitter().convert(usageTable([row]));
      final column = table.first.split('\t').indexOf('标题生成');
      expect(table.last.split('\t')[column], 'true');
      expect(row.total, 7);
      expect(row.cost, closeTo(.000010, 1e-12));
      expect(again.forReply(turn.id), isEmpty);
      expect(turn.usage, isEmpty);
      final preview = await TraceStore.from(
        ledger.vault,
      )!.preview(thread, again.rows, requestId: row.id);
      expect(preview.requests, 1);
      expect(preview.missing, 0);
      expect(preview.missingUsage, 0);
      expect(preview.incomplete, 0);
      final log = preview.files.values.single;
      expect(log, contains('"mode":"ask"'));
      expect(log, contains('"purpose":"document_title"'));
      for (final forbidden in [
        'private',
        'task_started',
        'task_complete',
        'response_item',
        '一一一',
      ]) {
        expect(log, isNot(contains(forbidden)));
      }
    });
    for (final (provider, protocol, model) in [
      ('OpenAI', 'responses', defaultModel),
      ('Anthropic', 'anthropic', 'claude-sonnet-4-6'),
      ('Gemini', 'gemini', 'gemini-4-carbon'),
    ]) {
      test('Ask $protocol 关闭工具和历史，日志只记录标题结果与用量', () async {
        final target = Gateway(
          provider: provider,
          protocol: protocol,
          model: model,
          url: g.url,
          key: g.key,
          prompt: 'private persona',
          reasoning: {model: protocol == 'responses' ? 'persistent' : 'high'},
        );
        final thread = Thread(g.url);
        final requests = <Json>[];
        server.listen((req) async {
          requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          req.response.add(
            utf8.encode(sdkReply(protocol, model, answer: '{"t":"短标题"}')),
          );
          await req.response.close();
        });
        expect(
          await generateDocumentTitle(
            Ask(ledger),
            target,
            '示例正文',
            thread: thread,
            turnId: 'turn',
          ),
          '短标题',
        );
        final body = requests.single;
        switch (protocol) {
          case 'responses':
            expect(body['input'], hasLength(1));
            expect(body['input'].single['role'], 'user');
            expect(body['instructions'], contains('文件名'));
            expect(body['reasoning'], {'effort': 'low'});
            expect(body['text'], isNull);
            expect(body['max_output_tokens'], 256);
          case 'anthropic':
            expect(body['messages'], hasLength(1));
            expect(body['output_config'], {'effort': 'low'});
            expect(body['max_tokens'], 256);
          case 'gemini':
            expect(body['contents'], hasLength(1));
            expect(body['generationConfig']['thinkingConfig'], {
              'thinkingLevel': 'LOW',
            });
            expect(body['generationConfig']['maxOutputTokens'], 256);
        }
        final json = jsonEncode(body);
        expect(json, contains('示例正文'));
        expect(json, contains('文件名'));
        expect(json, isNot(contains('private')));
        for (final key in [
          'tools',
          'tool_choice',
          'parallel_tool_calls',
          'toolConfig',
          'previous_response_id',
          'prompt_cache_key',
          'include',
        ]) {
          expect(body.containsKey(key), isFalse, reason: key);
        }
        final store = TraceStore.from(ledger.vault)!;
        expect(await store.read(thread.id), hasLength(1));
        final disk = Ledger(ledger.vault);
        await disk.load();
        final row = disk.forSession(thread.id).single;
        expect(row.total, 7);
        expect(row.isTitle, isTrue);
        final preview = await store.preview(
          thread,
          disk.rows,
          requestId: row.id,
        );
        expect(preview.files.values.single, contains('短标题'));
        expect(preview.files.values.single, isNot(contains('示例正文')));
        expect(preview.missingUsage, 0);
      });
    }
    test('Ask 错误 JSON 保留账单，手动重试独立计费，超预算不发送', () async {
      final thread = Thread(g.url);
      final target = Gateway.from({
        ...g.toJson(),
        'rates': {
          g.model: [1, 2, 0],
        },
      });
      ledger.setBook(Book([target]));
      serve(
        (res) => res.add(
          utf8.encode(
            sdkReply(
              'chat',
              g.model,
              answer: count == 1 ? 'bad' : '{"t":"成功"}',
            ),
          ),
        ),
      );
      Future<String> ask() => generateDocumentTitle(
        Ask(ledger),
        target,
        '示例正文',
        thread: thread,
        turnId: 'turn',
      );
      await expectLater(ask(), throwsFormatException);
      expect(count, 1);
      expect(ledger.rows.single.state, '失败');
      expect(ledger.rows.single.total, 7);
      expect(await ask(), '成功');
      expect(count, 2);
      final disk = Ledger(ledger.vault)..setBook(Book([target]));
      await disk.load();
      expect(disk.rows.map((r) => r.id).toSet(), hasLength(2));
      expect(disk.forReply('turn'), isEmpty);
      final store = TraceStore.from(ledger.vault)!;
      final details = await store.read(thread.id);
      expect(details, hasLength(2));
      expect(details.first['reason'], 'invalid_json');
      expect(details.last['result'], '成功');
      final events = await (ledger.vault as FileVault).log.read(thread.id);
      final info = events.lastWhere(
        (e) => e['payload']['type'] == 'token_count',
      )['payload']['info'];
      expect(info['last_token_usage']['total_tokens'], 7);
      expect(info['total_token_usage']['total_tokens'], 14);
      await ledger.saveBudget(const CostBudget(turn: 0.000020));
      await expectLater(ask(), throwsA(isA<BudgetExceeded>()));
      expect(count, 2);
      expect(ledger.rows, hasLength(2));
    });
    test('Ask 503 不重试，保留未知用量和请求详情', () async {
      final thread = Thread(g.url);
      serve((res) {
        res.statusCode = 503;
      });
      await expectLater(
        generateDocumentTitle(
          Ask(ledger),
          g,
          '正文',
          thread: thread,
          turnId: 'turn',
        ),
        throwsA(isA<Problem>()),
      );
      expect(count, 1);
      expect(ledger.rows.single.state, '失败');
      expect(ledger.rows.single.total, isNull);
      final details = await TraceStore.from(ledger.vault)!.read(thread.id);
      expect(details.single['status'], 503);
    });
    test('Ask 发送后超时停止，保留本次请求且不补发', () async {
      final thread = Thread(g.url);
      final request = Ask(ledger);
      final received = Completer<void>();
      server.listen((req) async {
        await req.drain<void>();
        count++;
        received.complete();
      });
      final result = generateDocumentTitle(
        request,
        g,
        '正文',
        thread: thread,
        turnId: 'turn',
      );
      await received.future.timeout(const Duration(seconds: 5));
      request.stop(timeout: true);
      expect(await result.timeout(const Duration(seconds: 5)), isEmpty);
      expect(count, 1);
      final again = Ledger(ledger.vault);
      await again.load();
      expect(again.rows.single.state, '已停止');
      expect(again.rows.single.total, isNull);
      final details = await TraceStore.from(ledger.vault)!.read(thread.id);
      expect(details.single['reason'], 'timeout');
    });
    test('Ask 清空日志后迟到的用量和标题不能重建日志', () async {
      final thread = Thread(g.url);
      final trace = TraceStore.from(ledger.vault)!;
      final received = Completer<void>();
      final resume = Completer<void>();
      serve((res) async {
        received.complete();
        await resume.future;
        res.add(utf8.encode(sdkReply('chat', g.model, answer: '{"t":"迟到标题"}')));
      });
      final result = generateDocumentTitle(
        Ask(ledger),
        g,
        '正文',
        thread: thread,
        turnId: 'turn',
      );
      await received.future.timeout(const Duration(seconds: 5));
      await ledger.clearSession(thread.id, () => trace.clear(thread.id));
      resume.complete();
      expect(await result, '迟到标题');
      await trace.flush();
      expect(ledger.rows, isEmpty);
      expect(await ledger.vault.loadRows(), isEmpty);
      expect(await trace.read(thread.id), isEmpty);
    });
    test('Ask 混合账单只计入原会话，详情脱敏且不拼入聊天消息', () async {
      final thread = Thread(g.url);
      final turn = Turn('原始问题', 'chat-model')
        ..answer = '原始回答'
        ..finish();
      thread.turns.add(turn);
      ledger.trackHistory(thread);
      final main = Meter(
        g.choose('chat-model'),
        false,
        sessionId: thread.id,
        turnId: turn.id,
        attemptId: turn.current.id,
      );
      main.raw({'input_tokens': 8, 'output_tokens': 4, 'total_tokens': 12});
      await ledger.add(main.finish('成功'));
      final target = Gateway.from({
        ...g.toJson(),
        'id': 'title-service',
        'key': 'private-credential',
      });
      serve(
        (res) => res.add(
          utf8.encode(
            sdkReply('chat', g.model, answer: '{"t":"private-credential"}'),
          ),
        ),
      );
      await generateDocumentTitle(
        Ask(ledger),
        target,
        turn.current.answer,
        thread: thread,
        turnId: turn.id,
      );
      final again = Ledger(ledger.vault);
      await again.load();
      expect(again.rows, hasLength(2));
      expect(
        again.forSession(thread.id).map((row) => row.total),
        unorderedEquals([12, 7]),
      );
      expect(again.forReply(turn.id).single.id, main.id);
      expect(turn.usage.single['id'], main.id);
      final titleRow = again.rows.singleWhere((row) => row.isTitle);
      expect(titleRow.data['providerId'], 'title-service');
      final store = TraceStore.from(ledger.vault)!;
      final preview = await store.preview(thread, again.rows);
      final log = preview.files.values.single;
      expect(log, isNot(contains('private-credential')));
      expect('原始回答'.allMatches(log), hasLength(1));
      expect(log, contains('"total_tokens":19'));
      expect((await store.read(thread.id)).single['result'], '[已脱敏]');
    });
    test('Ask 发送前撤回，不留进行中流水', () async {
      final thread = Thread(g.url);
      final request = Ask(ledger);
      ledger.addListener(() {
        if (ledger.rows.isNotEmpty) request.stop();
      });
      serve((_) {});
      expect(
        await generateDocumentTitle(
          request,
          g,
          '正文',
          thread: thread,
          turnId: 'turn',
        ),
        isEmpty,
      );
      expect(count, 0);
      expect(ledger.rows, isEmpty);
      expect(await ledger.vault.loadRows(), isEmpty);
      expect(await TraceStore.from(ledger.vault)!.read(thread.id), isEmpty);
    });
    test('Ask 单次请求收到意外工具调用时不执行或续调', () async {
      final thread = Thread(g.url);
      serve((res) {
        final chunk = {
          'id': 'chatcmpl-demo',
          'created': 1700000000,
          'model': g.model,
          'object': 'chat.completion.chunk',
          'choices': [
            {
              'index': 0,
              'delta': {
                'role': 'assistant',
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'type': 'function',
                    'function': {'name': 'local_time', 'arguments': '{}'},
                  },
                ],
              },
              'finish_reason': 'tool_calls',
            },
          ],
          'usage': {
            'prompt_tokens': 4,
            'completion_tokens': 3,
            'total_tokens': 7,
          },
        };
        res.write('data: ${jsonEncode(chunk)}\n\ndata: [DONE]\n\n');
      });
      await expectLater(
        generateDocumentTitle(
          Ask(ledger),
          g,
          '正文',
          thread: thread,
          turnId: 'turn',
        ),
        throwsA(isA<Problem>()),
      );
      expect(count, 1);
      expect(ledger.rows.single.total, 7);
      expect(ledger.rows.single.state, '失败');
    });
  }, skip: Platform.environment['LUMA_TEST_AIMUX'] != '1');
}
