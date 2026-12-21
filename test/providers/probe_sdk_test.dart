import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/providers/probes.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

import '../protocols/aimux_sdk_test.dart' show sdkReply;
import '../protocols/aimux_tools_test.dart' show sdkCall;

void main() {
  test('连接鉴权失败后不自动重发，手动修正密钥再测试可收到回复', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final dir = await Directory.systemTemp.createTemp('connection-retry-');
    addTearDown(() => dir.delete(recursive: true));
    final ledger = Ledger(FileVault(dir));
    addTearDown(ledger.dispose);
    final keys = <String?>[];
    server.listen((request) async {
      keys.add(request.headers.value('authorization'));
      await request.drain<void>();
      final response = request.response;
      if (keys.last == 'Bearer corrected') {
        response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        response.add(utf8.encode(sdkReply('chat', 'demo')));
      } else {
        response.statusCode = HttpStatus.unauthorized;
        response.headers.contentType = ContentType.json;
        response.write('{"error":{"message":"invalid API key"}}');
      }
      await response.close();
    });
    Future<String> connect(String key) {
      final g = Gateway(
        provider: '自定义',
        protocol: 'chat',
        model: 'demo',
        url: 'http://127.0.0.1:${server.port}/v1',
        key: key,
      );
      return CapabilityProbe(
        g,
        Agent(ledger),
      ).run('connection').timeout(const Duration(seconds: 10));
    }

    await expectLater(
      connect('wrong'),
      throwsA(predicate<Object>((e) => describe(e).contains('鉴权失败'))),
    );
    expect(keys, ['Bearer wrong']);
    expect(await connect('corrected'), '已收到模型回复');
    expect(keys, ['Bearer wrong', 'Bearer corrected']);
  }, skip: Platform.environment['LUMA_TEST_AIMUX'] != '1');

  test(
    'AIMux function probe returns paired synthetic output in isolation',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final dir = await Directory.systemTemp.createTemp('function-probe-');
      addTearDown(() => dir.delete(recursive: true));
      final ledger = Ledger(FileVault(dir));
      final gateway = Gateway(
        url: 'http://127.0.0.1:${server.port}/v1',
        key: 'synthetic',
        prompt: 'private instructions',
        modelOptions: const {defaultModel: ModelOptions(outputBudget: 512)},
      );
      final requests = <Json>[];
      server.listen((req) async {
        requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
        final reply = requests.length == 1
            ? sdkCall(
                'responses',
                defaultModel,
                name: 'calculate',
                arguments: jsonEncode({'expression': '137*29'}),
              )
            : sdkReply('responses', defaultModel).replaceAll('测试回复', '3973');
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        req.response.add(utf8.encode(reply));
        await req.response.close();
      });
      final probe = CapabilityProbe(gateway, Agent(ledger));
      expect(
        await probe.run('function').timeout(const Duration(seconds: 10)),
        '测试通过',
      );
      expect(requests, hasLength(2));
      expect(requests.first['tools'].single['name'], 'calculate');
      for (final body in requests) {
        expect(body['reasoning']?['summary'], isNull);
        expect(body['max_output_tokens'], 512);
        for (final excluded in [
          'local_time',
          'skill_python',
          'web_search',
          'tool_search',
          'private instructions',
        ]) {
          expect(jsonEncode(body), isNot(contains(excluded)));
        }
      }
      final result = requests.last['input'].last;
      expect(result['type'], 'function_call_output');
      expect(result['call_id'], 'call_one');
      expect(result['output'], '3973');
      expect(ledger.rows.map((row) => row.data['test']), [true, true]);
    },
    skip: Platform.environment['LUMA_TEST_AIMUX'] != '1',
  );
  for (final (provider, protocol, model) in [
    ('OpenAI', 'responses', defaultModel),
    ('OpenAI', 'chat', 'gpt-4o-mini'),
    ('Anthropic', 'anthropic', 'claude-sonnet-5-5'),
    ('Gemini', 'gemini', 'gemini-4-carbon'),
  ]) {
    test(
      'Native $protocol synthetic probes limit output and record test usage',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('provider-probe-');
        addTearDown(() => dir.delete(recursive: true));
        final ledger = Ledger(FileVault(dir));
        final gateway = Gateway(
          provider: provider,
          protocol: protocol,
          model: model,
          models: [model],
          url: 'http://127.0.0.1:${server.port}/v1',
          key: 'example',
          prompt: 'private user instructions',
        );
        final requests = <Json>[];
        server.listen((req) async {
          requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          req.response.add(
            utf8.encode(
              sdkReply(protocol, model).replaceAll('测试回复', 'green red blue'),
            ),
          );
          await req.response.close();
        });
        for (final type in ['image', 'connection']) {
          final response = await CapabilityProbe(
            gateway,
            Agent(ledger),
          ).run(type).timeout(const Duration(seconds: 10));
          expect(response, type == 'image' ? '测试通过' : '已收到模型回复');
          final body = requests.last;
          expect(
            jsonEncode(body),
            isNot(contains('private user instructions')),
          );
          expect(body, isNot(contains('tools')));
          final cap = switch (protocol) {
            'responses' => body['max_output_tokens'],
            'anthropic' => body['max_tokens'],
            'gemini' => body['generationConfig']?['maxOutputTokens'],
            _ => body['max_completion_tokens'],
          };
          expect(cap, 1024, reason: type);
        }
        expect(requests.length, 2);
        expect(ledger.rows.map((row) => row.data['test']), [true, true]);
      },
      skip: Platform.environment['LUMA_TEST_AIMUX'] == '1'
          ? false
          : 'Requires the native AIMux test libraries (LUMA_TEST_AIMUX=1)',
    );
  }
}
