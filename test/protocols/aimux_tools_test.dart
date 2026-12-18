import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  for (final (provider, protocol, model) in [
    ('OpenAI', 'chat', 'gpt-4o-mini'),
    ('OpenAI', 'responses', 'gpt-4o-mini'),
    ('Anthropic', 'anthropic', 'claude-sonnet-4-6'),
    ('Gemini', 'gemini', 'gemini-4-carbon'),
  ]) {
    test(
      'AIMux SDK $protocol replays a signed call and pairs its result',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('luma-sdk-tools-');
        addTearDown(() => dir.delete(recursive: true));
        final ledger = Ledger(FileVault(dir));
        final requests = <Json>[];
        server.listen((req) async {
          requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
          req.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          final reply = requests.length == 1
              ? _call(protocol, model)
              : sdkReply(protocol, model);
          req.response.add(utf8.encode(reply));
          await req.response.close();
        });
        final gateway = Gateway(
          provider: provider,
          protocol: protocol,
          model: model,
          url: 'http://127.0.0.1:${server.port}/v1',
          key: 'synthetic-upstream',
          apiTools: const [],
        );
        final agent = Agent(ledger);
        addTearDown(agent.stop);
        final output = StringBuffer();
        final notes = <String>[];
        await agent
            .run(
              gateway,
              [
                {'role': 'user', 'content': '合成测试'},
              ],
              output.write,
              notes.add,
              sessionId: 's',
              turnId: 't',
              attemptId: 'a',
            )
            .timeout(const Duration(seconds: 15));
        expect(output.toString(), '测试回复');
        expect(notes, hasLength(1));
        expect(requests, hasLength(2));
        expect(jsonEncode(requests.first), contains('local_time'));
        final replay = jsonEncode(requests.last);
        if (protocol == 'gemini') {
          expect(replay, contains('functionResponse'));
          expect(replay, contains('opaque-signature'));
        } else {
          expect(replay, contains('call_one'));
          if (protocol == 'anthropic') {
            expect(replay, contains('opaque-signature'));
          }
        }
        expect(ledger.rows.map((r) => r.state), ['成功', '成功']);
        expect(ledger.rows.map((r) => r.data['attemptId']), ['a', 'a']);
        expect(ledger.rows.map((r) => r.data['id']).toSet(), hasLength(2));
        expect(
          ledger.rows.map((r) => r.data).toString(),
          isNot(contains('opaque-signature')),
        );
      },
      skip: Platform.environment['LUMA_TEST_AIMUX'] == '1'
          ? false
          : 'Requires native AIMux libraries (LUMA_TEST_AIMUX=1)',
    );
  }
}

String _call(String protocol, String model) {
  final frames = StringBuffer();
  void frame(Json data) {
    if (data['type'] != null) frames.writeln('event: ${data['type']}');
    frames.writeln('data: ${jsonEncode(data)}\n');
  }

  switch (protocol) {
    case 'chat':
      for (final done in [false, true]) {
        frame({
          'id': 'chatcmpl-tool',
          'created': 1700000000,
          'object': 'chat.completion.chunk',
          'model': model,
          'choices': [
            {
              'index': 0,
              'delta': done
                  ? {}
                  : {
                      'role': 'assistant',
                      'tool_calls': [
                        {
                          'index': 0,
                          'id': 'call_one',
                          'type': 'function',
                          'function': {'name': 'local_time', 'arguments': '{}'},
                        },
                      ],
                    },
              'finish_reason': done ? 'tool_calls' : null,
            },
          ],
        });
      }
      frames.writeln('data: [DONE]\n');
    case 'responses':
      final response = {
        'id': 'resp_tool',
        'object': 'response',
        'created_at': 1700000000,
        'model': model,
        'status': 'in_progress',
        'output': [],
      };
      const item = {
        'type': 'function_call',
        'id': 'fc_1',
        'call_id': 'call_one',
        'name': 'local_time',
        'status': 'completed',
        'arguments': '{}',
      };
      frame({
        'type': 'response.created',
        'sequence_number': 0,
        'response': response,
      });
      frame({
        'type': 'response.output_item.added',
        'sequence_number': 1,
        'output_index': 0,
        'item': {...item, 'status': 'in_progress', 'arguments': ''},
      });
      frame({
        'type': 'response.function_call_arguments.delta',
        'sequence_number': 2,
        'item_id': 'fc_1',
        'output_index': 0,
        'delta': '{}',
      });
      frame({
        'type': 'response.function_call_arguments.done',
        'sequence_number': 3,
        'item_id': 'fc_1',
        'output_index': 0,
        'arguments': '{}',
      });
      frame({
        'type': 'response.output_item.done',
        'sequence_number': 4,
        'output_index': 0,
        'item': item,
      });
      frame({
        'type': 'response.completed',
        'sequence_number': 5,
        'response': {
          ...response,
          'status': 'completed',
          'output': [item],
          'usage': {'input_tokens': 4, 'output_tokens': 3, 'total_tokens': 7},
        },
      });
    case 'anthropic':
      frame({
        'type': 'message_start',
        'message': {
          'id': 'msg_tool',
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
        'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
      });
      frame({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': '合成思考'},
      });
      frame({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'signature_delta', 'signature': 'opaque-signature'},
      });
      frame({'type': 'content_block_stop', 'index': 0});
      frame({
        'type': 'content_block_start',
        'index': 1,
        'content_block': {
          'type': 'tool_use',
          'id': 'call_one',
          'name': 'local_time',
          'input': {},
        },
      });
      frame({
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{}'},
      });
      frame({'type': 'content_block_stop', 'index': 1});
      frame({
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use', 'stop_sequence': null},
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
                {
                  'thoughtSignature': 'opaque-signature',
                  'functionCall': {'name': 'local_time', 'args': {}},
                },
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
  return frames.toString();
}
