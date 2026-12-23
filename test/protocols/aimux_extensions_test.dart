import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/request_plan.dart';

import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  final sdk = Platform.environment['LUMA_TEST_AIMUX'] == '1';
  final skip = sdk
      ? false
      : 'Requires native AIMux libraries (LUMA_TEST_AIMUX=1)';
  late List<Json> bodies;
  late List<String> notes;
  late List<Json> events;
  Future<void> run(Gateway g, String first, {bool followClock = false}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    bodies = [];
    notes = [];
    events = [];
    server.listen((req) async {
      bodies.add(jsonDecode(await utf8.decoder.bind(req).join()));
      if (req.uri.path.endsWith('/tools/search_pro')) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'search_results': [
              {'title': 'sample', 'url': 'https://example.invalid/'},
            ],
          }),
        );
      } else {
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        req.response.add(
          utf8.encode(
            bodies.length == 1 ? first : sdkReply(g.protocol, g.model),
          ),
        );
      }
      await req.response.close();
    });
    final agent = Agent();
    addTearDown(agent.stop);
    final report = StringBuffer();
    final gateway = Gateway.from({
      ...g.toJson(),
      'url': 'http://127.0.0.1:${server.port}/v1',
      'key': 'synthetic',
    });
    await agent
        .run(
          gateway,
          [
            {'role': 'user', 'content': '测试'},
          ],
          report.write,
          notes.add,
          onActivity: events.add,
        )
        .timeout(const Duration(seconds: 15));
    expect(report.toString(), '测试回复');
    if (followClock) {
      final turn = Turn(
        '测试',
        gateway.model,
        endpoint: gateway.url,
        providerId: gateway.id,
        protocol: gateway.protocol,
      )..answer = report.toString();
      turn.current.initialClock = agent.initialClock;
      final thread = Thread('测试')..turns.add(turn);
      final next = planRequest(
        thread,
        '继续',
        [],
        gateway,
        functions: ToolExecutor.preview(
          gateway,
          mcpTools: const [],
          callMcp: (_, _) => throw StateError('unexpected MCP'),
        ),
      );
      final follow = Agent();
      addTearDown(follow.stop);
      await follow.run(gateway, next.messages, (_) {}, (_) {});
      expect(bodies, hasLength(3));
      final prefix = bodies[1]['input'] as List;
      expect(prefix.last['type'], 'function_call_output');
      expect(prefix.last['call_id'], 'call_1');
      expect(prefix.last['output'], contains('UTC'));
      final input = bodies.last['input'] as List;
      expect(input.take(prefix.length), prefix);
      expect(input.length, prefix.length + 2);
      expect(input.last['role'], 'user');
      expect(bodies[1]['tools'], bodies.first['tools']);
      expect(
        (bodies.first['tools'] as List).map((t) => t['name'] ?? t['type']),
        ['local_time', 'web_search'],
      );
      expect(bodies.last['tools'], bodies.first['tools']);
      return;
    }
    if (g.uses('web_search') && !g.uses('function')) {
      final next = StringBuffer();
      await agent.run(
        gateway,
        [
          {'role': 'user', 'content': '测试'},
          {'role': 'assistant', 'content': report.toString()},
          {'role': 'user', 'content': '再算一次'},
        ],
        next.write,
        notes.add,
      );
      expect(next.toString(), '测试回复');
      expect(bodies, hasLength(2));
      expect(bodies.last['tools'], bodies.first['tools']);
      expect(jsonEncode(bodies.last['input']), isNot(contains('cntr_1')));
      expect(jsonEncode(bodies.last['input']), contains('再算一次'));
    }
  }

  test(
    'AIMux search remains available without functions, retired events are ignored',
    () async {
      const g = Gateway(
        apiTools: ['web_search', 'code_interpreter'],
        tools: false,
      );
      const items = [
        {
          'id': 'ws_1',
          'type': 'web_search_call',
          'status': 'completed',
          'action': {
            'type': 'search',
            'query': '样本',
            'sources': [
              {'type': 'url', 'url': 'https://example.invalid/'},
            ],
          },
        },
        {
          'id': 'ci_1',
          'type': 'code_interpreter_call',
          'status': 'completed',
          'container_id': 'cntr_1',
          'code': 'print(1)',
          'outputs': [
            {'type': 'logs', 'logs': '1'},
          ],
        },
      ];
      final frames = sdkReply('responses', g.model)
          .split('\n')
          .where((s) => s.startsWith('data:'))
          .map((line) => jsonDecode(line.substring(5)) as Json)
          .toList();
      for (final frame in frames) {
        if (frame.containsKey('output_index')) frame['output_index'] = 2;
      }
      frames.last['response']['output'].insertAll(0, items);
      frames.insertAll(1, [
        for (final (i, item) in items.indexed) ...[
          {
            'type': 'response.output_item.added',
            'output_index': i,
            'item': {...item, 'status': 'in_progress'},
          },
          {
            'type': 'response.${item['type']}.completed',
            'item_id': item['id'],
            'output_index': i,
          },
          {
            'type': 'response.output_item.done',
            'output_index': i,
            'item': item,
          },
        ],
      ]);
      final stream = StringBuffer();
      for (final (i, frame) in frames.indexed) {
        frame['sequence_number'] = i;
        stream.writeln('event: ${frame['type']}');
        stream.writeln('data: ${jsonEncode(frame)}\n');
      }
      await run(g, stream.toString());
      expect(bodies.first['tools'], [
        {'type': 'web_search', 'search_context_size': 'low'},
      ]);
      expect(events.map((e) => e['id']).toSet(), hasLength(1));
      expect(
        events
            .lastWhere((e) => e['type'] == 'web_search')['sources']
            .single['url'],
        'https://example.invalid/',
      );
      expect(notes, ['已联网搜索']);
      expect(jsonEncode(events), isNot(contains('print(1)')));
    },
    skip: skip,
  );

  for (final kimi in [true, false]) {
    final provider = kimi ? 'Kimi' : 'DeepSeek';
    test(
      'AIMux SDK $provider preserves split reasoning when returning tool results',
      () async {
        final g = Gateway(
          provider: provider,
          model: kimi ? 'kimi-k3.1-pro' : 'deepseek-v4-pro',
          responses: false,
        ).withTools(['function', if (kimi) 'web_search' else 'local_time']);
        final first = StringBuffer();
        void chat(Json delta, [String? reason]) {
          final body = {
            'id': 'chatcmpl-1',
            'created': 1700000000,
            'object': 'chat.completion.chunk',
            'model': g.model,
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': reason},
            ],
          };
          first.writeln('data: ${jsonEncode(body)}\n');
        }

        chat({'role': 'assistant', 'reasoning_content': '合成'});
        chat({'reasoning_content': '思考'});
        chat({
          'tool_calls': [
            {
              'index': 0,
              'id': 'call_1',
              'type': 'function',
              'function': {
                'name': kimi ? 'kimi_search' : 'local_time',
                'arguments': kimi ? '{"query":"test"}' : '{}',
              },
            },
          ],
        });
        chat({}, 'tool_calls');
        first.writeln('data: [DONE]\n');
        await run(g, first.toString());
        expect(bodies, hasLength(kimi ? 3 : 2));
        final messages = bodies.last['messages'] as List;
        final assistant = messages[messages.length - 2];
        expect(assistant['reasoning_content'], '合成思考');
        expect(messages.last['tool_call_id'], 'call_1');
        expect(notes, hasLength(1));
        if (kimi) {
          expect(bodies[1]['text_query'], 'test');
          expect(
            messages.last['content'],
            contains('https://example.invalid/'),
          );
        }
      },
      skip: skip,
    );
  }
  for (final hosted in ['clock', 'tool_search', 'local_time']) {
    test(
      'AIMux SDK preserves the $hosted request prefix and call order on continuation',
      () async {
        final plain = hosted == 'local_time';
        final g = plain
            ? const Gateway(apiTools: ['function', 'local_time', 'web_search'])
            : hosted == 'clock'
            ? const Gateway(
                reasoning: {defaultModel: 'persistent'},
                apiTools: [],
              )
            : Gateway(apiTools: [hosted]);
        final output = [
          if (!plain) ...[
            {
              'id': 'rs_1',
              'type': 'reasoning',
              'encrypted_content': 'opaque',
              'summary': [],
            },
            if (hosted == 'tool_search') ...[
              {
                'id': 'ts_1',
                'type': 'tool_search_call',
                'execution': 'server',
                'status': 'completed',
                'arguments': {
                  'paths': ['local_time'],
                },
              },
              {
                'id': 'tso_1',
                'type': 'tool_search_output',
                'execution': 'server',
                'status': 'completed',
                'tools': [
                  {'type': 'function', 'name': 'local_time'},
                ],
              },
            ] else
              {'id': 'clock_1', 'type': 'clock_call', 'status': 'completed'},
          ],
          {
            'id': 'fc_1',
            'type': 'function_call',
            'call_id': 'call_1',
            'name': 'local_time',
            'arguments': '{}',
            'status': 'completed',
          },
        ];
        final first = StringBuffer();
        var seq = 0;
        void send(String type, Json data) {
          first.writeln('event: $type');
          first.writeln(
            'data: ${jsonEncode({'type': type, 'sequence_number': seq++, ...data})}\n',
          );
        }

        final response = {
          'id': 'resp_1',
          'object': 'response',
          'created_at': 1700000000,
          'model': g.model,
          'status': 'in_progress',
          'output': [],
        };
        send('response.created', {'response': response});
        for (final (i, item) in output.indexed) {
          send('response.output_item.added', {
            'output_index': i,
            'item': {
              ...item,
              if (item['type'] == 'function_call') 'arguments': '',
            },
          });
          if (item['type'] == 'function_call') {
            send('response.function_call_arguments.delta', {
              'item_id': 'fc_1',
              'output_index': i,
              'delta': '{}',
            });
            send('response.function_call_arguments.done', {
              'item_id': 'fc_1',
              'output_index': i,
              'arguments': '{}',
            });
          }
          send('response.output_item.done', {'output_index': i, 'item': item});
        }
        send('response.completed', {
          'response': {
            ...response,
            'status': 'completed',
            'output': output,
            'usage': {'input_tokens': 4, 'output_tokens': 3, 'total_tokens': 7},
          },
        });
        await run(g, first.toString(), followClock: plain);
        if (plain) return;
        expect(bodies, hasLength(2));
        final input = bodies.last['input'] as List;
        expect(
          input.sublist(input.length - output.length - 1, input.length - 1),
          output,
        );
        expect(input.last['call_id'], 'call_1');
        expect(input.last['type'], 'function_call_output');
        expect(notes, hasLength(hosted == 'clock' ? 1 : 2));
        if (hosted == 'tool_search') {
          expect(notes.first, '已搜索工具');
          for (final body in bodies) {
            final specs = (body['tools'] as List).cast<Json>();
            expect(
              specs.where((t) => t['type'] == 'tool_search'),
              hasLength(1),
            );
            expect(
              specs
                  .where((t) => t['type'] == 'function')
                  .map((t) => t['defer_loading']),
              [true],
            );
          }
        }
        for (final body in bodies) {
          expect(body['include'], contains('reasoning.encrypted_content'));
          expect(body['store'], isFalse);
          expect(
            jsonEncode(body['tools']),
            isNot(contains('code_interpreter')),
          );
        }
      },
      skip: skip,
    );
  }
}
