import '../../data.dart';
import '../../services/agent/problem.dart';

/// In-memory supplements to AIMux's normalized tool messages. The SDK still
/// builds every prompt, streams every delta and parses every function call.
class ProviderReplay {
  final bool persistent;
  final bool chat;
  final _thought = StringBuffer();
  final _thoughts = <String, String>{};
  final _output = <Json>[];
  final _continued = <Json>[];
  int? _initialLength;

  ProviderReplay(Gateway g)
    : persistent = g.persistent,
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

  void observe(Json event) {
    if (chat) {
      final choice = (event['choices'] as List?)?.firstOrNull;
      final thought = choice?['delta']?['reasoning_content'];
      if (thought is String) _thought.write(thought);
    }
    if (!persistent) return;
    if (event['type'] == 'response.output_item.done' && event['item'] is Json) {
      _output.add(event['item']);
    }
    if (event['type'] == 'response.completed') {
      final items = event['response']?['output'];
      if (items is List && items.isNotEmpty) {
        _output
          ..clear()
          ..addAll(items.cast<Json>());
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
    if (!persistent || body['input'] is! List) return;
    final input = body['input'] as List;
    _initialLength ??= input.length;
    if (_output.isEmpty) return;
    final ids = <String>{};
    final output = [
      for (final item in _output)
        if (item['type'] != 'function_call' || ids.add(item['call_id'])) item,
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
      throw const Problem('无法匹配持续推理的工具结果，已停止续调', code: 'tool');
    }
    _continued
      ..addAll(output)
      ..addAll(results);
    body['input'] = [...input.take(_initialLength!), ..._continued];
    _output.clear();
  }
}
