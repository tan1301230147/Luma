import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/api/native/anthropic.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';

const claude = Gateway(
  provider: 'Anthropic',
  model: 'claude-sonnet-5-5',
  key: 'synthetic-key',
  url: 'https://example.invalid/v1',
  apiTools: ['web_search', 'web_fetch', 'code_interpreter'],
  reasoning: {'claude-sonnet-5-5': 'high'},
  modelOptions: {'claude-sonnet-5-5': ModelOptions(outputBudget: 717)},
);

void main() {
  late StreamState stream;
  late List<Json> activity;
  void event(Json frame) => observeAnthropicEvent(frame, stream);
  setUp(() {
    activity = [];
    stream = StreamState(
      Meter(claude, false),
      ToolActivity((_) {}, activity.add),
      1,
    );
  });

  test('保留兼容服务给出的零美元账单', () {
    event({
      'type': 'message_delta',
      'usage': {'input_tokens': 20, 'output_tokens': 4, 'cost_usd': 0},
    });
    event({
      'type': 'message_delta',
      'usage': {'output_tokens': 5},
    });
    expect(stream.meter.finish('成功').cost, 0);
  });

  test(
    'Augment AIMux options without touching messages or function definitions',
    () {
      final input = [
        {'role': 'user', 'content': '你好'},
      ];
      final function = {
        'name': 'mcp_synthetic',
        'input_schema': {'type': 'object'},
      };
      final body = <String, dynamic>{
        'messages': input,
        'max_tokens': 8192,
        'tools': [function],
        'output_config': {'other': true},
        'stream': true,
      };
      applyAnthropicOptions(body, claude, false);
      expect(body['max_tokens'], 717);
      expect(body['output_config'], {'other': true, 'effort': 'high'});
      expect(body['messages'], same(input));
      expect(
        body['tools'],
        containsAll([
          function,
          {'type': 'web_search_20250305', 'name': 'web_search'},
          {'type': 'web_fetch_20250910', 'name': 'web_fetch'},
          {'type': 'code_execution_20250825', 'name': 'code_execution'},
        ]),
      );
      expect(jsonEncode(body), isNot(contains(claude.key)));
      applyAnthropicOptions(body, claude, true);
      expect(body.containsKey('tools'), isFalse);
      final unknown = <String, dynamic>{};
      applyAnthropicOptions(
        unknown,
        claude.choose('unknown').withTools([]),
        false,
      );
      expect(unknown.containsKey('output_config'), isFalse);
      expect(unknown.containsKey('tools'), isFalse);
    },
  );

  test(
    'Anthropic cache reads and writes are separate from fresh input; deltas are cumulative',
    () {
      event({
        'type': 'message_start',
        'message': {
          'id': 'msg_123',
          'model': 'claude-actual',
          'usage': {
            'input_tokens': 5,
            'cache_read_input_tokens': 12,
            'cache_creation_input_tokens': 3,
            'output_tokens': 1,
          },
        },
      });
      expect(stream.meter.input, 20);
      expect(stream.meter.total, 21);
      event({
        'type': 'message_delta',
        'usage': {'input_tokens': 7, 'output_tokens': 8},
      });
      event({
        'type': 'message_delta',
        'usage': {'output_tokens': 8},
        'delta': {'stop_reason': 'end_turn'},
      });
      expect(stream.ended, isFalse);
      event({'type': 'message_stop'});
      expect(stream.ended, isTrue);
      expect(stream.failure, isNull);
      expect(stream.meter.responseId, 'msg_123');
      expect(stream.meter.returnedModel, 'claude-actual');
      expect(stream.meter.fresh, 7);
      expect(stream.meter.cache, 12);
      expect(stream.meter.written, 3);
      expect(stream.meter.input, 22);
      expect(stream.meter.output, 8);
      expect(stream.meter.total, 30);
    },
  );

  test('Only hosted activities and citations enter UI, never raw content', () {
    void block(Json b) =>
        event({'type': 'content_block_start', 'content_block': b});
    block({'type': 'tool_use', 'name': 'local_time', 'id': 'client'});
    block({'type': 'thinking', 'thinking': 'private', 'signature': 'opaque'});
    expect(activity, isEmpty);
    block({'type': 'server_tool_use', 'name': 'web_search', 'id': 'a'});
    expect(activity.single['status'], 'running');
    block({
      'type': 'web_search_tool_result',
      'tool_use_id': 'a',
      'content': [
        {
          'type': 'web_search_result',
          'url': 'https://example.invalid/result',
          'title': '来源',
          'encrypted_content': 'opaque',
        },
      ],
    });
    event({
      'type': 'content_block_delta',
      'delta': {
        'type': 'citations_delta',
        'citation': {
          'url': 'https://example.invalid/other',
          'title': '引用',
          'cited_text': 'private',
        },
      },
    });
    expect(activity.last['status'], 'completed');
    expect(activity.last['sources'], hasLength(2));
    block({'type': 'server_tool_use', 'name': 'web_fetch', 'id': 'b'});
    block({
      'type': 'web_fetch_tool_result',
      'tool_use_id': 'b',
      'content': {
        'type': 'web_fetch_result',
        'url': 'https://example.invalid/page',
        'content': {'data': 'private'},
      },
    });
    expect(activity.last['type'], 'web_fetch');
    expect(
      activity.last['sources'].single['url'],
      'https://example.invalid/page',
    );
    block({
      'type': 'server_tool_use',
      'name': 'bash_code_execution',
      'id': 'c',
    });
    block({
      'type': 'bash_code_execution_tool_result',
      'tool_use_id': 'c',
      'content': {
        'type': 'bash_code_execution_result',
        'stdout': 'private',
        'return_code': 0,
      },
    });
    expect(activity.last['type'], 'code_interpreter');
    expect(activity.last['status'], 'completed');
    expect(jsonEncode(activity), isNot(contains('private')));
    expect(jsonEncode(activity), isNot(contains('opaque')));
  });

  for (final (reason, code) in [
    ('max_tokens', 'length'),
    ('refusal', 'content_filter'),
    ('model_context_window_exceeded', 'context_length'),
    ('pause_turn', 'incomplete'),
  ]) {
    test('Message stop must preserve $reason as an unsuccessful outcome', () {
      event({
        'type': 'message_delta',
        'delta': {'stop_reason': reason},
        'usage': {'output_tokens': 12},
      });
      event({'type': 'message_stop'});
      expect(stream.ended, isTrue);
      expect(stream.failure?.code, code);
      expect(stream.meter.output, 12);
    });
  }

  test('Hosted failures and streamed errors cannot leak upstream messages', () {
    event({
      'type': 'content_block_start',
      'content_block': {
        'type': 'code_execution_tool_result',
        'tool_use_id': 'bad',
        'content': {
          'type': 'code_execution_tool_result_error',
          'error_code': 'private',
        },
      },
    });
    expect(activity.single['status'], 'failed');
    expect(stream.failure?.code, 'code_interpreter');
    event({
      'type': 'error',
      'error': {'type': 'api_error', 'message': 'private'},
    });
    expect(stream.ended, isTrue);
    expect(stream.failure?.code, 'code_interpreter');
    expect(stream.failure?.message, isNot(contains('private')));
    expect(jsonEncode(activity), isNot(contains('private')));
  });
}
