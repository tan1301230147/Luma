import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../luma_icons.dart';
import '../../../services/speech/controller.dart';
import '../../../domain/conversation/conversation.dart';
import '../../../popover.dart';
import '../../../services/usage/ledger.dart';
import '../../../style.dart';
import '../../attachments/preview.dart';
import '../../reading/reader.dart';
import '../../usage/summary.dart';
import 'reasoning_summary.dart';
import 'tool_activity_card.dart';
import 'result_card.dart';
import '../../../services/agent/interactive_tools.dart';
import 'version_comparison.dart';

class Exchange extends StatefulWidget {
  final Turn t;
  final SpeechController? speech;
  final bool waiting, busy;
  final String? runStatus;
  final ValueNotifier<String?>? connection;
  final Thread? thread;
  final Ledger? ledger;
  final VoidCallback? retry, onBranch, onContinue, onShare, onChanged;
  const Exchange(
    this.t,
    this.waiting,
    this.retry, {
    super.key,
    this.speech,
    this.thread,
    this.ledger,
    this.onBranch,
    this.onContinue,
    this.onShare,
    this.onChanged,
    this.busy = false,
    this.runStatus,
    this.connection,
  });

  @override
  State<Exchange> createState() => _ExchangeState();
}

class _ExchangeState extends State<Exchange> {
  Turn get t => widget.t;
  bool get locked => widget.busy || widget.waiting;

  (int, String)? get latestIssue {
    final index = t.lastRequestIndex;
    if (t.versionIndex == index) return null;
    final latest = t.versions[index];
    if (latest.status == AnswerStatus.success ||
        latest.status == AnswerStatus.streaming) {
      return null;
    }
    return (index, versionStatus(latest));
  }

  void select(int index) {
    if (locked || index == t.versionIndex) return;
    if (widget.speech?.playing == t.current) widget.speech?.stop();
    setState(() => t.selectVersion(index));
    widget.onChanged?.call();
  }

