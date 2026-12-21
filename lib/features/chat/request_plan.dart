import '../../data.dart';
import '../../infrastructure/api/tool_budget.dart';

typedef RequestPlan = ({List<Json> messages, String? warning});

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
  );
  return (
    messages: selection.messages..addAll(tail),
    warning: switch (selection.notice) {
      1 => '已根据上下文窗口省略较早的对话',
      2 => '较早的对话已在本机压缩为摘录',
      3 => '上下文窗口即将用满，可新建对话或调大窗口',
      _ => null,
    },
  );
}
