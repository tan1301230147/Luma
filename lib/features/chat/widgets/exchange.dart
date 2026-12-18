import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../action_glyph.dart';
import '../../../domain/conversation/conversation.dart';
import '../../../popover.dart';
import '../../../services/usage/ledger.dart';
import '../../../style.dart';
import '../../attachments/preview.dart';
import '../../reading/reader.dart';
import '../../usage/summary.dart';
import 'tool_activity_card.dart';
import 'version_comparison.dart';

class Exchange extends StatefulWidget {
  final Turn t;
  final bool waiting, busy;
  final Thread? thread;
  final Ledger? ledger;
  final VoidCallback? retry,
      onEdit,
      onBranch,
      onBookmark,
      onContinue,
      onCompare,
      onChanged;
  final ValueChanged<String>? onQuote;
  const Exchange(
    this.t,
    this.waiting,
    this.retry, {
    super.key,
    this.thread,
    this.ledger,
    this.onEdit,
    this.onBranch,
    this.onBookmark,
    this.onContinue,
    this.onCompare,
    this.onChanged,
    this.onQuote,
    this.busy = false,
  });

  @override
  State<Exchange> createState() => _ExchangeState();
}

class _ExchangeState extends State<Exchange> {
  Turn get t => widget.t;
  bool get locked => widget.busy || widget.waiting;

  String? get latestIssue {
    if (t.versionIndex == t.versions.length - 1) return null;
    final latest = t.versions.last;
    if (latest.status == AnswerStatus.success ||
        latest.status == AnswerStatus.streaming) {
      return null;
    }
    return versionStatus(latest);
  }

  void select(int index) {
    if (locked || index == t.versionIndex) return;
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

  Future<void> previousAnswers() async {
    final turn = t;
    final index = await pickVersion(context, turn, selected: turn.versionIndex);
    if (mounted && t == turn && index != null) select(index);
  }

  Future<void> copy({bool plain = false}) async {
    try {
      final text = plain ? await plainReply(t.answer) : t.answer;
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) toast(context, plain ? '已复制纯文本' : '已复制 Markdown');
    } catch (_) {
      if (mounted) toast(context, '复制失败，请重试');
    }
  }

  void read() {
    final owner = widget.thread;
    openReader(
      context,
      t.answer,
      onQuote: locked ? null : widget.onQuote,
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

  Future<void> more(BuildContext anchor) async {
    final turn = t;
    final lockedAtOpen = locked;
    final options = <(String, IconData, VoidCallback)>[
      if (turn.answer.isNotEmpty) ...[
        ('复制纯文本', Icons.text_snippet_outlined, () => copy(plain: true)),
        if (!locked && widget.onQuote != null)
          (
            '引用回复',
            Icons.format_quote_rounded,
            () => widget.onQuote!(turn.answer),
          ),
      ],
      if (!locked) ...[
        if (turn.versions.length > 1)
          ('查看其他版本', Icons.history_rounded, previousAnswers),
        if (widget.onEdit case final edit?) ('编辑问题', Icons.edit_outlined, edit),
        if (widget.onBranch case final branch?)
          ('从此处分支', Icons.fork_right_rounded, branch),
        if (widget.onCompare case final add?)
          ('用其他模型回答', Icons.compare_rounded, add),
      ],
    ];
    final action = await popover<VoidCallback>(
      anchor,
      Builder(
        builder: (ctx) => MenuList([
          for (final (label, icon, handler) in options)
            MenuRow(label, () => Navigator.pop(ctx, handler), icon: Icon(icon)),
        ]),
      ),
      width: 196,
    );
    if (mounted && t == turn && !widget.waiting && (!locked || lockedAtOpen)) {
      action?.call();
    }
  }

  Widget question() => Align(
    alignment: Alignment.centerRight,
    child: Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .82,
      ),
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
              style: const TextStyle(fontSize: 16, height: 1.55),
            ),
        ],
      ),
    ),
  );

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

  Widget versions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '上一版',
        onPressed: locked || t.versionIndex == 0
            ? null
            : () => select(t.versionIndex - 1),
        icon: const ActionIcon(ActionGlyph.previous),
      ),
      Flexible(
        child: Tooltip(
          message: '对比回答版本',
          child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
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
        icon: const ActionIcon(ActionGlyph.next),
      ),
    ],
  );

  Widget actions() => IconButtonTheme(
    data: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size.square(48),
        foregroundColor: context.secondary,
        iconSize: 21,
      ),
    ),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (t.versions.length > 1) versions(),
        if (t.answer.isNotEmpty)
          IconButton(
            tooltip: '复制回复',
            onPressed: copy,
            icon: const ActionIcon(ActionGlyph.copy),
          ),
        if (widget.retry != null)
          IconButton(
            tooltip: t.error.isEmpty ? '重新生成' : '重试',
            onPressed: locked ? null : widget.retry,
            icon: const ActionIcon(ActionGlyph.reset),
          ),
        if (t.answer.isNotEmpty)
          IconButton(
            tooltip: '沉浸阅读',
            onPressed: read,
            icon: const Icon(Icons.open_in_full_rounded),
          ),
        if (widget.onBookmark != null)
          IconButton(
            tooltip: t.bookmarked ? '取消书签' : '添加书签',
            isSelected: t.bookmarked,
            selectedIcon: Icon(Icons.bookmark_rounded, color: context.accent),
            icon: const Icon(Icons.bookmark_border_rounded),
            onPressed: locked ? null : widget.onBookmark,
          ),
        if (t.answer.isNotEmpty ||
            (!locked &&
                (t.versions.length > 1 ||
                    widget.onEdit != null ||
                    widget.onBranch != null ||
                    widget.onCompare != null)))
          Builder(
            builder: (anchor) => IconButton(
              tooltip: '更多操作',
              onPressed: () => more(anchor),
              icon: const ActionIcon(ActionGlyph.more),
            ),
          ),
        if (widget.onContinue != null &&
            t.answer.isNotEmpty &&
            t.error.isNotEmpty)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: locked ? null : widget.onContinue,
            child: const Text('继续生成'),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(19, 10, 19, 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        question(),
        const SizedBox(height: 18),
        heading(),
        for (final (index, item) in t.tools.indexed)
          ToolActivityCard(
            item,
            waiting: widget.waiting,
            key: ValueKey((t.current.id, index)),
          ),
        if (t.tools.isEmpty && t.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              t.note,
              style: context.small.copyWith(color: context.accent),
            ),
          ),
        if (t.answer.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Reply(
              t.answer,
              key: ValueKey(t.current.id),
              streaming: widget.waiting,
              lineHeight: widget.thread?.lineHeight,
              onQuote: locked ? null : widget.onQuote,
            ),
          ),
        if (widget.waiting)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: SizedBox(
              width: 48,
              child: LinearProgressIndicator(minHeight: 3),
            ),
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
          if (latestIssue case final issue?)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: locked ? null : () => select(t.versions.length - 1),
              child: Text('第 ${t.versions.length} 版$issue，查看详情'),
            ),
          actions(),
          if (widget.ledger case final ledger?)
            ReplyUsage(ledger: ledger, turnId: t.id, attemptId: t.current.id),
        ],
      ],
    ),
  );
}
