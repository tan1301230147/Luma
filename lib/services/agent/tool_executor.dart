import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../data.dart';
import '../../native_core.dart';
import '../skills/skill_python.dart';
import 'activity.dart';
import 'interactive_tools.dart';
import 'problem.dart';

part 'native_tool_policy.dart';

String calculate(String expression) {
  final bytes = utf8.encode(expression);
  if (bytes.length > 256) return '表达式过长';
  final fn = openCore()
      .lookupFunction<
        Double Function(Pointer<Uint8>, UintPtr),
        double Function(Pointer<Uint8>, int)
      >('luma_calculate');
  final p = calloc<Uint8>(bytes.length + 1);
  try {
    p.asTypedList(bytes.length).setAll(0, bytes);
    final n = fn(p, bytes.length);
    return n.isFinite
        ? n.toString().replaceFirst(RegExp(r'\.0$'), '')
        : '无法计算，请检查表达式或除数';
  } finally {
    calloc.free(p);
  }
}

const _probeCalculation = {
  'type': 'function',
  'name': 'calculate',
  'description':
      'Calculate a numeric expression. Supports + - * / and parentheses.',
  'inputSchema': {
    'type': 'object',
    'properties': {
      'expression': {'type': 'string'},
    },
    'required': ['expression'],
    'additionalProperties': false,
  },
};
const _localTime = {
  'type': 'function',
  'name': 'local_time',
  'description':
      'Get the current device date, time, weekday and UTC offset when needed. '
      'Reuse a prior result for the same date reference. Refresh for current time or when the date may have changed.',
  'inputSchema': {
    'type': 'object',
    'properties': <String, dynamic>{},
    'additionalProperties': false,
  },
};

String _clock(DateTime now) {
  final minutes = now.timeZoneOffset.inMinutes;
  String two(int n) => n.toString().padLeft(2, '0');
  final sign = minutes < 0 ? '-' : '+';
  return '${now.toString().substring(0, 19)} 星期${'一二三四五六日'[now.weekday - 1]} '
      'UTC$sign${two(minutes.abs() ~/ 60)}:${two(minutes.abs() % 60)}';
}

