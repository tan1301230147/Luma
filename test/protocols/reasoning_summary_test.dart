import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/model_api.dart';

import 'aimux_sdk_test.dart' show sdkReply;

const _at = {'item_id': 'rs_1', 'output_index': 0, 'summary_index': 0};
Json _part(String text) => {'type': 'summary_text', 'text': text};
Json _item(String text) => {
  'type': 'reasoning',
  'id': 'rs_1',
  'summary': [_part(text)],
};

Json _delta(String text, int sequence) => {
  'type': 'response.reasoning_summary_text.delta',
  ..._at,
  'sequence_number': sequence,
  'delta': text,
};

void main() {
  final published = <String>[], body = <String>[];
  final activities = <Json>[];
  late ModelStep step;
  setUp(() {
    published.clear();
    body.clear();
    activities.clear();
    step = ModelStep(
      Meter(const Gateway(), false),
      ToolActivity((_) {}, activities.add),
      0,
      const [],
      body.add,
      onReasoningSummary: (_, text) => published.add(text),
    );
  });

  test('按条目和序号归并，重复帧去重，相同文字的新分片保留，独立记录工具和首字', () {
    final stream = step.stream;
    stream.observe(_delta('核对', 1));
    stream.observe(_delta('核对', 1));
    stream.observe(_delta('核对', 2));
    expect(published, ['核对', '核对核对']);
    stream.observe({
      'type': 'response.reasoning_summary_text.done',
      ..._at,
      'text': '核对核对条件',
    });
    stream.observe(_delta('迟到', 3));
    stream.observe({
      'type': 'response.reasoning_summary_part.done',
      ..._at,
      'part': _part('核对核对条件'),
    });
    expect(published, ['核对', '核对核对', '核对核对条件']);
    stream.observe({
      'type': 'response.output_item.done',
      'output_index': 1,
      'item': {'type': 'web_search_call', 'id': 'search_1'},
    });
    stream.observe({..._delta('第三段', 4), 'output_index': 2, 'item_id': 'rs_2'});
    stream.observe({..._delta('第二段', 5), 'summary_index': 1});
    expect(published.last, '核对核对条件\n\n第二段\n\n第三段');
    expect(activities.single['type'], 'web_search');
    expect(step.meter.first, isNull);
    expect(body, isEmpty);
    expect(step.output.isEmpty, isTrue);
    step.seal();
    stream.observe({..._delta('迟到', 6), 'summary_index': 2});
    expect(published, hasLength(5));
  });

  test('未公开的推理、签名、畸形字段与空白文本均不展示', () {
    step.stream
      ..observe({..._delta('保密', 1), 'type': 'response.reasoning_text.delta'})
      ..observe({'type': 'response.reasoning_text.done', 'text': '隐藏'})
      ..observe({..._delta('损坏', 2), 'summary_index': -1})
      ..observe({
        ..._delta('损坏', 3),
        'delta': ['无法显示'],
      })
      ..observe({
        'type': 'response.reasoning_summary_part.done',
        ..._at,
        'part': {'type': 'reasoning_text', 'text': '内部'},
      })
      ..observe({
        'type': 'response.completed',
        'response': {
          'output': [
            {
              'type': 'reasoning',
              'content': [_part('错误字段')],
              'signature': '签名',
              'encrypted_content': '密文',
              'summary': [
                _part(' '),
                {'type': 'reasoning_text', 'text': '推理'},
              ],
            },
            {..._item('错误来源'), 'type': 'message'},
          ],
        },
      });
    expect(published, isEmpty);
    expect(body, isEmpty);
  });

  test('仅截断末帧提供公开摘要，仍保留长度错误', () {
    step.stream.observe({
      'type': 'response.incomplete',
      'response': {
        'output': [_item('末帧摘要')],
        'incomplete_details': {'reason': 'max_output_tokens'},
      },
    });
    expect(published, ['末帧摘要']);
    expect(step.stream.failure?.code, 'length');
    expect(step.output.isEmpty, isTrue);
  });

  test('兼容端点在分片或末帧漏掉条目 ID 时按输出位置匹配，不重复摘要', () {
    step.stream
      ..observe({..._delta('甲', 1), 'item_id': null})
      ..observe({..._delta('乙', 2), 'item_id': 'rs_2', 'output_index': 1})
      ..observe({
        'type': 'response.completed',
        'response': {
          'output': [
            _item('甲完成'),
            {..._item('乙完成'), 'id': null},
          ],
        },
      });
    expect(published.last, '甲完成\n\n乙完成');
  });

  for (final reject in [false, true]) {
    test('AIMux 回环分片独立传递公开摘要，拒绝参数不重发，拒绝=$reject', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Json>[];
      server.listen((request) async {
        requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        if (reject) {
          response.statusCode = 400;
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'error': {
                'code': 'unsupported_parameter',
                'param': 'reasoning.summary',
              },
            }),
          );
        } else {
          response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          final bytes = utf8.encode(_summaryReply());
          final split = bytes.indexOf(utf8.encode('核').first) + 1;
          response.add(bytes.sublist(0, split));
          await response.flush();
          response.add(bytes.sublist(split));
        }
        await response.close();
      });
      final agent = Agent()
        ..onReasoningSummary = (_, text) => published.add(text);
      addTearDown(agent.stop);
      final run = agent
          .run(
            Gateway(
              url: 'http://127.0.0.1:${server.port}/v1',
              key: 'synthetic',
            ),
            [
              {'role': 'user', 'content': '合成问题'},
            ],
            body.add,
            (_) {},
          )
          .timeout(const Duration(seconds: 15));
      if (reject) {
        await expectLater(run, throwsA(isA<Problem>()));
        expect(published, isEmpty);
        expect(body, isEmpty);
      } else {
        await run;
        expect(published, ['核', '核对']);
        expect(body.join(), '测试回复');
      }
      expect(requests.single['reasoning']['summary'], 'detailed');
      expect(requests.single['text']['verbosity'], 'high');
    }, skip: Platform.environment['LUMA_TEST_AIMUX'] != '1');
  }
}

String _summaryReply() {
  final frames = const LineSplitter()
      .convert(sdkReply('responses', defaultModel))
      .where((line) => line.startsWith('data: '))
      .map((line) => jsonDecode(line.substring(6)) as Json)
      .toList();
  for (final frame in frames) {
    if (frame['output_index'] == 0) frame['output_index'] = 1;
  }
  frames.insertAll(1, [
    {
      'type': 'response.output_item.added',
      'output_index': 0,
      'item': {..._item(''), 'summary': []},
    },
    {
      'type': 'response.reasoning_summary_part.added',
      ..._at,
      'part': _part(''),
    },
    _delta('核', 3),
    _delta('对', 4),
    {'type': 'response.reasoning_summary_text.done', ..._at, 'text': '核对'},
    {
      'type': 'response.reasoning_summary_part.done',
      ..._at,
      'part': _part('核对'),
    },
    {
      'type': 'response.output_item.done',
      'output_index': 0,
      'item': _item('核对'),
    },
  ]);
  frames.last['response']['output'].insert(0, _item('核对'));
  return [
    for (final (i, frame) in frames.indexed)
      'event: ${frame['type']}\ndata: ${jsonEncode({...frame, 'sequence_number': i})}\n\n',
  ].join();
}
