import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/problem.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/infrastructure/api/http_request.dart';
import 'package:luma_agent/infrastructure/api/replay.dart';

/// SDK substitute for intentionally abbreviated or malformed SSE fixtures.
/// Keep real option, replay, metering, budget and tool logic under test.
/// The native codec and stream bridge run separately in aimux_*_test.dart.
class SyntheticApi extends ModelApi {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 18);
  final _replay = <Json>[];
  late final _extensions = ProviderReplay(gateway);

  SyntheticApi(super.gateway, super.history, super.test) {
    if (!gateway.responses && !test) {
      input.insert(0, {'role': 'system', 'content': gateway.instructions});
    }
  }

  @override
  void stop() {
    stopped = true;
    _client.close(force: true);
  }

  @override
  Future<void> close() async => _client.close(force: true);

  Json _function(Json tool) {
    final fields = {
      'name': tool['name'],
      if (tool['description'] != null) 'description': tool['description'],
      'parameters': tool['inputSchema'],
    };
    return {
      'type': 'function',
      if (gateway.responses) ...fields else 'function': fields,
    };
  }

  @override
  Future<void> send(ModelStep step) async {
    final g = gateway;
    final state = step.stream;
    _replay.clear();
    final body = <String, dynamic>{
      'model': g.model,
      'stream': true,
      if (g.responses) ...{
        'input': input,
        'store': false,
        if (!test) 'instructions': g.instructions,
      } else ...{
        'messages': input,
        'stream_options': {'include_usage': true},
      },
      if (step.functions.isNotEmpty)
        'tools': step.functions.map(_function).toList(),
    };
    _extensions.apply(body);
    const timeout = Duration(seconds: 5);
    final req = await post(
      _client,
      g,
      g.responses ? '/responses' : '/chat/completions',
    );
    if (stopped) {
      req.abort();
      return;
    }
    final res = await sendBody(
      req,
      body,
      step.meter,
      test: test,
    ).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw await httpProblem(res, g);
    }
    final chatCalls = <int, Json>{};
    await for (final line
        in res
            .timeout(timeout)
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (stopped) return;
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty) continue;
      if (data == '[DONE]') {
        state.ended = true;
        break;
      }
      final event = jsonDecode(data) as Json;
      _extensions.observe(event);
      state.observe(event);
      if (stopped) return;
      if (g.responses) {
        switch (event['type']) {
          case 'response.output_text.delta':
            step.emit(event['delta']);
          case 'response.output_item.done':
            _replay.add(event['item']);
          case 'response.completed':
            final output = event['response']?['output'];
            if (output is List && output.isNotEmpty) {
              // Final output is authoritative, regardless of streamed indices.
              _replay
                ..clear()
                ..addAll(output.cast<Json>());
            }
        }
        if (state.ended) break;
      } else {
        final choice = (event['choices'] as List?)?.firstOrNull;
        final delta = choice?['delta'];
        step.emit(delta?['content']);
        for (final part in delta?['tool_calls'] ?? []) {
          final call = chatCalls.putIfAbsent(
            part['index'] ?? 0,
            () => {'arguments': StringBuffer()},
          );
          call['id'] = part['id'] ?? call['id'];
          call['name'] = part['function']?['name'] ?? call['name'];
          call['arguments'].write(part['function']?['arguments'] ?? '');
        }
        // Keep reading independent usage frames after finish_reason.
        if (event['error'] != null || event['type'] == 'error') break;
      }
    }
    if (stopped || !state.ended || state.failure != null) return;
    if (g.responses) {
      for (final item in _replay) {
        if (item['type'] == 'function_call') {
          step.calls.add(
            ToolCall(item['call_id'], item['name'], item['arguments']),
          );
        }
      }
    } else {
      for (final call in chatCalls.values) {
        step.calls.add(
          ToolCall(call['id'], call['name'], call['arguments'].toString()),
        );
      }
    }
  }

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) {
    if (gateway.responses) {
      for (final c in calls) {
        input.add({
          'type': 'function_call',
          'name': c.name,
          'call_id': c.id,
          'arguments': c.arguments,
        });
      }
      for (final (i, c) in calls.indexed) {
        input.add({
          'type': 'function_call_output',
          'call_id': c.id,
          'output': results[i],
        });
      }
    } else {
      input.add({
        'role': 'assistant',
        'content': step.output.toString(),
        'tool_calls': [
          for (final c in calls)
            {
              'id': c.id,
              'type': 'function',
              'function': {'name': c.name, 'arguments': c.arguments},
            },
        ],
      });
      for (final (i, c) in calls.indexed) {
        input.add({
          'role': 'tool',
          'tool_call_id': c.id,
          'content': results[i],
        });
      }
    }
  }
}
