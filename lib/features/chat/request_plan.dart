import '../../data.dart';
import '../../infrastructure/api/tool_budget.dart';

// Only omit hosted search for self-contained requests. Unknown intents,
// explicit lookups and time-sensitive tasks keep the configured capability.
final _needsSources = RegExp(
  r'https?://|www\.|搜索|查找|查询|查一下|查下|搜一下|搜搜|搜下|联网|上网|检索|核实|查证|出处|来源|引用|链接|官网|实时|最新|新闻|天气|股价|价格|今日|今天|最近|现在|当前|今年|近期|热搜|\d{4}年|'
  r'\b(web|browse|search|sources?|news|latest|today|current|online|verify|fetch|url)\b',
  caseSensitive: false,
);
final _localOnly = RegExp(
  r'^(?:请|麻烦)?(?:只|仅)(?:需|要)?(?:回复|输出|回答|返回)\s*(?:ok|好的|收到|你好|[0-9]{1,8}|[“「][^”」]{1,24}[”」])[。！!]?\s*$|'
  r'^(?:请)?(?:翻译|改写|润色|校对|总结|提取|整理)(?:下面|以下|这段|这篇|如下)[^：:\n]{0,30}[：:\n]|'
  r'^(?:hi|hello|你好|您好|早安|晚安|谢谢|多谢)[！!。,.，\s]*$',
  caseSensitive: false,
);
final _display = RegExp(r'genui|结果卡片|图表|清单|表格|时间线|对比图', caseSensitive: false);
final _example = RegExp(
  r'示例|举例|例子|演示|样例|示范|简单的对比图|demo|example',
  caseSensitive: false,
);

Gateway toolsForQuestion(Gateway g, String question) {
  if (!g.responses ||
      !g.active.openAI ||
      !g.uses('web_search') ||
      g.persistent ||
      g.active.searchOnly ||
      _needsSources.hasMatch(question)) {
    return g;
  }
  if (!_localOnly.hasMatch(question) &&
      !(g.uses('show_result') &&
          _display.hasMatch(question) &&
          _example.hasMatch(question))) {
    return g;
  }
  return g.withTools(
    g.enabledTools.where((tool) => tool != 'web_search').toList(),
  );
}

typedef RequestPlan = ({
  List<Json> messages,
  String? warning,
  String? compacted,
});

/// Select complete pairs using metadata before loading any binary data.
RequestPlan planRequest(
  Thread source,
  String text,
  List<Json> files,
  Gateway g, {
  bool retry = false,
  String? partial,
  bool compress = false,
  List<Json> functions = const [],
}) {
  final tail = <Json>[
    if (partial != null) ...[
      {'role': 'assistant', 'content': partial},
      {'role': 'user', 'content': '请从中断处继续，只输出后续内容，不重复前文。'},
    ],
  ];
  final includeClock =
      g.protocol == 'responses' &&
      !g.persistent &&
      !g.replayHosted &&
      partial == null &&
      functions.any((fn) => fn['name'] == 'local_time');
  // History is budgeted newest first. Charge only the most recent pair per ID.
  final clockIds = <String>{};
  final selection = requestContext(
    source,
    text,
    files,
    retry: retry,
    window: g.budget.input,
    reserved:
        estimateTokens(g.instructions) +
        estimateTokens(toolBudgetPayload(g, functions)) +
        16 +
        estimateMessageTokens(tail),
    compress: compress,
    historyItems: includeClock
        ? (version) => _clockHistory(version, g, clockIds)
        : null,
  );
  return (
    compacted: selection.compacted,
    messages: selection.messages..addAll(tail),
    warning: switch (selection.notice) {
      1 => '已根据上下文窗口省略较早的对话',
      2 => '较早的对话已在本机压缩为摘录',
      3 => '上下文窗口即将用满，可新建对话或调大窗口',
      _ => null,
    },
  );
}

List<Json> _clockHistory(AnswerVersion version, Gateway g, Set<String> ids) {
  final clock = version.initialClock;
  if (clock == null ||
      version.endpoint != g.url ||
      version.providerId != g.id ||
      version.model != g.model ||
      version.protocol != g.protocol ||
      !ids.add(clock.id)) {
    return const [];
  }
  final call = {'toolCallId': clock.id, 'toolName': 'local_time'};
  return [
    {
      'role': 'assistant',
      'content': [
        {...call, 'type': 'tool-call', 'input': <String, dynamic>{}},
      ],
    },
    {
      'role': 'tool',
      'content': [
        {
          ...call,
          'type': 'tool-result',
          'output': {'type': 'text', 'value': clock.output},
        },
      ],
    },
  ];
}
