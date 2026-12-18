import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../data.dart';
import '../../native_core.dart';
import 'activity.dart';
import 'problem.dart';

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

const tools = [
  {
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
  },
  {
    'type': 'function',
    'name': 'local_time',
    'description': 'Return local date and time on this device.',
    'inputSchema': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'additionalProperties': false,
    },
  },
];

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
    Object? input = arguments;
    if (arguments is String) {
      try {
        input = jsonDecode(arguments);
      } on FormatException {
        throw const Problem('工具参数不是有效的 JSON', code: 'tool');
      }
    }
    if (input is! Map) throw const Problem('工具参数必须为对象', code: 'tool');
    return ToolCall._(
      id,
      name,
      arguments is String ? arguments : jsonEncode(input),
      Json.from(input),
    );
  }
}

/// Limits apply to client-executed calls only. The final request has no
/// callable functions. Provider-hosted tools never enter this executor.
class ToolExecutor {
  static const maxRounds = 4;
  static const maxCalls = 8;

  final ToolActivity activity;
  final McpCaller? callMcp;
  final List<Json> definitions;
  final bool Function() stopped;
  final Future<void> Function() checkBudget;
  final SearchProvider? search;
  final _seen = <String>{};

  ToolExecutor(
    Gateway g,
    this.activity,
    this.stopped,
    this.checkBudget, {
    required bool test,
    required List<Json> mcpTools,
    this.callMcp,
    this.search,
  }) : definitions = test
           ? []
           : [
               if (g.localTools) ...tools,
               if (g.kimiSearch) _search,
               if (callMcp != null) ...mcpTools,
             ] {
    if (!test &&
        mcpTools.isNotEmpty &&
        (callMcp == null ||
            mcpTools.any(
              (tool) =>
                  tool['name'] is! String ||
                  !RegExp(
                    r'^mcp_[A-Za-z0-9_-]{1,60}$',
                  ).hasMatch(tool['name']) ||
                  tool['inputSchema'] is! Map,
            ) ||
            definitions.map((t) => t['name']).toSet().length !=
                definitions.length)) {
      throw const Problem('MCP 工具配置无效，或未提供审批入口', code: 'mcp');
    }
  }

  List<Json> available(int step) => step < maxRounds ? definitions : const [];

  /// Validate the entire batch before dispatch, including repeat call IDs.
  List<ToolCall> validate(int step, Iterable<ToolCall> calls) {
    final allowed = available(step).map((t) => t['name']).toSet();
    final batch = <String, ToolCall>{};
    for (final call in calls) {
      if (allowed.isEmpty) throw const Problem('已达到工具调用限制', code: 'tool_limit');
      if (!allowed.contains(call.name)) {
        throw const Problem('模型请求了不可用的工具', code: 'tool');
      }
      final previous = batch[call.id];
      if (_seen.contains(call.id) ||
          previous != null &&
              (previous.name != call.name ||
                  previous.arguments != call.arguments)) {
        throw const Problem('模型重复使用了工具调用 ID，已停止执行', code: 'tool');
      }
      if (call.name == 'kimi_search' &&
          (call.input['query'] is! String ||
              (call.input['query'] as String).trim().isEmpty)) {
        throw const Problem('搜索词无效', code: 'tool');
      }
      if (call.name == 'calculate' && call.input['expression'] is! String) {
        throw const Problem('计算表达式无效', code: 'tool');
      }
      batch[call.id] = call;
      if (batch.length > maxCalls) {
        throw const Problem('已达到工具调用限制', code: 'tool_limit');
      }
    }
    _seen.addAll(batch.keys);
    return batch.values.toList();
  }

  Future<List<String>> execute(List<ToolCall> calls) async {
    final results = <String>[];
    for (final call in calls) {
      if (stopped()) break;
      final mcp = call.name.startsWith('mcp_');
      final type = mcp
          ? 'mcp'
          : call.name == 'kimi_search'
          ? 'web_search'
          : call.name;
      final label = switch (type) {
        'mcp' =>
          'MCP · ${call.name.replaceFirst(RegExp(r'^mcp_[\w-]{16}_'), '')}',
        'web_search' => '联网搜索',
        'local_time' => '本地时间',
        _ => '计算器',
      };
      final query = type == 'web_search' ? call.input['query'] : null;
      activity.update(call.id, type, 'running', label: label, query: query);
      if (stopped()) break;
      try {
        String? summary;
        List? sources;
        if (type == 'web_search' || mcp) {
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
            results.add(jsonEncode(sources));
          case 'local_time':
            final now = DateTime.now();
            results.add('$now ${now.timeZoneName}');
            summary = '本地时间 · ${now.toString().substring(0, 16)}';
          case 'calculate':
            final expr = call.input['expression'] as String;
            final value = calculate(expr);
            results.add(value);
            summary = '计算器 · $expr = $value';
        }
        if (stopped()) break;
        activity.update(
          call.id,
          type,
          'completed',
          label: summary ?? label,
          summary: summary,
          sources: sources,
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