  Future<void> compare() async {
    final turn = t;
    final index = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            VersionComparison(turn, lineHeight: widget.thread?.lineHeight),
      ),
    );
    if (mounted && t == turn && index != null) select(index);
  }

  Future<void> copy(String text, String label) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) toast(context, label);
    } catch (_) {
      if (mounted) toast(context, '复制失败，请重试');
    }
  }

  void read() {
    final owner = widget.thread;
    openReader(
      context,
      t.answer,
      lineHeight: owner?.lineHeight,
      onLineHeight: (value) {
        if (!mounted || owner == null || owner != widget.thread || locked) {
          return;
        }
        setState(() => owner.lineHeight = value);
        widget.onChanged?.call();
      },
    );
  }

  bool get interrupted =>
      t.canContinue ||
      t.status == AnswerStatus.failed ||
      t.status == AnswerStatus.interrupted ||
      t.status == AnswerStatus.stopped;

  Future<void> more(BuildContext anchor, VoidCallback? requests) async {
    final turn = t;
    final version = turn.current;
    final options = <(String, Widget, VoidCallback)>[
      if (!locked && widget.retry != null && !interrupted)
        ('重新生成', const Icon(LumaIcons.refresh, size: 20), widget.retry!),
      if (!locked && widget.onBranch != null)
        ('从此处分支', const Icon(LumaIcons.branch), widget.onBranch!),
      if (requests != null) ('请求明细', const Icon(LumaIcons.receipt), requests),
    ];
    final action = await popover<VoidCallback>(
      anchor,
      Builder(
        builder: (ctx) => MenuList([
          for (final (label, icon, handler) in options)
            MenuRow(label, () => Navigator.pop(ctx, handler), icon: icon),
        ]),
      ),
      width: 196,
    );
    if (mounted &&
        turn == t &&
        version == t.current &&
        (!locked || action == requests)) {
      action?.call();
    }
  }

  Widget question() => LayoutBuilder(
    builder: (context, space) => Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: space.maxWidth * .82),
        decoration: BoxDecoration(
          color: context.mist,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(21),
            topRight: Radius.circular(21),
            bottomLeft: Radius.circular(21),
            bottomRight: Radius.circular(6),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 8,
          children: [
            if (t.attachments.isNotEmpty) AttachmentStrip(t.attachments),
            if (t.question.isNotEmpty)
              SelectableText(
                t.question,
                contextMenuBuilder: questionSelectionToolbar,
                style: const TextStyle(fontSize: 16, height: 1.55),
              ),
          ],
        ),
      ),
    ),
  );

  Widget timestamp(DateTime time) {
    final local = time.toLocal().toString();
    return Tooltip(
      message: local.substring(0, 16),
      child: Text(local.substring(11, 16), style: context.timestampStyle),
    );
  }

  Widget questionFooter() {
    final compact = context.compactDesktopControls;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        timestamp(t.versions.first.time),
        if (t.question.isNotEmpty) ...[
          const SizedBox(width: 4),
          IconButton(
            tooltip: '复制提问',
            style: IconButton.styleFrom(
              minimumSize: Size.square(compact ? 30 : 48),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: context.secondary,
            ),
            icon: const CopyIcon(),
            onPressed: () => copy(t.question, '已复制提问'),
          ),
        ] else
          const SizedBox(height: 30, width: 8),
      ],
    );
  }

  Widget heading() => Row(
    children: [
      const Mark(25),
      const SizedBox(width: 8),
      Text('Luma', style: context.strong),
      const SizedBox(width: 8),
      Expanded(
        child: Tooltip(
          message: t.model,
          child: Text(
            t.model,
            style: context.small,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ],
  );

  Widget versions(ButtonStyle style) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '上一版',
        onPressed: locked || t.versionIndex == 0
            ? null
            : () => select(t.versionIndex - 1),
        icon: const Icon(LumaIcons.previous, size: 20),
      ),
      Flexible(
        child: Tooltip(
          message: '对比回答版本',
          child: TextButton(
            style: style,
            onPressed: locked ? null : compare,
            child: Text('${t.versionIndex + 1} / ${t.versions.length}'),
          ),
        ),
      ),
      IconButton(
        tooltip: '下一版',
        onPressed: locked || t.versionIndex == t.versions.length - 1
            ? null
            : () => select(t.versionIndex + 1),
        icon: const Icon(LumaIcons.next, size: 20),
      ),
    ],
  );

  Widget actions([Widget? duration, VoidCallback? requests]) {
    final compact = context.compactDesktopControls;
    final textStyle = TextButton.styleFrom(
      minimumSize: Size(48, compact ? 30 : 48),
      padding: compact ? const EdgeInsets.symmetric(horizontal: 6) : null,
      tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
    );
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: compact ? const Size.square(40) : const Size.square(48),
          padding: compact
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 6),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: context.secondary,
          iconSize: 21,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (interrupted &&
              (widget.retry != null ||
                  widget.onContinue != null && t.canContinue))
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (widget.onContinue != null && t.canContinue)
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: context.mist,
                        foregroundColor: context.accent,
                        minimumSize: const Size(104, 44),
                      ),
                      onPressed: locked ? null : widget.onContinue,
                      child: const Text('继续生成'),
                    ),
                  if (widget.retry != null)
                    TextButton(
                      style: textStyle,
                      onPressed: locked ? null : widget.retry,
                      child: Text(t.canContinue ? '重新生成' : '重试'),
                    ),
                ],
              ),
            ),
          if (t.versions.length > 1) versions(textStyle),
          Padding(
            padding: EdgeInsets.only(
              top: compact ? 5 : 2,
              bottom: compact ? 3 : 0,
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (t.answer.isNotEmpty)
                  IconButton(
                    tooltip: '复制回复',
                    onPressed: () => copy(t.answer, '已复制 Markdown'),
                    icon: const CopyIcon(),
                  ),
                if (t.answer.isNotEmpty && widget.speech != null)
                  ListenableBuilder(
                    listenable: widget.speech!,
                    builder: (_, child) {
                      final speech = widget.speech!;
                      if (!speech.configured) return const SizedBox.shrink();
                      final playing = speech.playing == t.current;
                      return IconButton(
                        tooltip: playing ? '停止朗读' : '朗读回复',
                        onPressed: () => speech.read(t.current, t.answer),
                        icon: Icon(
                          playing ? LumaIcons.stop : LumaIcons.speech,
                          size: 18,
                          color: playing ? context.accent : null,
                        ),
                      );
                    },
                  ),
                if (t.answer.isNotEmpty && widget.onShare != null)
                  IconButton(
                    tooltip: '分享',
                    onPressed: widget.onShare,
                    icon: const Icon(LumaIcons.share, size: 18),
                  ),
                if (t.answer.isNotEmpty)
                  IconButton(
                    tooltip: '沉浸阅读',
                    onPressed: read,
                    icon: const Icon(LumaIcons.fullscreen, size: 18),
                  ),
                if (requests != null ||
                    !locked &&
                        (widget.retry != null && !interrupted ||
                            widget.onBranch != null))
                  Builder(
                    builder: (anchor) => IconButton(
                      tooltip: '更多操作',
                      onPressed: () => more(anchor, requests),
                      icon: const Icon(LumaIcons.moreVertical, size: 18),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 6),
                    timestamp(t.current.finishedAt ?? t.current.time),
                    if (duration != null) ...[
                      ExcludeSemantics(
                        child: Text(
                          ' · ',
                          style: context.timestampStyle.copyWith(
                            color: context.secondary.withValues(alpha: .65),
                          ),
                        ),
                      ),
                      Flexible(child: duration),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _timeline() sync* {
    final answer = t.current;
    final text = answer.answer;
    final steps = ToolActivityCard.forAnswer(
      answer,
      waiting: widget.waiting && !t.continuing,
      approvalPending: widget.runStatus == '待确认',
    );
    var start = 0;
    Widget segment(int end, bool streaming) => Padding(
      key: ValueKey((answer.id, 'text', start)),
      padding: EdgeInsets.only(top: end == start ? 0 : 10),
      child: Reply(
        text.substring(start, end),
        key: start == 0 ? ValueKey(answer.id) : null,
        streaming: streaming,
        lineHeight: widget.thread?.lineHeight,
      ),
    );
    for (final step in steps) {
      final raw = step.item['offset'];
      var end = raw is int ? raw.clamp(start, text.length) : start;
      if (end > start &&
          end < text.length &&
          (text.codeUnitAt(end) & 0xfc00) == 0xdc00) {
        end--;
      }
      if (end > start) yield segment(end, false);
      start = end;
      final card =
          step.item['type'] == 'show_result' &&
              step.item['status'] == 'completed'
          ? ResultData.parse(step.item['card'])
          : null;
      if (card == null) {
        yield step;
      } else {
        final rawChecks = step.item['checked'];
        yield ResultCard(
          card,
          key: step.key,
          checked: rawChecks is List
              ? rawChecks
                    .whereType<int>()
                    .where((i) => i >= 0 && i < card.rows.length)
                    .toSet()
              : const {},
          onChecked: widget.onChanged == null
              ? null
              : (values) {
                  if (t.current != answer) return;
                  final index = answer.tools.indexOf(step.item);
                  if (index < 0) return;
                  setState(
                    () =>
                        answer.tools[index] = {...step.item, 'checked': values},
                  );
                  widget.onChanged?.call();
                },
        );
      }
    }
    if (start < text.length || widget.waiting) {
      yield segment(text.length, widget.waiting);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(19, 10, 19, 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        question(),
        questionFooter(),
        const SizedBox(height: 6),
        heading(),
        if (t.current.reasoningSummaries.isNotEmpty)
          ReasoningSummaryView(
            key: ValueKey(('summary', t.current.id)),
            summaries: t.current.reasoningSummaries.values,
            streaming: widget.waiting,
          ),
        if (t.tools.isEmpty && t.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              t.note,
              style: context.small.copyWith(color: context.accent),
            ),
          ),
        ..._timeline(),
        if (widget.waiting && widget.connection != null)
          ValueListenableBuilder<String?>(
            valueListenable: widget.connection!,
            builder: (context, message, _) => message == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: context.small.copyWith(
                          color: message == '已重新连接'
                              ? context.accent
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
          ),
        if (t.current.images.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: AttachmentStrip(t.current.images),
          ),
        if (widget.waiting)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: t.tools.isEmpty || t.continuing
                ? const SizedBox(
                    width: 48,
                    child: LinearProgressIndicator(minHeight: 3),
                  )
                : ToolProgress(t.tools, widget.runStatus),
          ),
        if (t.error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              t.error,
              style: TextStyle(
                color: t.status == AnswerStatus.stopped
                    ? context.secondary
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (!widget.waiting) ...[
          if (latestIssue case (final index, final issue))
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: locked ? null : () => select(index),
              child: Text('第 ${index + 1} 版$issue，查看详情'),
            ),
          if (widget.ledger case final ledger?)
            ReplyUsage(
              actionsBuilder: actions,
              ledger: ledger,
              sessionId: widget.thread?.id,
              turnId: t.id,
              attemptId: t.current.id,
            )
          else
            actions(),
        ],
      ],
    ),
  );
}