const _search = {
  'type': 'function',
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

// Keep display sources separate from the bounded model-facing snippets.
String _searchContext(List results) {
  String clip(String text, int limit) {
    final runes = text.runes.take(limit + 1).toList();
    return runes.length <= limit
        ? text
        : '${String.fromCharCodes(runes.take(limit))}…';
  }

  final items = <Json>[];
  final seen = <String>{};
  for (final row in results.whereType<Map>()) {
    final url = row['url'] ?? row['link'];
    if (url is! String || url.length > 4096 || !seen.add(url)) continue;
    final item = <String, dynamic>{'url': url};
    for (final key in ['title', 'date', 'publish_time', 'published_date']) {
      if (row[key] case final String text) {
        item[key] = clip(text, key == 'title' ? 120 : 40);
      }
    }
    for (final key in [
      'snippet',
      'summary',
      'description',
      'content',
      'text',
      'body',
    ]) {
      final value = row[key];
      if (value is String && value.trim().isNotEmpty) {
        item[key] = clip(value.trim(), 420);
        break;
      }
    }
    if (jsonEncode([...items, item]).length > 3600) continue;
    items.add(item);
    if (items.length == 5) break;
  }
  return jsonEncode(items);
}

typedef McpCaller = Future<String> Function(String name, Json input);
typedef SearchProvider = Future<List> Function(String query);

class ToolCall {
  final String id, name, arguments;
  final Json input;
  ToolCall._(this.id, this.name, this.arguments, this.input);

  factory ToolCall(Object? id, Object? name, Object? arguments) {
    if (id is! String || id.trim().isEmpty || name is! String) {
      throw const Problem('缺少工具名称或调用 ID', code: 'tool');
    }
    // The authorization preview, validated batch and executor must see the
    // same arguments, including nested lists owned by an SDK event.
    final raw = arguments is String ? arguments : jsonEncode(arguments);
    try {
      final input = jsonDecode(
        raw,
        reviver: (_, value) => switch (value) {
          Map map => Json.unmodifiable(map),
          List list => List.unmodifiable(list),
          _ => value,
        },
      );
      if (input is! Json) throw const Problem('工具参数必须为对象', code: 'tool');
      return ToolCall._(id, name, raw, input);
    } on FormatException {
      throw const Problem('工具参数不是有效的 JSON', code: 'tool');
    }
  }
}

/// Limits apply to client-executed calls only. The final request has no
/// callable functions. Provider-hosted tools never enter this executor.
class ToolExecutor {
  static const maxRounds = 4;
  static const maxCalls = 8;

  final ToolActivity activity;
  final SkillPython? python;
  final McpCaller? callMcp;
  final AskUser? askUser;
  late final List<Json> definitions;
  final bool Function() stopped;
  final Future<void> Function() checkBudget;
  final SearchProvider? search;
  final _seen = <String>{};
  final int _flags;
  late final List<String> _aliases;
  (List<ToolCall>, _ToolPlan)? _pending;

  ToolExecutor(
    Gateway g,
    this.activity,
    this.stopped,
    this.checkBudget, {
    required bool test,
    bool probe = false,
    required List<Json> mcpTools,
    this.python,
    this.callMcp,
    this.askUser,
    this.search,
  }) : _flags = _requestFlags(
         g,
         test,
         probe,
         python,
         mcpTools.isEmpty ? null : callMcp,
         askUser != null,
       ) {
    final selected = _select(_flags, 0);
    final mcp = test || probe || !g.uses('function') || mcpTools.isEmpty
        ? const <Json>[]
        : [
            for (final tool in mcpTools)
              Map<String, dynamic>.unmodifiable(tool),
          ];
    _aliases = mcp.isEmpty
        ? const []
        : [
            for (final tool in mcp)
              if (tool['name'] is String && tool['inputSchema'] is Map)
                tool['name'] as String
              else
                '',
          ];
    if (_aliases.isNotEmpty) {
      _validateBatch(_flags, 0, _aliases, const [], _seen, python);
    }
    definitions = _definitions(selected, python, mcp);
  }

  /// Use the same policy as dispatch before reserving the context window.
  static List<Json> preview(
    Gateway g, {
    SkillPython? python,
    required List<Json> mcpTools,
    required McpCaller callMcp,
    bool canAsk = false,
  }) {
    final flags = _requestFlags(
      g,
      false,
      false,
      python,
      mcpTools.isEmpty ? null : callMcp,
      canAsk,
    );
    return _definitions(_select(flags, 0), python, mcpTools);
  }

  static List<Json> _definitions(
    int selected,
    SkillPython? python,
    List<Json> mcp,
  ) => List.unmodifiable([
    if (selected & _calculate != 0) _probeCalculation,
    if (selected & _time != 0) _localTime,
    if (selected & _ask != 0) askDefinition,
    if (selected & _show != 0) resultDefinition,
    if (selected & _script != 0) Json.unmodifiable(python!.definition),
    if (selected & _searchRoute != 0) _search,
    if (selected & _mcp != 0) ...mcp,
  ]);

  List<Json> available(int step) =>
      step == 0 || _select(_flags, step) != 0 ? definitions : const [];

  /// Validate the entire batch before dispatch, including repeat call IDs.
  List<ToolCall> validate(int step, Iterable<ToolCall> calls) {
    _pending = null;
    final events = calls is List<ToolCall>
        ? calls
        : calls.take(_maxWords ~/ 4 + 1).toList();
    if (events.isEmpty) return const [];
    final plan = _validateBatch(_flags, step, _aliases, events, _seen, python);
    final batch = List<ToolCall>.unmodifiable([
      for (var i = 0; i < plan.count; i++) events[plan.slots[i] >> 8],
    ]);
    for (final call in batch) {
      _seen.add(call.id);
    }
    _pending = (batch, plan);
    return batch;
  }

  Future<List<String>> execute(
    List<ToolCall> calls, {
    void Function(int index, String type)? onStart,
    void Function(int index, String result)? onComplete,
  }) async {
    if (calls.isEmpty) return const [];
    final pending = _pending;
    if (pending == null || !identical(calls, pending.$1)) throw _unavailable;
    _pending = null;
    final results = <String>[];
    for (var i = 0; i < calls.length; i++) {
      if (stopped()) break;
      final call = calls[i];
      final dispatch = pending.$2.slots[i] & 0xff;
      final type = switch (dispatch & ~_budget) {
        _mcp => 'mcp',
        _searchRoute => 'web_search',
        _script => 'skill_python',
        _time => 'local_time',
        _ask => 'ask_user',
        _show => 'show_result',
        _calculate => 'calculate',
        _ => throw _unavailable,
      };
      final label = switch (type) {
        'mcp' =>
          'MCP · ${call.name.replaceFirst(RegExp(r'^mcp_[\w-]{16}_'), '')}',
        'web_search' => '联网搜索',
        'local_time' => '本地时间',
        'ask_user' => '询问用户',
        'show_result' => '展示结果卡片',
        'skill_python' => '本地 Python',
        _ => '计算器',
      };
      final query = type == 'web_search' ? call.input['query'] : null;
      onStart?.call(i, type);
      activity.update(call.id, type, 'running', label: label, query: query);
      if (stopped()) break;
      try {
        String? summary;
        List? sources;
        if (dispatch & _budget != 0) {
          await checkBudget();
          if (stopped()) break;
        }
        switch (type) {
          case 'mcp':
            try {
              results.add(await callMcp!(call.name, call.input));
            } on Problem {
              rethrow;
            } catch (_) {
              throw const Problem('MCP 工具调用失败，请检查服务连接和授权', code: 'mcp');
            }
          case 'web_search':
            sources = await search!(query).timeout(const Duration(seconds: 45));
            results.add(_searchContext(sources));
          case 'ask_user':
            final reply = await askUser!(Question.parse(call.input)!);
            results.add(reply);
            summary = reply == '{"skipped":true}' ? '已跳过提问' : '已提交回答';
          case 'show_result':
            results.add('Card displayed. Summarize the takeaway in text.');
            summary = call.input['title'];
          case 'local_time':
            final now = DateTime.now();
            results.add(_clock(now));
            summary = '本地时间 · ${now.toString().substring(0, 16)}';
          case 'skill_python':
            results.add(await python!.call(call.input));
            summary = '已运行本地 Python';
          case 'calculate':
            final expr = call.input['expression'] as String;
            final value = calculate(expr);
            results.add(value);
            summary = '计算器 · $expr = $value';
        }
        if (stopped()) break;
        onComplete?.call(i, results.last);
        activity.update(
          call.id,
          type,
          'completed',
          label: summary ?? label,
          summary: summary,
          sources: sources,
          card: type == 'show_result' ? call.input : null,
        );
      } catch (error) {
        if (!stopped()) {
          activity.update(call.id, type, 'failed', error: describe(error));
        }
        rethrow;
      }
    }
    return results;
  }
}
