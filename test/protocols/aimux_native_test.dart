import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';
import 'package:luma_agent/transport.dart';

void main() {
  for (final anthropic in [true, false]) {
    final protocol = anthropic ? 'anthropic' : 'gemini';
    final header = anthropic ? 'x-api-key' : 'x-goog-api-key';
    final model = anthropic ? 'claude-sonnet-5-5' : 'gemini-4-carbon';
    final path = anthropic
        ? '/messages'
        : '/models/$model:streamGenerateContent?alt=sse';

    test('AIMux $protocol authenticates a single fixed native endpoint', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final g = Gateway(
        provider: anthropic ? 'Anthropic' : 'Gemini',
        protocol: protocol,
        url: 'http://127.0.0.1:${upstream.port}/custom/v1',
        key: 'synthetic-upstream',
        apiTools: const [],
        tools: false,
        model: model,
      );
      final transport = await Transport.open(g);
      addTearDown(transport.close);
      final state = StreamState(Meter(g, false), ToolActivity((_) {}), 0);
      transport.begin(state, test: false);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      var count = 0;
      late Json payload;
      late HttpHeaders headers;
      late Uri uri;
      upstream.listen((r) async {
        count++;
        headers = r.headers;
        uri = r.uri;
        payload = jsonDecode(await utf8.decoder.bind(r).join());
        if (anthropic) {
          r.response.write(
            'data: {"type":"message_start","message":{"id":"msg_123","usage":{"input_tokens":4,"output_tokens":0}}}\n\n'
            'data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"},"usage":{"output_tokens":3}}\n\n'
            'data: {"type":"message_stop"}\n\n',
          );
        } else {
          r.response.write(
            'data: {"candidates":[{"finishReason":"MAX_TOKENS"}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":3,"totalTokenCount":7}}\n\n',
          );
        }
        await r.response.close();
      });
      Future<int> send(String suffix, String key) async {
        final req = await client.postUrl(Uri.parse(transport.url + suffix));
        req.headers.set(header, key);
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            if (anthropic) ...{
              'model': model,
              'stream': true,
              'messages': [
                {'role': 'user', 'content': '测试'},
              ],
            } else
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': '测试'},
                  ],
                },
              ],
          }),
        );
        final response = await req.close().timeout(const Duration(seconds: 3));
        await response.drain<void>().timeout(const Duration(seconds: 3));
        return response.statusCode;
      }

      expect(await send('/wrong', transport.token), 403);
      expect(await send(path, 'incorrect'), 403);
      expect(await send(path, transport.token), 200);
      expect(await send(path, transport.token), 403);
      expect(count, 1);
      expect(uri.toString(), '/custom/v1$path');
      expect(headers.value(header), 'synthetic-upstream');
      expect(headers.value('authorization'), isNull);
      if (anthropic) {
        expect(headers.value('anthropic-version'), '2023-06-01');
        expect(payload['max_tokens'], g.outputBudget);
        expect(payload['messages'].single['content'], '测试');
      } else {
        expect(payload['generationConfig']['maxOutputTokens'], g.outputBudget);
        expect(payload['contents'].single['parts'].single['text'], '测试');
      }
      expect(payload.containsKey('max_completion_tokens'), isFalse);
      expect(payload.containsKey('reasoning_effort'), isFalse);
      expect(state.failure?.code, 'length');
      expect(state.meter.total, 7);
    });
  }
}
