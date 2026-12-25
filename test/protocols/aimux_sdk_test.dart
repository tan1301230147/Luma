import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

/// Exercises the native library, Dart stream bridge and the real provider
/// codecs. Only the remote endpoint is replaced by a loopback HTTP server.
void main() {
  final sdkAvailable = Platform.environment['LUMA_TEST_AIMUX'] == '1';
  for (final (provider, protocol, model, path) in [
    ('OpenAI', 'chat', 'gpt-4o-mini', '/chat/completions'),
    ('OpenAI', 'responses', 'gpt-4o-mini', '/responses'),
    ('Anthropic', 'anthropic', 'claude-sonnet-4-6', '/messages'),
    (
      'Gemini',
      'gemini',
      'gemini-4-carbon',
      '/models/gemini-4-carbon:streamGenerateContent?alt=sse',
    ),
  ]) {
    test(
      'AIMux SDK $protocol streams text, authenticates and accounts',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('luma-sdk-test-');
        addTearDown(() => dir.delete(recursive: true));
        final ledger = Ledger(FileVault(dir));
        final requests = <Json>[];
        late Uri uri;
        late HttpHeaders headers;
        server.listen((req) async {
          requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
          uri = req.uri;
          headers = req.headers;
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          req.response.headers.set('x-request-id', 'req_1');
          req.response.add(utf8.encode(sdkReply(protocol, model)));
          await req.response.close();
        });
        final gateway = Gateway(
          provider: provider,
          protocol: protocol,
          model: model,
          url: 'http://127.0.0.1:${server.port}/v1',
          key: 'synthetic-upstream',
          tools: false,
          apiTools: const [],
        );
        final agent = Agent(ledger);
        addTearDown(agent.stop);
        final output = StringBuffer();
        await agent
            .run(
              gateway,
              [
                {'role': 'user', 'content': '合成测试'},
              ],
              output.write,
              (_) {},
            )
            .timeout(const Duration(seconds: 15));
        expect(uri.toString(), '/v1$path');
        final header = switch (protocol) {
          'gemini' => 'x-goog-api-key',
          'anthropic' => 'x-api-key',
          _ => 'authorization',
        };
        expect(
          headers.value(header),
          header == 'authorization'
              ? 'Bearer synthetic-upstream'
              : 'synthetic-upstream',
        );
        expect(jsonEncode(requests.single), contains('合成测试'));
        expect(output.toString(), '测试回复');
        final row = ledger.rows.single;
        expect(row.state, '成功');
        expect(row.total, 7);
        expect(row.data['requestId'], 'req_1');
      },
      skip: sdkAvailable
          ? false
          : 'Requires the native AIMux test libraries (LUMA_TEST_AIMUX=1)',
    );
  }
}

String sdkReply(String protocol, String model, {String answer = '测试回复'}) {
  final text = StringBuffer();
  void frame(Json data) {
    if (data['type'] != null) text.writeln('event: ${data['type']}');
    text.writeln('data: ${jsonEncode(data)}\n');
  }

  switch (protocol) {
    case 'chat':
      for (final finish in [false, true]) {
        frame({
          'id': 'chatcmpl-demo',
          'created': 1700000000,
          'object': 'chat.completion.chunk',
          'model': model,
          'choices': [
            {
              'index': 0,
              'delta': finish ? {} : {'role': 'assistant', 'content': answer},
              'finish_reason': finish ? 'stop' : null,
            },
          ],
          if (finish)
            'usage': {
              'prompt_tokens': 4,
              'completion_tokens': 3,
              'total_tokens': 7,
            },
        });
      }
      text.writeln('data: [DONE]\n');
    case 'responses':
      final message = {
        'id': 'msg_1',
        'type': 'message',
        'status': 'in_progress',
        'role': 'assistant',
        'content': [],
      };
      final response = {
        'id': 'resp_1',
        'object': 'response',
        'created_at': 1700000000,
        'model': model,
        'status': 'in_progress',
        'output': [],
      };
      var sequence = 0;
      void send(String type, Json data) =>
          frame({'type': type, 'sequence_number': sequence++, ...data});
      send('response.created', {'response': response});
      send('response.output_item.added', {'output_index': 0, 'item': message});
      final part = {'type': 'output_text', 'annotations': [], 'text': ''};
      const at = {'output_index': 0, 'item_id': 'msg_1', 'content_index': 0};
      send('response.content_part.added', {...at, 'part': part});
      send('response.output_text.delta', {...at, 'delta': answer});
      send('response.output_text.done', {...at, 'text': answer});
      part['text'] = answer;
      send('response.content_part.done', {...at, 'part': part});
      message.addAll({
        'status': 'completed',
        'content': [part],
      });
      send('response.output_item.done', {'output_index': 0, 'item': message});
      send('response.completed', {
        'response': {
          ...response,
          'status': 'completed',
          'output': [message],
          'usage': {'input_tokens': 4, 'output_tokens': 3, 'total_tokens': 7},
        },
      });
    case 'anthropic':
      frame({
        'type': 'message_start',
        'message': {
          'id': 'msg_test',
          'type': 'message',
          'role': 'assistant',
          'model': model,
          'content': [],
          'stop_reason': null,
          'stop_sequence': null,
          'usage': {'input_tokens': 4, 'output_tokens': 0},
        },
      });
      frame({
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      });
      frame({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': answer},
      });
      frame({'type': 'content_block_stop', 'index': 0});
      frame({
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn', 'stop_sequence': null},
        'usage': {'output_tokens': 3},
      });
      frame({'type': 'message_stop'});
    case 'gemini':
      frame({
        'candidates': [
          {
            'index': 0,
            'content': {
              'role': 'model',
              'parts': [
                {'text': answer},
              ],
            },
            'finishReason': 'STOP',
          },
        ],
        'modelVersion': model,
        'responseId': 'demo',
        'usageMetadata': {
          'promptTokenCount': 4,
          'candidatesTokenCount': 3,
          'totalTokenCount': 7,
        },
      });
  }
  return text.toString();
}
