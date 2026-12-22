import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/services/diagnostics/provider_response.dart';

void main() {
  Map stream(List<Object> data) => providerResponse(null, [
    for (final d in data) {'data': d},
  ]);
  test('Chat 流分开多候选，保留独立用量帧', () {
    final result = stream([
      for (final word in ['你', '好'])
        {
          'choices': [
            {
              'index': 1,
              'delta': {'content': '!'},
            },
            {
              'index': 0,
              'delta': {'content': word},
            },
          ],
        },
      {
        'choices': [],
        'usage': {'prompt_tokens': 5},
      },
      '[DONE]',
    ]);
    expect(result['text'], '你好');
    expect(result['alternatives'], {'1': '!!'});
    expect(result['usage'], {'prompt_tokens': 5});
  });
  test('Claude 消息开始和结束用量合并，Gemini 正文按序拼接', () {
    final result = stream([
      {
        'message': {
          'usage': {'input_tokens': 5},
        },
      },
      {
        'delta': {'text': '甲'},
      },
      {
        'delta': {'text': '乙'},
      },
      {
        'usage': {'output_tokens': 2},
      },
    ]);
    expect(result['text'], '甲乙');
    expect(result['usage'], {'input_tokens': 5, 'output_tokens': 2});
    expect(
      stream([
        for (final word in ['甲', '乙'])
          {
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': word},
                  ],
                },
              },
            ],
          },
      ])['text'],
      '甲乙',
    );
  });
  test('中断保留片段，错误和非流式响应不伪造用量', () {
    expect(
      stream([
        {'type': 'response.output_text.delta', 'delta': '部分'},
      ]),
      {'stream': true, 'text': '部分'},
    );
    expect(providerResponse('错误', [])['body'], '错误');
    final body = {
      'error': {'message': '失败'},
    };
    expect(providerResponse(jsonEncode(body), [])['body'], body);
    expect(
      stream([
        {
          'usage': {
            'input_tokens_details': {'cached_tokens': 10},
            'attribution': {
              'items': {'a': {}},
              'request_fields': {},
            },
          },
        },
      ]),
      isNot(contains('cache')),
    );
  });
}
