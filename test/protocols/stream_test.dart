import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'synthetic_api.dart';
import 'package:luma_agent/meter.dart';

const done = 'data: [DONE]\n\n';
const message = {'role': 'user', 'content': '合成问题'};
String sse(Json event) => 'data: ${jsonEncode(event)}\n\n';
String text(String delta) =>
    sse({'type': 'response.output_text.delta', 'delta': delta});

void main() {
  late List<Json> requests;
  late List<Json> activities;
  late List<String> notes, output;
  late Agent agent;
  late Ledger ledger;
  late HttpServer server;

  setUp(() async {
    requests = [];
    activities = [];
    notes = [];
    output = [];
    final dir = await Directory.systemTemp.createTemp('luma-protocol-');
    addTearDown(() => dir.delete(recursive: true));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    ledger = Ledger(FileVault(dir));
    agent = Agent.withApi(SyntheticApi.new, ledger);
    addTearDown(agent.stop);
  });

  Future<void> run(
    List<String> replies, {
    bool responses = true,
    bool probe = false,
    int status = 200,
    bool withIds = false,
    McpCaller? mcp,
    String description = '读取',
    void Function()? cancelMcp,
    List<Json> history = const [message],
  }) async {
    server.listen((r) async {
      requests.add(jsonDecode(await utf8.decoder.bind(r).join()));
      r.response.statusCode = requests.length > replies.length ? 500 : status;
      if (requests.length <= replies.length) {
        r.response.add(utf8.encode(replies[requests.length - 1]));
      }
      await r.response.close();
    });
    await agent
        .run(
          Gateway(
            url: 'http://127.0.0.1:${server.port}/v1',
            key: 'synthetic-secret',
            responses: responses,
            rates: const {
              defaultModel: [1, 1, 1],
            },
            apiTools: const [
              'web_search',
              'code_interpreter',
              'image_generation',
            ],
          ),
          history,
          output.add,
          notes.add,
          probe: probe,
          attemptId: withIds ? 'attempt' : null,
          sessionId: withIds ? 'session' : null,
          turnId: withIds ? 'turn' : null,
          onActivity: activities.add,
          mcpTools: [
            if (mcp != null)
              {
                'type': 'function',
                'name': 'mcp_0123456789abcdef_read',
                'description': description,
                'inputSchema': {'type': 'object'},
              },
          ],
          callMcp: mcp,
          cancelMcp: cancelMcp,
        )
        .timeout(const Duration(seconds: 8));
  }

  test(
    'An unsolicited retired image event cannot create a completed answer',
    () async {
      final item = {
        'type': 'image_generation_call',
        'status': 'completed',
        'id': 'ig_1',
        'result':
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      };
      await expectLater(
        run([
          sse({'type': 'response.output_item.done', 'item': item}) +
              sse({
                'type': 'response.completed',
                'response': {
                  'output': [item],
                },
              }),
        ]),
        throwsA(isA<Problem>().having((p) => p.code, 'code', 'incomplete')),
      );
      expect(output, isEmpty);
      expect(activities, isEmpty);
      expect(jsonEncode(activities), isNot(contains(item['result'])));
    },
  );

  test('Ignoring retired tools preserves a final-only message once', () async {
    await run([
      sse({
        'type': 'response.completed',
        'response': {
          'output': [
            {
              'type': 'code_interpreter_call',
              'id': 'ci_1',
              'status': 'completed',
            },
            {
              'type': 'message',
              'role': 'assistant',
              'content': [
                {'type': 'output_text', 'text': '结果 42'},
              ],
            },
          ],
        },
      }),
    ]);
    expect(output.join(), '结果 42');
    expect(requests, hasLength(1));
  });

  for (final (reason, label) in [('length', '长度'), ('content_filter', '过滤')]) {
    test('Chat keeps partial text and tail usage on $reason', () async {
      await expectLater(
        run([
          sse({
                'choices': [
                  {
                    'delta': {'content': '还没写完'},
                    'finish_reason': reason,
                  },
                ],
              }) +
              sse({
                'choices': [],
                'usage': {'prompt_tokens': 14, 'completion_tokens': 8},
              }) +
              done,
        ], responses: false),
        throwsA(
          isA<Problem>().having((e) => e.message, 'message', contains(label)),
        ),
      );
      expect(output, ['还没写完']);
      expect(ledger.rows.single.total, 22);
      expect(ledger.rows.single.state, '失败');
      expect(requests, hasLength(1));
    });
  }

  test(
    'Length limit may deliver the entire partial text in the final frame',
    () async {
      await expectLater(
        run([
          sse({
            'type': 'response.incomplete',
            'response': {
              'incomplete_details': {'reason': 'max_output_tokens'},
              'usage': {'input_tokens': 4, 'output_tokens': 3},
              'output': [
                {
                  'type': 'message',
                  'role': 'assistant',
                  'content': [
                    {'type': 'output_text', 'text': '可续写的前半段'},
                  ],
                },
              ],
            },
          }),
        ]),
        throwsA(isA<Problem>().having((e) => e.code, 'code', 'length')),
      );
      expect(output, ['可续写的前半段']);
      expect(ledger.rows.single.total, 7);
      expect(ledger.rows.single.state, '失败');
    },
  );

  test(
    'Completed Responses appends the unseen tail of an exact prefix only',
    () async {
      const old = '续写重放一份已有的完整正文，结尾尚未发出';
      await run([
        text(old) +
            sse({
              'type': 'response.completed',
              'response': {
                'output': [
                  {
                    'type': 'message',
                    'role': 'assistant',
                    'content': [
                      {'type': 'output_text', 'text': '$old。新结尾。'},
                    ],
                  },
                ],
              },
            }),
      ]);
      expect(output, [old, '。新结尾。']);
    },
  );

  test('Responses incomplete explains max_output_tokens', () async {
    await expectLater(
      run([
        text('部分') +
            sse({
              'type': 'response.incomplete',
              'response': {
                'incomplete_details': {'reason': 'max_output_tokens'},
                'output': [
                  {
                    'type': 'message',
                    'role': 'assistant',
                    'content': [
                      {'type': 'output_text', 'text': '部分'},
                    ],
                  },
                ],
              },
            }),
      ]),
      throwsA(
        isA<Problem>().having((e) => e.message, 'message', contains('长度')),
      ),
    );
    expect(output, ['部分']);
    expect(ledger.rows.single.state, '失败');
  });

  test(
    'code_interpreter HTTP rejection gives a safe diagnostic, never retries',
    () async {
      await expectLater(
        run([
          jsonEncode({
            'error': {
              'message':
                  'Unsupported tool code_interpreter Bearer synthetic-secret',
              'param': 'tools[1].type',
              'code': 'unsupported_value',
            },
          }),
        ], status: 400),
        throwsA(
          isA<Problem>().having(
            (e) => e.message,
            'message',
            allOf(
              isNot(contains('代码解释器')),
              contains('400'),
              isNot(contains('synthetic-secret')),
            ),
          ),
        ),
      );
      final declared = jsonEncode(requests.single['tools']);
      expect(declared, isNot(contains('code_interpreter')));
      expect(declared, isNot(contains('image_generation')));
      expect(declared, isNot(contains('calculate')));
      expect(ledger.rows.single.data['status'], 400);
    },
  );

  test(
    'search repeated completion notes are emitted once by call id',
    () async {
      final completed = sse({
        'type': 'response.web_search_call.completed',
        'item_id': 's',
      });
      await run([completed + completed + text('答案') + done]);
      expect(notes, ['已联网搜索']);
    },
  );

  test('repeated function_call item executes exactly once', () async {
    final call = sse({
      'type': 'response.output_item.done',
      'item': {
        'type': 'function_call',
        'call_id': 'a',
        'name': 'local_time',
        'arguments': '{}',
      },
    });
    await run([call + call + done, text('答案') + done]);
    expect(notes, hasLength(1));
    expect(
      (requests.last['input'] as List).where(
        (m) => m['type'] == 'function_call_output',
      ),
      hasLength(1),
    );
  });

  test('unsolicited tool request is recorded as a failed request', () async {
    final call = sse({
      'type': 'response.output_item.done',
      'item': {
        'type': 'function_call',
        'call_id': 'b',
        'name': 'unknown',
        'arguments': '{}',
      },
    });
    await expectLater(run([call + done]), throwsA(isA<Problem>()));
    expect(ledger.rows.single.state, '失败');
    expect(notes, isEmpty);
  });

  test(
    'hosted web_search failure cannot be overwritten by completion',
    () async {
      final failed = sse({
        'type': 'response.output_item.done',
        'item': {'type': 'web_search_call', 'id': 'ci_1', 'status': 'failed'},
      });
      await expectLater(
        run([
          text('已生成') + failed + sse({'type': 'response.completed'}),
        ]),
        throwsA(
          isA<Problem>().having((e) => e.message, 'message', contains('联网搜索')),
        ),
      );
      expect(output, ['已生成']);
      expect(ledger.rows.single.state, '失败');
    },
  );

  test('budget must block request when attribution is missing', () async {
    await ledger.saveBudget(const CostBudget(turn: 1));
    await expectLater(run([text('答案') + done]), throwsA(isA<BudgetExceeded>()));
    expect(requests, isEmpty);
    expect(ledger.rows, isEmpty);
  });

  test(
    'preflight accounts for MCP declarations before sending any prompt',
    () async {
      await ledger.saveBudget(
        CostBudget(turn: (const Gateway().outputBudget + 500) / 1000000),
      );
      await expectLater(
        run(
          [text('迟到') + done],
          withIds: true,
          mcp: (_, _) async => 'ok',
          description: '工具描述' * 900,
        ),
        throwsA(isA<BudgetExceeded>()),
      );
      expect(requests, isEmpty);
      expect(ledger.rows, isEmpty);
    },
  );

  test(
    'capability probe preserves desired tools and counts as test usage',
    () async {
      await run([text('ok') + done], probe: true);
      expect(
        requests.single['tools'],
        contains(equals({'type': 'web_search', 'search_context_size': 'low'})),
      );
      expect(ledger.rows.single.data['test'], isTrue);
    },
  );

  test(
    'stop while MCP approval is pending aborts without a continuation',
    () async {
      var cancelled = false;
      final approval = Completer<String>();
      final entered = Completer<void>();
      final operation = run(
        [
          sse({
                'type': 'response.output_item.done',
                'item': {
                  'type': 'function_call',
                  'call_id': 'a',
                  'name': 'mcp_0123456789abcdef_read',
                  'arguments': '{}',
                },
              }) +
              done,
        ],
        mcp: (_, _) async {
          entered.complete();
          return approval.future;
        },
        cancelMcp: () => cancelled = true,
      );
      await entered.future.timeout(const Duration(seconds: 2));
      agent.stop();
      try {
        await operation.timeout(const Duration(seconds: 1));
      } finally {
        approval.complete('迟到');
      }
      expect(cancelled, isTrue);
      expect(requests, hasLength(1));
      expect(notes, isEmpty);
    },
  );

  test(
    'budget is checked after a billed tool response before continuation',
    () async {
      await ledger.saveBudget(const CostBudget(turn: 1));
      await expectLater(
        run([
          sse({
            'type': 'response.completed',
            'response': {
              'usage': {'cost_usd': 1, 'input_tokens': 5, 'output_tokens': 10},
              'output': [
                {
                  'type': 'function_call',
                  'call_id': 'a',
                  'name': 'local_time',
                  'arguments': '{}',
                },
              ],
            },
          }),
          text('迟到') + done,
        ], withIds: true),
        throwsA(isA<BudgetExceeded>()),
      );
      expect(requests, hasLength(1));
      expect(output, isEmpty);
      final row = ledger.rows.single;
      expect(row.cost, 1);
      expect(row.data['sessionId'], 'session');
      expect(row.data['turnId'], 'turn');
      expect(row.data['attemptId'], 'attempt');
    },
  );

  for (final approve in [true, false]) {
    test(
      'MCP callback approval=$approve, deduplicated and attributed',
      () async {
        var approvals = 0;
        final item = sse({
          'type': 'response.output_item.done',
          'item': {
            'type': 'function_call',
            'call_id': 'a',
            'name': 'mcp_0123456789abcdef_read',
            'arguments': '{"text":"ok"}',
          },
        });
        final operation = run(
          [item + item + done, text('完成') + done],
          withIds: true,
          mcp: (name, input) async {
            approvals++;
            expect(name, 'mcp_0123456789abcdef_read');
            expect(input, {'text': 'ok'});
            if (!approve) {
              throw const Problem('已拒绝本次 MCP 工具调用', code: 'mcp_denied');
            }
            return '合成内容';
          },
        );
        if (approve) {
          await operation;
          expect(requests, hasLength(2));
          expect(requests.last['input'].last, {
            'type': 'function_call_output',
            'call_id': 'a',
            'output': '合成内容',
          });
          expect(ledger.rows.map((row) => row.data['attemptId']), [
            'attempt',
            'attempt',
          ]);
        } else {
          await expectLater(
            operation,
            throwsA(isA<Problem>().having((e) => e.code, 'code', 'mcp_denied')),
          );
          expect(requests, hasLength(1));
        }
        expect(approvals, 1);
        expect(activities.first['label'], 'MCP · read');
        expect(activities.map((e) => e['status']), [
          'running',
          approve ? 'completed' : 'failed',
        ]);
        expect(jsonEncode(activities), isNot(contains('合成内容')));
      },
    );
  }

  test(
    'search action and citation frames merge without unsafe source links',
    () async {
      const url = 'https://example.invalid/source';
      const search = {
        'type': 'web_search_call',
        'id': 'ws_1',
        'status': 'completed',
        'action': {
          'type': 'search',
          'queries': ['合成', '示例'],
          'sources': [
            {'type': 'url', 'url': url},
            {'type': 'url', 'url': 'javascript:void(0)'},
            {'type': 'url', 'url': 'https://user:pass@example.invalid'},
          ],
        },
      };
      await run([
        sse({
              'type': 'response.web_search_call.in_progress',
              'item_id': 'ws_1',
            }) +
            sse({'type': 'response.output_item.done', 'item': search}) +
            text('答案') +
            sse({
              'type': 'response.output_text.annotation.added',
              'annotation': {
                'type': 'url_citation',
                'url': url,
                'title': '示例标题',
              },
            }) +
            sse({
              'type': 'response.completed',
              'response': {
                'output': [search],
              },
            }),
      ]);
      expect(
        requests.single['include'],
        contains('web_search_call.action.sources'),
      );
      expect(notes, ['已联网搜索']);
      expect(activities.map((a) => a['id']).toSet(), hasLength(1));
      expect(activities.first['status'], 'running');
      expect(
        activities.firstWhere((a) => a['status'] == 'completed')['sources'],
        [
          {'url': url},
        ],
      );
      expect(activities.last['status'], 'completed');
      expect(activities.last['action'], 'search');
      expect(activities.last['query'], '合成、示例');
      expect(activities.last['sources'], [
        {'url': url, 'title': '示例标题'},
      ]);
    },
  );

  test(
    'late citations update the matching search even after a second search',
    () async {
      const first = 'https://example.invalid/first';
      const second = 'https://example.invalid/second';
      const extra = 'https://example.invalid/extra';
      await run([
        text('答案') +
            sse({
              'type': 'response.completed',
              'response': {
                'output': [
                  for (final url in [first, second])
                    {
                      'type': 'web_search_call',
                      'id': url,
                      'action': {
                        'type': 'search',
                        'sources': [
                          {'url': url, 'title': '  '},
                        ],
                      },
                    },
                  {
                    'type': 'message',
                    'content': [
                      {
                        'annotations': [
                          {'url': second, 'title': '同名'},
                          {'url': first, 'title': '同名'},
                          {'url': first, 'title': 'example.invalid'},
                        ],
                      },
                      {
                        'annotations': [
                          {'url': extra, 'title': '补充'},
                        ],
                      },
                    ],
                  },
                ],
              },
            }),
      ]);
      final latest = {for (final a in activities) a['id']: a['sources']};
      expect(latest.values, [
        [
          {'url': first, 'title': '同名'},
        ],
        [
          {'url': second, 'title': '同名'},
          {'url': extra, 'title': '补充'},
        ],
      ]);
      expect(notes, ['已联网搜索', '已联网搜索']);
    },
  );

  test(
    'request cancellation before startup never opens an upstream request',
    () async {
      agent.stop();
      await run([text('迟到') + done]);
      expect(requests, isEmpty);
      expect(ledger.rows, isEmpty);
    },
  );

  test(
    'too many calls reject the entire batch before any tool starts',
    () async {
      await expectLater(
        run([
          sse({
            'type': 'response.completed',
            'response': {
              'output': [
                for (var i = 0; i < 9; i++)
                  {
                    'type': 'function_call',
                    'call_id': 'local_$i',
                    'name': 'local_time',
                    'arguments': '{}',
                  },
              ],
            },
          }),
        ]),
        throwsA(isA<Problem>().having((e) => e.code, 'code', 'tool_limit')),
      );
      expect(activities, isEmpty);
      expect(notes, isEmpty);
      expect(requests, hasLength(1));
      expect(ledger.rows.single.state, '失败');
    },
  );

  test('hosted activity explains open_page and find_in_page actions', () async {
    await run([
      text('答案') +
          sse({
            'type': 'response.completed',
            'response': {
              'output': [
                for (final action in ['open_page', 'find_in_page'])
                  {
                    'type': 'web_search_call',
                    'id': action,
                    'status': 'completed',
                    'action': {
                      'type': action,
                      'url': 'https://example.invalid',
                      'pattern': '样本',
                    },
                  },
              ],
            },
          }),
    ]);
    expect(activities.map((a) => a['label']), ['打开网页', '页内查找']);
    expect(activities.last['query'], '样本');
  });

  test('code interpreter streamed error has safe code and parameter', () async {
    await expectLater(
      run([
        text('部分') +
            sse({
              'type': 'response.failed',
              'response': {
                'error': {
                  'code': 'unsupported_parameter',
                  'param': 'tools[3].container',
                  'message': 'bad code_interpreter synthetic-secret',
                },
              },
            }),
      ]),
      throwsA(
        isA<Problem>().having(
          (e) => e.message,
          'safe message',
          allOf(
            contains('unsupported_parameter'),
            contains('tools[3].container'),
            isNot(contains('synthetic-secret')),
          ),
        ),
      ),
    );
    expect(requests, hasLength(1));
    expect(output, ['部分']);
  });

  for (final responses in [true, false]) {
    test('multimodal content is sent unchanged responses=$responses', () async {
      const url = 'data:image/png;base64,YWJj';
      final user = {
        'role': 'user',
        'content': [
          {'type': responses ? 'input_text' : 'text', 'text': '图中有什么'},
          if (responses)
            {'type': 'input_image', 'image_url': url}
          else
            {
              'type': 'image_url',
              'image_url': {'url': url},
            },
        ],
      };
      await run(
        [
          (responses
                  ? text('图')
                  : sse({
                      'choices': [
                        {
                          'delta': {'content': '图'},
                        },
                      ],
                    })) +
              done,
        ],
        responses: responses,
        history: [user],
      );
      expect(requests.single[responses ? 'input' : 'messages'].last, user);
      expect(jsonEncode(ledger.rows.single.data), isNot(contains(url)));
    });
  }
}
