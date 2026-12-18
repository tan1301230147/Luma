import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'agent.dart' show tools, appendTools, Problem;
import 'meter.dart';
import 'data.dart';

/// Direct SSE for desktop and requests requiring lossless provider-specific replay.
class DesktopApi {
  HttpClient? _client;
  bool _stopped = false;
  void stop() {
    _stopped = true;
    _client?.close(force: true);
  }

  Future<void> run(
    Gateway g,
    List<Json> history,
    void Function(String) delta,
    void Function(String) note, {
    required bool test,
    required Ledger? ledger,
    required void Function() saveFailed,
  }) async {
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 18);
    final responses = g.responses;
    final input = [...history];
    final system = g.instructions;
    if (!responses && !test) {
      input.insert(0, {'role': 'system', 'content': system});
    }
    try {
      for (int step = 0; step < 5 && !_stopped; step++) {
        final enableTools = (g.localTools || g.kimiSearch) && !test && step < 4;
        final body = <String, dynamic>{
          'model': g.model,
          'stream': true,
          if (responses) ...{
            'input': input,
            'store': false,
            if (!test) 'instructions': system,
          } else ...{
            'messages': input,
            'stream_options': {'include_usage': true},
          },
          if (enableTools)
            'tools': [
              for (final t in [
                if (g.localTools) ...tools,
                if (g.kimiSearch) _search,
              ])
                if (responses)
                  {
                    'type': 'function',
                    'name': t['name'],
                    'description': t['description'],
                    'parameters': t['inputSchema'],
                  }
                else
                  {
                    'type': 'function',
                    'function': {
                      'name': t['name'],
                      'description': t['description'],
                      'parameters': t['inputSchema'],
                    },
                  },
            ],
        };
        g.applyOptions(body, test: test);
        final replay = <Json>[];
        final thought = StringBuffer();
        final m = Meter(g, test);
        Future<void> save(String state) async {
          try {
            await ledger?.add(m.finish(state));
          } catch (_) {
            saveFailed();
          }
        }

        await save('进行中');
        var success = false;
        final calls = <int, Json>{};
        final output = StringBuffer();
        void emit(String? s) {
          if (s != null && s.isNotEmpty) {
            m.first ??= m.clock.elapsedMilliseconds;
            output.write(s);
            delta(s);
          }
        }

        try {
          if (_stopped) return;
          m.clock
            ..reset()
            ..start();
          final url = Uri.parse(
            '${g.url}/${responses ? 'responses' : 'chat/completions'}',
          );
          final req = await client.postUrl(url);
          req.followRedirects = false;
          req.headers.contentType = ContentType.json;
          req.headers.set('Accept', 'text/event-stream');
          if (g.key.isNotEmpty) {
            req.headers.set('Authorization', 'Bearer ${g.key}');
          }
          req.add(utf8.encode(jsonEncode(body)));
          final timeout = !test && g.persistent
              ? const Duration(hours: 24)
              : Duration(seconds: test ? 30 : 100);
          final res = await req.close().timeout(timeout);
          m.status = res.statusCode;
          m.requestId =
              res.headers['x-request-id']?.firstOrNull ??
              res.headers['request-id']?.firstOrNull;
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw HttpException('HTTP ${res.statusCode}');
          }
          var ended = false;
          await for (final line
              in res
                  .timeout(timeout)
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())) {
            if (_stopped) return;
            if (!line.startsWith('data:')) continue;
            final data = line.substring(5).trim();
            if (data == '[DONE]') {
              ended = true;
              break;
            }
            if (data.isEmpty) continue;
            final event = jsonDecode(data) as Json;
            final obj = event['response'] ?? event;
            m.responseId = obj['id'] ?? m.responseId;
            m.returnedModel = obj['model'] ?? m.returnedModel;
            if (obj['usage'] is Map) m.raw(obj['usage']);
            if (event['error'] != null ||
                [
                  'error',
                  'response.failed',
                  'response.incomplete',
                ].contains(event['type'])) {
              throw Problem('模型未能完成回复');
            }
            if (responses) {
              if (event['type'] == 'response.web_search_call.completed') {
                note('已联网搜索');
              }
              if (g.persistent &&
                  event['type'] == 'response.output_item.done') {
                replay.add(event['item'] as Json);
              }
              if (event['type'] == 'response.output_text.delta') {
                emit(event['delta']);
              }
              if (event['type'] == 'response.output_item.done' &&
                  event['item']?['type'] == 'function_call') {
                final item = event['item'];
                calls[event['output_index'] ?? calls.length] = {
                  'id': item['call_id'],
                  'name': item['name'],
                  'arguments': item['arguments'],
                };
              }
              if (event['type'] == 'response.completed') {
                if (g.persistent &&
                    obj['output'] is List &&
                    (obj['output'] as List).isNotEmpty) {
                  // The final output is authoritative, even when earlier events
                  // omitted output_index. Do not run a function twice.
                  calls.clear();
                  replay
                    ..clear()
                    ..addAll((obj['output'] as List).cast<Json>());
                  for (final (index, item) in replay.indexed) {
                    if (item['type'] == 'function_call') {
                      calls[index] = {
                        'id': item['call_id'],
                        'name': item['name'],
                        'arguments': item['arguments'],
                      };
                    }
                  }
                }
                ended = true;
                break;
              }
            } else {
              final choice = (event['choices'] as List?)?.firstOrNull;
              if (choice?['finish_reason'] != null) ended = true;
              final d = choice?['delta'];
              emit(d?['content']);
              if (d?['reasoning_content'] is String && !g.active.openAI) {
                thought.write(d['reasoning_content']);
              }
              for (final call in d?['tool_calls'] ?? []) {
                final c = calls.putIfAbsent(
                  call['index'] ?? 0,
                  () => {'arguments': ''},
                );
                c['id'] = call['id'] ?? c['id'];
                c['name'] = call['function']?['name'] ?? c['name'];
                c['arguments'] =
                    (c['arguments'] as String) +
                    (call['function']?['arguments'] ?? '');
              }
            }
          }
          if (_stopped) return;
          if (!ended || output.isEmpty && calls.isEmpty) {
            throw Problem('未收到完整流式回复');
          }
          success = true;
        } finally {
          await save(
            _stopped
                ? '已停止'
                : success
                ? '成功'
                : '失败',
          );
        }
        if (calls.isEmpty) return;
        if (!enableTools || calls.length > 8) throw Problem('已达到工具调用限制');
        final actions = [
          for (final c in calls.values)
            <String, dynamic>{
              'toolCallId': c['id'],
              'toolName': c['name'],
              'input': jsonDecode(c['arguments']),
            },
        ];
        final outputs = <String>[];
        for (final action in actions) {
          if (_stopped) return;
          if (g.kimiSearch && action['toolName'] == 'kimi_search') {
            final input = action['input'];
            if (input is! Map ||
                input['query'] is! String ||
                (input['query'] as String).trim().isEmpty) {
              throw Problem('搜索词无效');
            }
            outputs.add(
              await _searchKimi(
                client,
                g,
                input['query'],
              ).timeout(const Duration(seconds: 45)),
            );
            if (_stopped) return;
            note('已联网搜索');
          } else {
            if (!g.localTools) throw Problem('本地工具已关闭');
            final result = <Json>[];
            appendTools([action], result, note);
            outputs.add(result.last['content'][0]['output']['value']);
          }
        }
        if (g.persistent) input.addAll(replay);
        if (!responses) {
          input.add({
            'role': 'assistant',
            'content': output.toString(),
            if (thought.isNotEmpty) 'reasoning_content': thought.toString(),
            'tool_calls': [
              for (final c in calls.values)
                {
                  'id': c['id'],
                  'type': 'function',
                  'function': {'name': c['name'], 'arguments': c['arguments']},
                },
            ],
          });
        }
        for (final (i, c) in calls.values.indexed) {
          final value = outputs[i];
          if (responses) {
            if (!g.persistent) {
              input.add({
                'type': 'function_call',
                'name': c['name'],
                'call_id': c['id'],
                'arguments': c['arguments'],
              });
            }
            input.add({
              'type': 'function_call_output',
              'call_id': c['id'],
              'output': value,
            });
          } else {
            input.add({
              'role': 'tool',
              'tool_call_id': c['id'],
              'content': value,
            });
          }
        }
      }
    } finally {
      client.close(force: true);
      _client = null;
    }
  }
}

const _search = {
  'name': 'kimi_search',
  'description':
      'Search the web for current information. Cite relevant source URLs.',
  'inputSchema': {
    'type': 'object',
    'properties': {
      'query': {'type': 'string'},
    },
    'required': ['query'],
    'additionalProperties': false,
  },
};

Future<String> _searchKimi(HttpClient client, Gateway g, String query) async {
  final request = await client.postUrl(Uri.parse('${g.url}/tools/search_pro'));
  request.followRedirects = false;
  request.headers.contentType = ContentType.json;
  if (g.key.isNotEmpty) request.headers.set('Authorization', 'Bearer ${g.key}');
  request.add(
    utf8.encode(
      jsonEncode({'text_query': query, 'limit': 5, 'timeout_seconds': 30}),
    ),
  );
  final response = await request.close();
  if (response.statusCode != 200) throw Problem('联网搜索失败，请检查 Kimi 搜索权限或关闭联网搜索');
  final result = jsonDecode(await utf8.decoder.bind(response).join());
  if (result is! Map || result['search_results'] is! List) {
    throw Problem('搜索接口未返回有效结果');
  }
  return jsonEncode(result['search_results']);
}
