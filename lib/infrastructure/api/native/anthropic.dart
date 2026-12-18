import '../../../data.dart';
import '../../../services/agent/problem.dart';
import '../../../services/agent/stream.dart';

/// AIMux owns the request, including Messages serialization and client tools.
void applyAnthropicOptions(Json body, Gateway g, bool test) {
  if (test) {
    body.remove('tools');
    return;
  }
  body['max_tokens'] = g.outputBudget;
  if (g.effort.isNotEmpty) {
    body['output_config'] = {
      ...?body['output_config'] as Map?,
      'effort': g.effort,
    };
  }
  // Basic web tools don't implicitly opt a user into code execution.
  final hosted = <Json>[
    if (g.uses('web_search'))
      {'type': 'web_search_20250305', 'name': 'web_search'},
    if (g.uses('web_fetch'))
      {'type': 'web_fetch_20250910', 'name': 'web_fetch'},
    if (g.uses('code_interpreter'))
      {'type': 'code_execution_20250825', 'name': 'code_execution'},
  ];
  if (hosted.isNotEmpty) {
    final tools = body['tools'] as List? ?? const [];
    body['tools'] = [
      ...tools,
      for (final item in hosted)
        if (!tools.any((t) => t['name'] == item['name'])) item,
    ];
  }
}

/// Observe only accounting, activities and completion. AIMux consumes the SSE.
void observeAnthropicEvent(Json event, StreamState stream) {
  switch (event['type']) {
    case 'message_start':
      final message = event['message'];
      if (message is! Json) return;
      if (message['id'] is String) stream.meter.responseId = message['id'];
      if (message['model'] is String) {
        stream.meter.returnedModel = message['model'];
      }
      _usage(stream, message['usage']);
    case 'message_delta':
      _usage(stream, event['usage']);
      final delta = event['delta'];
      if (delta is! Json) return;
      final reason = delta['stop_reason'];
      stream.failure ??= switch (reason) {
        'model_context_window_exceeded' => const Problem(
          '已达到 Claude 上下文长度上限，请缩短输入',
          code: 'context_length',
        ),
        'refusal' => finishProblem('content_filter'),
        'pause_turn' => const Problem(
          'Claude 服务端工具已暂停，回复未完成',
          code: 'incomplete',
        ),
        _ => finishProblem(reason),
      };
    case 'message_stop':
      stream.ended = true;
    case 'error':
      stream.failure ??= providerProblem(event['error']);
      stream.ended = true;
    case 'content_block_start':
      final block = event['content_block'];
      if (block is Json) _activity(stream, block);
    case 'content_block_delta':
      final delta = event['delta'];
      if (delta is Json && delta['type'] == 'citations_delta') {
        stream.activity.citations([
          delta['citation'],
        ], '${stream.step}:citations');
      }
  }
}

/// Anthropic reports uncached input separately. Merge cumulative snapshots
/// before translating to Meter's inclusive input count.
void _usage(StreamState stream, Object? frame) {
  if (frame is! Json) return;
  final usage = stream.anthropicUsage;
  for (final key in const [
    'input_tokens',
    'output_tokens',
    'cache_creation_input_tokens',
    'cache_read_input_tokens',
  ]) {
    final value = stream.meter.count(frame[key]);
    if (value != null) usage[key] = value;
  }
  final fresh = usage['input_tokens'] as int?;
  stream.meter.raw({
    'cost_usd': ?frame['cost_usd'],
    ...usage,
    if (fresh != null) ...{
      'prompt_cache_miss_tokens': fresh,
      'input_tokens':
          fresh +
          (usage['cache_read_input_tokens'] ?? 0) +
          (usage['cache_creation_input_tokens'] ?? 0),
    },
  });
}

String? _hostedType(Object? name) => switch (name) {
  'web_search' => 'web_search',
  'web_fetch' => 'web_fetch',
  'code_execution' ||
  'bash_code_execution' ||
  'text_editor_code_execution' => 'code_interpreter',
  _ => null,
};

void _activity(StreamState stream, Json block) {
  final kind = block['type'];
  if (kind == 'text') {
    stream.activity.citations(block['citations'], '${stream.step}:citations');
    return;
  }
  final start = kind == 'server_tool_use';
  if (!start && !(kind is String && kind.endsWith('_tool_result'))) return;
  final id = block[start ? 'id' : 'tool_use_id'];
  if (id is! String || id.isEmpty) return;
  final type = start
      ? _hostedType(block['name'])
      : stream.anthropicTools[id] ??
            _hostedType((kind as String).replaceFirst('_tool_result', ''));
  if (type == null) return;
  final key = '${stream.step}:$type:$id';
  if (start) {
    stream.anthropicTools[id] = type;
    stream.activity.update(key, type, 'running');
    return;
  }
  final content = block['content'];
  final failed =
      content is Json &&
      (content['error_code'] != null ||
          content['type'].toString().endsWith('_error'));
  Problem? error;
  if (failed) {
    error = type == 'code_interpreter'
        ? interpreterError
        : Problem('${toolLabels[type]}失败，请检查 Claude 工具权限', code: type);
    stream.failure ??= error;
  }
  stream.activity.update(
    key,
    type,
    failed ? 'failed' : 'completed',
    sources: switch (type) {
      'web_search' => content,
      'web_fetch' => [content],
      _ => null,
    },
    error: error?.message,
  );
}
