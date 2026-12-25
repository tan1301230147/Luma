import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'protocols/synthetic_api.dart';
import 'package:luma_agent/meter.dart';

String event(Json value) => 'data: ${jsonEncode(value)}\n\n';
String chat(Json delta) => event({
  'choices': [
    {'delta': delta},
  ],
});
Json tool(int index, String id, String name, String arguments) => {
  'index': index,
  'id': id,
  'function': {'name': name, 'arguments': arguments},
};
String usage(Json data) => event({'choices': [], 'usage': data}) + done;

const done = 'data: [DONE]\n\n';
const question = {'role': 'user', 'content': '测试'};
const arguments = '{"expression":"21*2"}';
const calculation = {
  'type': 'function_call',
  'id': 'fc_1',
  'call_id': 'call_1',
  'name': 'calculate',
  'arguments': arguments,
};

String call(bool responses, [int step = 1]) => responses
    ? event({
        'type': 'response.output_item.done',
        'item': {...calculation, 'id': 'fc_$step', 'call_id': 'call_$step'},
      })
    : chat({
        'tool_calls': [tool(0, 'call_$step', 'calculate', arguments)],
      });

void main() {
  late Ledger ledger;
  late List<Json> requests;
  late List<String> paths, notes, text;

  Future<void> run(
    Gateway g,
    List<String> replies, {
    bool stop = false,
    bool probe = false,
  }) async {
    final dir = await Directory.systemTemp.createTemp('luma-agent-');
    addTearDown(() => dir.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    ledger = Ledger(FileVault(dir));
    final agent = Agent.withApi(SyntheticApi.new, ledger);
    addTearDown(agent.stop);
    requests = [];
    paths = [];
    notes = [];
    text = [];
    server.listen((req) async {
      paths.add(req.uri.path);
      requests.add(jsonDecode(await utf8.decoder.bind(req).join()));
      final res = req.response;
      if (requests.length > replies.length) {
        res.statusCode = HttpStatus.badRequest;
      } else {
        final bytes = utf8.encode(replies[requests.length - 1]);
        // Flush in the middle of the first multibyte character.
        final split = bytes.indexWhere((b) => b >= 0xc0) + 1;
        if (split > 0) {
          res.add(bytes.sublist(0, split));
          await res.flush();
        }
        res.add(bytes.sublist(split));
      }
      await res.close();
    });
    await agent
        .run(
          Gateway.from({
            ...g.toJson(),
            'url': 'http://127.0.0.1:${server.port}/v1',
          }),
          [question],
          (delta) {
            text.add(delta);
            if (stop) agent.stop();
          },
          notes.add,
          probe: probe,
        )
        .timeout(const Duration(seconds: 8));
    expect(agent.unsaved, isFalse);
  }

  test('末张卡片完成时整批只结算一次，混有时间查询仍回传全部结果', () async {
    const g = Gateway(apiTools: ['function', 'local_time', 'show_result']);
    Json card(String id, bool done) => {
      'type': 'function_call',
      'id': 'fc_$id',
      'call_id': id,
      'name': 'show_result',
      'arguments': jsonEncode({
        'kind': 'checklist',
        'title': id,
        'rows': [
          ['abc'],
        ],
        'final': done,
      }),
    };
    String finish(List<Json> items) => event({
      'type': 'response.completed',
      'response': {'output': items},
    });
    await run(g, [
      finish([card('a', false), card('b', true)]),
    ]);
    expect(requests, hasLength(1));
    expect(ledger.rows.single.state, '成功');
    expect(text.join(), 'a、b');
    await run(g, [
      finish([
        {...calculation, 'name': 'local_time', 'arguments': '{}'},
        card('b', true),
      ]),
      event({'type': 'response.output_text.delta', 'delta': 'done'}) +
          event({'type': 'response.completed'}),
    ]);
    expect(requests, hasLength(2));
    expect(ledger.rows, hasLength(2));
    expect(requests.last['input'].last['output'], 'ok');
    expect(text.join(), 'done');
  });

  test(
    'Persistent Responses replays complete output once before the tool result',
    () async {
      const output = [
        {
          'type': 'reasoning',
          'id': 'rs_1',
          'encrypted_content': 'opaque',
          'summary': [],
        },
        {'type': 'clock_call', 'id': 'clock_1', 'status': 'completed'},
        calculation,
      ];
      await run(
        const Gateway(reasoning: {defaultModel: 'persistent'}, apiTools: []),
        [
          // The streamed call lacks an index. The final output is authoritative.
          call(true) +
              event({
                'type': 'response.completed',
                'response': {'output': output},
              }),
          event({'type': 'response.output_text.delta', 'delta': '结果为 42'}) +
              event({'type': 'response.completed'}),
        ],
        probe: true,
      );
      expect(paths, ['/v1/responses', '/v1/responses']);
      final next = requests.last;
      expect(next['store'], false);
      expect(next['text']['verbosity'], 'high');
      expect(next['reasoning'], {
        'summary': 'detailed',
        'experimental': {
          'persistent': {'deadline': '24h'},
        },
      });
      expect(next['include'], contains('reasoning.encrypted_content'));
      expect(next['tools'], contains(equals({'type': 'clock'})));
      expect(next['input'], [
        question,
        ...output,
        {'type': 'function_call_output', 'call_id': 'call_1', 'output': '42'},
      ]);
      expect(notes, hasLength(1));
      expect(text.join(), '结果为 42');
    },
  );

  test(
    'Kimi search_pro runs without local tools and returns only matching results',
    () async {
      final results = [
        {
          'title': '合成结果',
          'url': 'https://example.invalid/',
          'content': '详情' * 5000,
          'raw_html': '页面' * 2000,
        },
      ];
      await run(
        const Gateway(
          provider: 'Kimi',
          model: 'kimi-k3.1-pro',
          responses: false,
        ).withTools(['web_search', 'function']),
        [
          chat({
                'tool_calls': [tool(0, 's1', 'kimi_search', '{"query":"示例"}')],
              }) +
              done,
          jsonEncode({'search_results': results, 'metadata': 'ignored'}),
          chat({'content': '完成'}) + done,
        ],
      );
      expect(paths, [
        '/v1/chat/completions',
        '/v1/tools/search_pro',
        '/v1/chat/completions',
      ]);
      expect(requests.first['tools'].single['function']['name'], 'kimi_search');
      expect(requests[1]['text_query'], '示例');
      final result = requests.last['messages'].last;
      expect(result['role'], 'tool');
      expect(result['tool_call_id'], 's1');
      final source = jsonDecode(result['content']).single;
      expect(source['title'], '合成结果');
      expect(source['url'], 'https://example.invalid/');
      expect(source['content'], startsWith('详情'));
      expect((result['content'] as String).length, lessThan(800));
      expect(text, ['完成']);
      expect(ledger.rows, hasLength(2));
    },
  );

  test(
    'DeepSeek keeps split reasoning and arguments paired, and bills both model requests',
    () async {
      await run(
        const Gateway(
          provider: 'DeepSeek',
          model: 'deepseek-v4-pro',
          responses: false,
          apiTools: [],
          rates: {
            'deepseek-v4-pro': [2, 10, 1],
          },
        ),
        [
          chat({
                'reasoning_content': '先',
                'tool_calls': [
                  tool(0, 'a', 'calculate', '{"expression":"21'),
                  tool(1, 'b', 'calculate', '{"expression":"7+2"}'),
                ],
              }) +
              chat({
                'reasoning_content': '计算',
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': '*2"}'},
                  },
                ],
              }) +
              usage({
                'prompt_tokens': 10,
                'completion_tokens': 2,
                'prompt_cache_hit_tokens': 4,
              }),
          chat({'content': '答案'}) +
              chat({'content': '正确'}) +
              usage({
                'prompt_tokens': 20,
                'completion_tokens': 4,
                'cost_usd': 0.001,
              }),
        ],
        probe: true,
      );
      final messages = requests.last['messages'] as List;
      final assistant = messages[messages.length - 3];
      expect(assistant['role'], 'assistant');
      expect(assistant['reasoning_content'], '先计算');
      expect(assistant['tool_calls'][0]['function']['arguments'], arguments);
      expect(messages.skip(messages.length - 2), [
        {'role': 'tool', 'tool_call_id': 'a', 'content': '42'},
        {'role': 'tool', 'tool_call_id': 'b', 'content': '9'},
      ]);
      expect(text.join(), '答案正确');
      // 6 fresh * 2 + 4 cached * 1 + 2 output * 10 = 36 per million.
      expect(ledger.rows.map((row) => row.cost), [0.001, 0.000036]);
    },
  );

  for (final responses in [false, true]) {
    final protocol = responses ? 'Responses' : 'Chat';
    String delta(String s) => responses
        ? event({'type': 'response.output_text.delta', 'delta': s})
        : chat({'content': s});

    test(
      '$protocol rejects unsolicited calls with all tools disabled',
      () async {
        final g = Gateway(
          provider: 'OpenRouter',
          model: 'openai/$defaultModel',
          responses: responses,
          tools: false,
          apiTools: const [],
        );
        await expectLater(
          run(g, [call(responses) + done]),
          throwsA(isA<Problem>()),
        );
        expect(requests.single.containsKey('tools'), isFalse);
        expect(notes, isEmpty);
      },
    );

    test('$protocol allows four local tool rounds and no fifth call', () async {
      await expectLater(
        run(
          Gateway(responses: responses).withTools(['function', 'local_time']),
          [
            for (var step = 1; step <= 5; step++)
              (responses
                      ? event({
                          'type': 'response.output_item.done',
                          'item': {
                            'type': 'function_call',
                            'call_id': 'clock_$step',
                            'name': 'local_time',
                            'arguments': '{}',
                          },
                        })
                      : chat({
                          'tool_calls': [
                            tool(0, 'clock_$step', 'local_time', '{}'),
                          ],
                        })) +
                  done,
          ],
        ),
        throwsA(isA<Problem>()),
      );
      expect(requests, hasLength(5));
      for (final req in requests.take(4)) {
        final tools = req['tools'] as List;
        expect(tools.map((t) => (responses ? t : t['function'])['name']), [
          'local_time',
        ]);
      }
      expect(requests.last.containsKey('tools'), isFalse);
      expect(notes, hasLength(4));
    });

    test(
      '$protocol stop preserves partial output and drops late tools and text',
      () async {
        await run(Gateway(responses: responses), [
          delta('已收到') + call(responses) + delta('迟到') + done,
        ], stop: true);
        expect(text, ['已收到']);
        expect(notes, isEmpty);
        expect(requests, hasLength(1));
        expect(ledger.rows.single.state, '已停止');
      },
    );

    final error = responses
        ? event({'type': 'response.incomplete'})
        : event({
            'error': {'message': 'interrupted'},
          });
    for (final (cause, ending) in [
      ('EOF', ''),
      ('error before DONE', error + done),
    ]) {
      test(
        '$protocol keeps partial output and records failure on $cause',
        () async {
          await expectLater(
            run(Gateway(responses: responses), [delta('未完成') + ending]),
            throwsA(isA<Problem>()),
          );
          expect(text, ['未完成']);
          expect(ledger.rows.single.state, '失败');
        },
      );
    }
  }
}
