import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/api/native/gemini.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';

const g = Gateway(
  provider: 'Gemini',
  url: 'https://example.test/prefix/v1beta/',
  model: 'gemini-4-carbon',
  key: 'synthetic',
  prompt: '简洁回答。',
  apiTools: ['web_search', 'web_fetch', 'code_interpreter'],
  reasoning: {'gemini-4-carbon': 'high'},
  modelOptions: {'gemini-4-carbon': ModelOptions(outputBudget: 1729)},
);

void main() {
  test('Gemini drops legacy stores and disabled function declarations', () {
    final legacy = Gateway.from({
      ...g.toJson(),
      'modelOptions': {
        g.model: {
          'enabledTools': ['file_search', 'maps'],
          'fileSearchStores': ['fileSearchStores/test-1'],
        },
      },
    });
    final body = <String, dynamic>{
      'tools': [
        {'fileSearch': {}},
        {'googleMaps': {}},
      ],
    };
    applyGeminiOptions(body, legacy, false);
    expect(body.containsKey('tools'), false);
    body['tools'] = [
      {
        'functionDeclarations': [
          {'name': 'local_time'},
        ],
      },
    ];
    applyGeminiOptions(body, g.withTools(['web_search']), false);
    expect(body['tools'], [
      {'googleSearch': {}},
    ]);
    expect(body.containsKey('toolConfig'), false);
  });

  late List<Json> activity;
  late StreamState stream;
  StreamState next(int i) =>
      StreamState(Meter(g, false), ToolActivity((_) {}, activity.add), i);
  void observe(Json event) => observeGeminiEvent(event, stream);
  setUp(() {
    activity = [];
    stream = next(0);
  });

  test('保留兼容服务给出的实报总额', () {
    observe({
      'usageMetadata': {
        'promptTokenCount': 40,
        'candidatesTokenCount': 10,
        'cost_usd': 0.012,
      },
    });
    expect(stream.meter.finish('成功').cost, 0.012);
  });

  test('augment AIMux request without replacing signed parts or tools', () {
    final parts = [
      {'thoughtSignature': 'opaque'},
    ];
    final declaration = {
      'functionDeclarations': [
        {'name': 'local_time'},
      ],
    };
    final body = <String, dynamic>{
      'contents': [
        {'role': 'model', 'parts': parts},
      ],
      'generationConfig': {'topP': 0.8},
      'tools': [declaration],
    };
    applyGeminiOptions(body, g, false);
    applyGeminiOptions(body, g, false);
    expect(jsonEncode(body), isNot(contains(g.key)));
    expect(body['contents'].single['parts'], same(parts));
    expect(body['generationConfig']['maxOutputTokens'], 1729);
    expect(body['generationConfig']['topP'], 0.8);
    expect(body['generationConfig']['thinkingConfig'], {
      'thinkingLevel': 'HIGH',
    });
    expect(
      body['tools'],
      unorderedEquals([
        declaration,
        {'googleSearch': {}},
      ]),
    );
    expect(body['toolConfig']['includeServerSideToolInvocations'], isTrue);
    applyGeminiOptions(body, g, true);
    expect(body.containsKey('tools'), isFalse);
    expect(body.containsKey('toolConfig'), isFalse);
    final other = <String, dynamic>{};
    applyGeminiOptions(other, g.choose('custom'), false);
    expect(other['generationConfig']['thinkingConfig'], isNull);
    final configured = Gateway.from({
      ...g.choose('custom').toJson(),
      'reasoning': {'custom': 'low'},
    });
    applyGeminiOptions(other, configured, false);
    expect(other['generationConfig']['thinkingConfig'], {
      'thinkingLevel': 'LOW',
    });
  });

  test('URL activity and usage counters stay isolated across requests', () {
    observe({
      'usageMetadata': {'promptTokenCount': 12, 'cachedContentTokenCount': 0},
      'candidates': [
        {
          'citationMetadata': {
            'citationSources': [
              {'uri': 'https://example.test/report'},
              {'uri': 'javascript:invalid'},
            ],
          },
          'finishReason': 'STOP',
        },
      ],
    });
    expect(activity.single['type'], 'web_search');
    expect(
      activity.single['sources'].single['url'],
      'https://example.test/report',
    );
    expect(stream.meter.cache, 0);
    final second = next(1);
    observeGeminiEvent({
      'usageMetadata': {'candidatesTokenCount': 3},
    }, second);
    expect(second.meter.input, isNull);
    expect(second.meter.cache, isNull);
    expect(second.meter.output, 3);
    expect(second.ended, isFalse);
  });

  test(
    'merge partial counters once, keep wire parts private, capture citations and ignore retired tools',
    () {
      observe({
        'responseId': 'g-123',
        'modelVersion': 'gemini-build',
        'usageMetadata': {'promptTokenCount': 40, 'cachedContentTokenCount': 7},
        'candidates': [
          {
            'content': {
              'parts': [
                {'thought': true, 'text': '内部内容'},
                {'text': '合'},
                {
                  'executableCode': {'code': '1 + 2'},
                },
              ],
            },
          },
        ],
      });
      expect(stream.ended, isFalse);
      observe({
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'codeExecutionResult': {
                    'outcome': 'OUTCOME_OK',
                    'output': '3',
                  },
                },
                {'text': '计'},
              ],
            },
            'groundingMetadata': {
              'webSearchQueries': ['新闻'],
              'groundingChunks': [
                {
                  'web': {'title': '来源', 'uri': 'https://example.test/news'},
                },
              ],
            },
            'finishReason': 'STOP',
          },
        ],
        'usageMetadata': {
          'candidatesTokenCount': 8,
          'thoughtsTokenCount': 6,
          'toolUsePromptTokenCount': 4,
          'totalTokenCount': 58,
        },
      });
      observe({
        'usageMetadata': {'thoughtsTokenCount': 6},
      });
      expect(stream.meter.input, 44);
      expect(stream.meter.cache, 7);
      expect(stream.meter.output, 14);
      expect(stream.meter.total, 58);
      expect(stream.meter.responseId, 'g-123');
      expect(stream.meter.returnedModel, 'gemini-build');
      expect(jsonEncode(activity), isNot(contains('内部内容')));
      expect(jsonEncode(activity), isNot(contains('1 + 2')));
      expect(stream.ended, isTrue);
      expect(activity.map((a) => a['type']), ['web_search']);
      expect(
        activity
            .lastWhere((m) => m['type'] == 'web_search')['sources']
            .single['url'],
        'https://example.test/news',
      );
    },
  );

  test(
    'partial safety, limits, prohibited calls and terminal API errors are sticky',
    () {
      for (final (event, code) in <(Json, String)>[
        (
          {
            'promptFeedback': {'blockReason': 'SAFETY'},
          },
          'content_filter',
        ),
        (
          {
            'candidates': [
              {'finishReason': 'MAX_TOKENS'},
            ],
          },
          'length',
        ),
        (
          {
            'candidates': [
              {'finishReason': 'MALFORMED_FUNCTION_CALL'},
            ],
          },
          'tool',
        ),
        (
          {
            'error': {'code': 429, 'message': 'synthetic'},
          },
          'http',
        ),
      ]) {
        final part = next(0);
        observeGeminiEvent(event, part);
        observeGeminiEvent({
          'candidates': [
            {'finishReason': 'STOP'},
          ],
        }, part);
        expect(part.ended, isTrue);
        expect(part.failure?.code, code);
        expect(part.failure?.message, isNot(contains('synthetic')));
      }
    },
  );
}
