import 'dart:math';
import '../../data.dart';

typedef RequestPlan = ({List<Json> messages, String? error, String? warning});

/// Select complete pairs using metadata before loading any binary data.
RequestPlan planRequest(
  Thread source,
  String text,
  List<Json> files,
  Gateway g, {
  bool retry = false,
  String? partial,
  bool compress = false,
}) {
  final candidates = Thread(g.url)
    ..turns.addAll(source.turns.take(source.turns.length - (retry ? 1 : 0)))
    ..turns.add(Turn(text, g.model, attachments: files));
  final reserve = estimateTokens(g.instructions) + 16;
  final tail = <Json>[
    if (partial != null) ...[
      {'role': 'assistant', 'content': partial},
      {'role': 'user', 'content': '请从中断处继续，只输出后续内容，不重复前文。'},
    ],
  ];
  final limit = g.inputBudget - reserve - estimateMessageTokens(tail);
  final necessary = estimateMessageTokens(
    candidates.context(maxTurns: 0, maxTokens: limit),
  );
  if (limit < necessary) {
    return (
      messages: <Json>[],
      error: '当前输入超过模型预算，请缩短内容或调整输入上限',
      warning: null,
    );
  }
  final max = candidates.turns.length;
  var selected = candidates.context(maxTokens: limit, maxTurns: max);
  String? warning;
  if (selected.length <
      1 +
          2 *
              candidates.turns
                  .take(max - 1)
                  .where((t) => t.current.successful)
                  .length) {
    warning = '已按输入预算省略较早的对话';
    final spare = min(512, limit - necessary - 12);
    if (compress && spare >= 64) {
      final summary = candidates.localSummary(
        maxTokens: limit - spare - 12,
        maxTurns: max,
        summaryTokens: spare,
      );
      if (summary.isNotEmpty) {
        selected = candidates.context(
          maxTokens: limit - spare - 12,
          maxTurns: max,
        );
        selected.first['content'] = '$summary\n\n${selected.first['content']}';
        warning = '较早的对话已在本机压缩为摘录';
      }
    }
  }
  final messages = <Json>[...selected, ...tail];
  if (warning == null &&
      reserve + estimateMessageTokens(messages) >= g.inputBudget * .8) {
    warning = '已接近模型输入预算的 80%，可新建对话或调整上下文';
  }
  return (messages: messages, error: null, warning: warning);
}
