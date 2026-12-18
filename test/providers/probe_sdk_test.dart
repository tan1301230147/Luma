import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/providers/probes.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

import '../protocols/aimux_sdk_test.dart' show sdkReply;

void main() {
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
