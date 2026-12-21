import '../../data.dart';
import '../../services/agent/problem.dart';

/// In-memory supplements to AIMux's normalized tool messages. The SDK still
/// builds every prompt, streams every delta and parses every function call.
class ProviderReplay {
  final bool replayOutput, persistent, toolSearch, webSearch;
  final bool chat;
  final _thought = StringBuffer();
  final _thoughts = <String, String>{};
  final _output = <Json>[];
  final _continued = <Json>[];
  int? _initialLength;

  ProviderReplay(Gateway g)
    : persistent = g.persistent,
      toolSearch = g.uses('tool_search'),
      webSearch = g.uses('web_search'),
      replayOutput = g.persistent || g.replayHosted,
      chat = g.protocol == 'chat' && !g.active.openAI;

  /// Only the pieces absent from the normalized SDK input. Usage estimates
  /// can inspect them without ever including them in a stored ledger record.
  Iterable<Json> get extraPrompt sync* {
    for (final text in _thoughts.values) {
      yield {'reasoning_content': text};
    }
    if (_thought.isNotEmpty) yield {'reasoning_content': _thought.toString()};
    for (final item in _continued.followedBy(_output)) {
      if (!const {
        'function_call',
        'function_call_output',
        'message',
      }.contains(item['type'])) {
        yield item;
      }
    }
  }

  bool _canReplay(Json item) => switch (item['type']) {
    'reasoning' || 'message' || 'function_call' => true,
    'tool_search_call' || 'tool_search_output' => toolSearch,
    'web_search_call' => webSearch,
    'clock_call' => persistent,
    _ => false,
  };

  void observe(Json event) {
    if (chat) {
      final choice = (event['choices'] as List?)?.firstOrNull;
      final thought = choice?['delta']?['reasoning_content'];
      if (thought is String) _thought.write(thought);
    }
    if (!replayOutput) return;
    if (event['type'] == 'response.output_item.done' && event['item'] is Json) {
      if (_canReplay(event['item'])) _output.add(event['item']);
    }
    if (event['type'] == 'response.completed') {
      final items = event['response']?['output'];
      if (items is List && items.isNotEmpty) {
        _output
          ..clear()
          ..addAll(items.whereType<Json>().where(_canReplay));
      }
    }
  }

  void apply(Json body) {
    if (chat) {
      final assistants = (body['messages'] as List? ?? [])
          .whereType<Json>()
          .where(
            (m) =>
                m['role'] == 'assistant' &&
                m['tool_calls'] is List &&
                (m['tool_calls'] as List).isNotEmpty,
          );
      if (_thought.isNotEmpty && assistants.isNotEmpty) {
        final id = assistants.last['tool_calls'].first['id'];
        if (id is String) _thoughts[id] = _thought.toString();
      }
      _thought.clear();
      for (final message in assistants) {
        final thought = _thoughts[message['tool_calls'].first['id']];
        if (thought != null) message['reasoning_content'] = thought;
      }
    }
    if (!replayOutput || body['input'] is! List) return;
    final input = body['input'] as List;
    _initialLength ??= input.length;
    if (_output.isEmpty) return;
    final ids = <String>{};
    final output = [
      for (final item in _output)
        if ((persistent ||
                item['type'] != 'reasoning' ||
                item['encrypted_content'] != null) &&
            (item['type'] != 'function_call' || ids.add(item['call_id'])))
          item,
    ];
    final results = input
        .whereType<Json>()
        .where(
          (item) =>
              item['type'] == 'function_call_output' &&
              ids.contains(item['call_id']),
        )
        .toList();
    if (ids.isEmpty ||
        results.length != ids.length ||
        results.map((r) => r['call_id']).toSet().length != ids.length) {
      throw const Problem('无法匹配工具结果，已停止续调', code: 'tool');
    }
    _continued
      ..addAll(output)
      ..addAll(results);
    body['input'] = [...input.take(_initialLength!), ..._continued];
    _output.clear();
  }
}
