part of 'tool_executor.dart';

// Shared with core/src/tool_policy.rs. Each route is also a declaration bit.
const _calculate = 1, _time = 2, _script = 4, _searchRoute = 8, _mcp = 16;
const _budget = 32, _ask = 64, _show = 128;
const _maxWords = 262144;
const _invalidMcp = Problem('MCP 工具配置无效，或未提供审批入口', code: 'mcp');
const _limit = Problem('已达到工具调用限制', code: 'tool_limit');
const _unavailable = Problem('模型请求了不可用的工具', code: 'tool');

int _requestFlags(
  Gateway g,
  bool test,
  bool probe,
  SkillPython? python,
  McpCaller? approval,
  bool canAsk,
) {
  if (test) return 1;
  return (probe ? 2 : 0) |
      (g.uses('function') ? 4 : 0) |
      (g.uses('local_time') ? 8 : 0) |
      (g.uses('skill_python') ? 16 : 0) |
      (python != null && python.entries.isNotEmpty ? 32 : 0) |
      (g.kimiSearch ? 64 : 0) |
      (approval != null ? 128 : 0) |
      (canAsk && g.uses('ask_user') ? 256 : 0) |
      (g.uses('show_result') ? 512 : 0);
}

final class _ToolPlan extends Struct {
  @Int32()
  external int count;
  @Array(ToolExecutor.maxCalls)
  external Array<Uint32> slots;
}

final _select = openCore()
    .lookupFunction<Uint8 Function(Uint16, Int64), int Function(int, int)>(
      'luma_tool_select_v3',
      isLeaf: true,
    );

final _plan = openCore()
    .lookupFunction<
      _ToolPlan Function(Uint16, Int64, Pointer<Uint16>, UintPtr),
      _ToolPlan Function(int, int, Pointer<Uint16>, int)
    >('luma_tool_plan_v3');

// Only shape information crosses FFI. Script authorization depends on live
// skill state and is checked again by SkillPython before/after approval.
int _shape(ToolCall call, SkillPython? python, int flags, int step) {
  if (call.name == 'ask_user' || call.name == 'show_result') {
    final valid = call.name == 'ask_user'
        ? Question.parse(call.input) != null
        : ResultData.parse(call.input) != null;
    return valid ? 8 : 0;
  }
  if (call.name == 'skill_python' &&
      python != null &&
      _select(flags, step) & _script != 0) {
    try {
      python.validate(call.input);
      return 4;
    } on Problem {
      return 0;
    }
  }
  if (call.name == 'kimi_search') {
    final query = call.input['query'];
    return query is String && query.trim().isNotEmpty ? 2 : 0;
  }
  return call.input['expression'] is String ? 1 : 0;
}

/// The bounded wire format uses UTF-16 units for tool names. IDs and raw
/// argument strings are interned by exact equality within this batch only.
_ToolPlan _validateBatch(
  int flags,
  int step,
  List<String> aliases,
  List<ToolCall> calls,
  Set<String> seen,
  SkillPython? python,
) {
  var length = 1;
  for (final alias in aliases) {
    if (alias.length > 64) throw _invalidMcp;
    length += 1 + alias.length;
  }
  if (aliases.length > 0xffff || length > _maxWords) throw _invalidMcp;
  for (final call in calls) {
    length += 4 + (call.name.length > 64 ? 0 : call.name.length);
    if (length > _maxWords) throw _limit;
  }
  final ptr = malloc<Uint16>(length);
  try {
    final words = ptr.asTypedList(length);
    var pos = 0;
    void writeName(String name) {
      words[pos++] = name.length;
      for (var i = 0; i < name.length; i++) {
        words[pos++] = name.codeUnitAt(i);
      }
    }

    words[pos++] = aliases.length;
    for (final alias in aliases) {
      writeName(alias);
    }
    final ids = calls.length > 1 ? <String, int>{} : null;
    final arguments = calls.length > 1 ? <String, int>{} : null;
    for (final call in calls) {
      words[pos++] = seen.contains(call.id)
          ? 0
          : ids == null
          ? 1
          : (ids[call.id] ??= ids.length + 1);
      words[pos++] = arguments == null
          ? 1
          : (arguments[call.arguments] ??= arguments.length + 1);
      words[pos++] = _shape(call, python, flags, step);
      writeName(call.name.length > 64 ? '' : call.name);
    }
    final result = _plan(flags, step, ptr, pos);
    if (result.count < 0) {
      throw switch (result.count) {
        -2 => _invalidMcp,
        -3 => _limit,
        -4 => _unavailable,
        -5 => const Problem('模型重复使用了工具调用 ID，已停止执行', code: 'tool'),
        -6 => const Problem('搜索词无效', code: 'tool'),
        -7 => const Problem('计算表达式无效', code: 'tool'),
        -8 => const Problem('技能脚本或参数不可用', code: 'skill_python'),
        _ => const Problem('工具调用无效', code: 'tool'),
      };
    }
    return result;
  } finally {
    malloc.free(ptr);
  }
}
