part of 'conversation.dart';

/// The native planner sees only scalar costs. Assembly and excerpts use the
/// original Dart strings and attachment references, never decoded copies.
class _Selection {
  final List<Turn> recent;
  final ContextPlan plan;
  final String question;
  final List<ConversationData> files;

  final List<List<ConversationData>> extras;
  _Selection(this.recent, this.plan, this.question, this.files, this.extras);

  List<ConversationData> get messages => [
    for (var i = plan.keep - 1; i >= 0; i--) ...[
      {
        'role': 'user',
        'content': recent[i].question,
        if (recent[i].attachments.isNotEmpty)
          'attachments': recent[i].attachments,
      },
      ...extras[i],
      {'role': 'assistant', 'content': recent[i].answer},
    ],
    {
      'role': 'user',
      'content': question,
      if (files.isNotEmpty) 'attachments': List.of(files),
    },
  ];

  String get summary {
    if (plan.excerpts == 0) return '';
    final result = StringBuffer('此前对话摘录（仅供参考）');
    for (var i = plan.keep + plan.excerpts - 1; i >= plan.keep; i--) {
      final t = recent[i];
      final q = _excerpt(t.question, plan.share ~/ 3);
      final a = _excerpt(t.answer, plan.share - estimateTokens(q));
      result.write('\n提问　$q\n回答　$a');
    }
    return result.toString();
  }
}

_Selection _selectHistory(
  List<Turn> turns,
  int end,
  String question,
  List<ConversationData> files,
  int maxTurns,
  int window,
  int reserved,
  int summary, {
  List<ConversationData> Function(AnswerVersion)? historyItems,
}) {
  final extras = <List<ConversationData>>[];
  final current = _sum(4 + estimateTokens(question), _payloadTokens(files));
  final recent = <Turn>[];
  final costs = <int>[];
  // Grow only when every candidate examined so far was needed. A short
  // window must not scan all the text from a long, archived conversation.
  var batch = 16;
  while (true) {
    while (end > 0 && recent.length < batch) {
      final turn = turns[--end];
      final selected = turn.current;
      if (!selected.successful) continue;
      recent.add(turn);
      final items = historyItems?.call(selected) ?? const <ConversationData>[];
      extras.add(items);
      costs.add(
        _sum(
          8 +
              turn._questionTokens +
              selected._answerTokens +
              estimateMessageTokens(items),
          _payloadTokens(turn.attachments),
        ),
      );
    }
    final plan = selectContext(
      costs,
      maxTurns: maxTurns,
      window: window,
      current: current,
      reserved: reserved,
      summary: summary,
    );
    if (end == 0 || plan.keep + plan.excerpts < recent.length) {
      return _Selection(recent, plan, question, files, extras);
    }
    batch *= 2;
  }
}

({List<ConversationData> messages, int notice, String? compacted})
requestContext(
  Thread thread,
  String question,
  List<ConversationData> files, {
  required bool retry,
  required int window,
  required int reserved,
  required bool compress,
  List<ConversationData> Function(AnswerVersion)? historyItems,
}) {
  final end = thread.turns.length - (retry ? 1 : 0);
  RangeError.checkNotNegative(end, 'history');
  final selection = _selectHistory(
    thread.turns,
    end,
    question,
    files,
    end,
    window,
    reserved,
    compress ? -1 : 0,
    historyItems: historyItems,
  );
  final messages = selection.messages;
  final compacted = selection.plan.excerpts == 0 ? null : selection.summary;
  if (compacted != null) {
    messages.first['content'] = '$compacted\n\n${messages.first['content']}';
  }
  return (
    messages: messages,
    notice: selection.plan.notice,
    compacted: compacted,
  );
}
