import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  test('旧配置使用默认等待和重试策略，拒绝越界值', () {
    final raw = const Gateway().toJson();
    raw.remove('streamIdleTimeoutSeconds');
    raw.remove('requestMaxRetries');
    raw.remove('streamMaxRetries');
    final gateway = Gateway.from(raw).toJson();
    expect(gateway['streamIdleTimeoutSeconds'], 300);
    expect(gateway['requestMaxRetries'], 5);
    expect(gateway['streamMaxRetries'], 5);
    for (final (field, value) in [
      ('streamIdleTimeoutSeconds', 29),
      ('requestMaxRetries', 11),
      ('streamMaxRetries', -1),
    ]) {
      expect(
        () => parseConfig({
          'items': [
            {...raw, field: value},
          ],
          'index': 0,
        }),
        throwsFormatException,
      );
    }
  });

  group('连接恢复', () {
    late HttpServer server;
    late Agent agent;
    late Ledger ledger;
    late Gateway g;
    late StringBuffer output;
    var count = 0;
    setUp(() async {
      count = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = await Directory.systemTemp.createTemp('connection-test-');
      addTearDown(() => dir.delete(recursive: true));
      ledger = Ledger(FileVault(dir));
      agent = Agent(ledger);
      output = StringBuffer();
      g = Gateway(
        protocol: 'chat',
        model: 'gpt-4o-mini',
        url: 'http://127.0.0.1:${server.port}/v1',
        key: 'test',
        tools: false,
        apiTools: const [],
      );
    });
    tearDown(() async {
      agent.stop();
      await server.close(force: true);
    });
    Future<void> send() => agent.run(
      g,
      [
        {'role': 'user', 'content': '测试'},
      ],
      output.write,
      (_) {},
    );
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

    void success(HttpResponse res) =>
        res.add(utf8.encode(sdkReply('chat', g.model)));
    test('无法建立连接时立即提示，关闭自动重试时只发一次', () async {
      await server.close(force: true);
      g = Gateway.from({...g.toJson(), 'requestMaxRetries': 0});
      await expectLater(
        send(),
        throwsA(
          isA<Problem>().having((e) => e.message, '原因', contains('无法连接')),
        ),
      );
      expect(ledger.rows.single.state, '失败');
    });
    test('临时限流时按 Retry-After 重新请求', () async {
      final status = <String?>[];
      agent.onConnection = status.add;
      serve((res) {
        if (count == 1) {
          res.statusCode = 429;
          res.headers.set('retry-after', '0');
          res.write(
            '{"error":{"type":"rate_limit_exceeded","message":"synthetic-secret"}}',
          );
        } else {
          success(res);
        }
      });
      await send();
      expect(
        status.first,
        allOf(
          contains('429'),
          contains('重试 1/5'),
          isNot(contains('synthetic-secret')),
        ),
      );
      expect(count, 2);
    });
    test('连接测试不自动重试', () async {
      serve((res) {
        res.statusCode = 503;
      });
      await expectLater(
        agent.run(
          g,
          [
            {'role': 'user', 'content': '测试'},
          ],
          output.write,
          (_) {},
          test: true,
        ),
        throwsA(isA<Problem>()),
      );
      expect(count, 1);
    });
    test('空流后按流式配置重连，显示失败与恢复', () async {
      final messages = <String?>[];
      agent.onConnection = messages.add;
      g = Gateway.from({
        ...g.toJson(),
        'requestMaxRetries': 0,
        'streamMaxRetries': 1,
      });
      serve((res) {
        if (count == 1) {
          res.write(': ping\n\n');
        } else {
          success(res);
        }
      });
      await send();
      expect(count, 2);
      expect(messages.first, contains('重连 1/1'));
      expect(messages.last, '已重新连接');
    });
    test('收到部分正文后保留，禁止自动重放', () async {
      serve((res) {
        res.write(
          'data: {"id":"a","object":"chat.completion.chunk","created":1,"model":"gpt-4o-mini","choices":[{"index":0,"delta":{"content":"partial"},"finish_reason":null}]}\n\n',
        );
      });
      await expectLater(
        send(),
        throwsA(
          isA<Problem>().having((e) => e.message, 'message', contains('保留')),
        ),
      );
      expect(output.toString(), 'partial');
      expect(count, 1);
    });
    test('401 不重试且不回显凭据', () async {
      serve((res) {
        res.statusCode = 401;
        res.write('secret');
      });
      await expectLater(
        send(),
        throwsA(
          isA<Problem>().having(
            (e) => e.message,
            'message',
            allOf(contains('鉴权失败'), isNot(contains('secret'))),
          ),
        ),
      );
      expect(count, 1);
    });
    test('限流退避中停止，取消后续请求', () async {
      final ready = Completer<String>();
      agent.onConnection = (s) {
        if (!ready.isCompleted) ready.complete(s!);
      };
      serve((res) {
        res.statusCode = 429;
        res.headers.set('Retry-After', '60');
      });
      final run = send();
      expect(
        await ready.future.timeout(const Duration(seconds: 4)),
        contains('60 秒'),
      );
      agent.stop();
      await run.timeout(const Duration(seconds: 2));
      expect(count, 1);
      expect(ledger.rows.single.state, '失败');
    });
    test('默认重试五次后结束', () async {
      serve((res) {
        res.statusCode = 503;
        res.headers.set('Retry-After', '0');
      });
      await expectLater(
        send(),
        throwsA(
          isA<Problem>().having(
            (e) => e.message,
            'message',
            contains('已重试 5 次'),
          ),
        ),
      );
      expect(count, 6);
      expect(ledger.rows, hasLength(6));
    });
    test('真实 SDK 静默超时后能重新发起请求', () async {
      g = Gateway.from({
        ...g.toJson(),
        'streamIdleTimeoutSeconds': 30,
        'streamMaxRetries': 1,
      });
      final recovered = Completer<void>();
      serve((res) async {
        if (count == 1) {
          res.bufferOutput = false;
          res.write(': keep-alive\n\n');
          await res.flush();
          await recovered.future;
        } else {
          recovered.complete();
          success(res);
        }
      });
      final clock = Stopwatch()..start();
      await send();
      expect(clock.elapsed.inSeconds, greaterThanOrEqualTo(30));
      expect(count, 2);
      expect(output.toString(), '测试回复');
    }, timeout: const Timeout(Duration(seconds: 50)));
    test('真实 SDK 收到 SSE 后重新计时，允许总生成超过上限', () async {
      g = Gateway.from({
        ...g.toJson(),
        'streamIdleTimeoutSeconds': 30,
        'streamMaxRetries': 0,
      });
      serve((res) async {
        res.bufferOutput = false;
        final chunks = sdkReply('chat', g.model).split('\n\n');
        await Future<void>.delayed(const Duration(seconds: 17));
        res.add(utf8.encode('${chunks.first}\n\n'));
        await res.flush();
        await Future<void>.delayed(const Duration(seconds: 17));
        res.add(utf8.encode(chunks.skip(1).join('\n\n')));
      });
      await send();
      expect(output.toString(), '测试回复');
      expect(count, 1);
    }, timeout: const Timeout(Duration(seconds: 50)));
    test('503 后重试，每次独立计量', () async {
      serve((res) {
        if (count == 1) {
          res.statusCode = 503;
        } else {
          success(res);
        }
      });
      await send();
      expect(count, 2);
      expect(output.toString(), '测试回复');
      expect(ledger.rows.map((r) => r.state), unorderedEquals(['成功', '失败']));
    });
  }, skip: Platform.environment['LUMA_TEST_AIMUX'] != '1');
}
