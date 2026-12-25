import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../domain/conversation/conversation.dart';
import '../../period.dart';
import '../../popover.dart';
import '../../style.dart';
import 'history_query.dart';
import 'thread_actions.dart';

typedef ChangeThreads = Future<bool> Function(List<Thread>);

class History extends StatefulWidget {
  final List<Thread> items;
  final ChangeThreads remove;
  final SaveThread? save;
  final ExportThread? onExport;
  final Future<void> Function(BuildContext, List<Thread>)? onExportSelected;

  /// Restores the list as it was just before the last deletion.
  final ChangeThreads? undo;

  /// When a hit targets one turn, pass its id just before returning the thread.
  final ValueChanged<String>? onJump;
  const History(
    this.items,
    this.remove, {
    super.key,
    this.save,
    this.onExport,
    this.onExportSelected,
    this.undo,
    this.onJump,
  });

  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  final search = TextEditingController();
  HistorySection section = HistorySection.active;
  Period period = const Period(0);
  String? tag;
  RegExp? query;
  bool busy = false;
  bool selecting = false;
  final selected = <Thread>{};

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> remove(List<Thread> targets, {bool clear = false}) async {
    if (busy || targets.isEmpty) return;
    final title = clear
        ? '清空历史记录？'
        : targets.length == 1
        ? '删除这段对话？'
        : '删除所选 ${targets.length} 段对话？';
    final detail = clear
        ? '将删除全部 ${targets.length} 段对话，包括归档和草稿。对应日志和用量将一并删除，撤销只能恢复对话。'
        : '将删除所选对话的所有消息和草稿。对应日志和用量将一并删除，撤销只能恢复对话。';
    if (!await confirm(context, title, detail, '删除') || !mounted) return;

    final before = List.of(widget.items);
    final undo = widget.undo;
    if (!await change(widget.remove, targets, '删除失败，请稍后重试') || !mounted) return;
    setState(endSelection);
    if (undo == null) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    toast(
      context,
      '已删除 ${targets.length} 段对话',
      action: '撤销',
      onAction: () async {
        if (mounted) {
          await change(undo, before, '撤销失败，未能恢复对话');
        } else {
          final restored = await undo(before).catchError((_) => false);
          if (!restored && overlay.mounted) {
            showNotice(overlay, '撤销失败，未能恢复对话');
          }
        }
      },
    );
  }

  Future<bool> change(
    ChangeThreads action,
    List<Thread> items,
    String error,
  ) async {
    if (busy) return false;
    setState(() => busy = true);
    var ok = false;
    try {
      ok = await action(items);
    } catch (_) {
      ok = false;
    }
    if (mounted) {
      setState(() => busy = false);
      if (!ok) toast(context, error);
    }
    return ok;
  }

  void endSelection() {
    selected.clear();
    selecting = false;
  }

  void select([Thread? thread]) {
    FocusScope.of(context).unfocus();
    setState(() {
      selecting = true;
      if (thread != null && !selected.add(thread)) selected.remove(thread);
    });
  }

  void open(HistoryHit hit) {
    if (selecting) return select(hit.thread);
    if (hit.turn case final turn?) widget.onJump?.call(turn.id);
    Navigator.pop(context, hit.thread);
  }

  Future<void> edit(BuildContext anchor, Thread thread) async {
    FocusScope.of(context).unfocus();
    await threadActions(
      anchor,
      thread,
      onExport: widget.onExport,
      save: (item) async {
        if (busy) return false;
        setState(() => busy = true);
        try {
          return await widget.save!(item);
        } finally {
          if (mounted) setState(() => busy = false);
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> dates(BuildContext anchor) async {
    FocusScope.of(context).unfocus();
    final kind = await popover<int>(anchor, PeriodMenu(period), width: 340);
    if (kind == null || !anchor.mounted) return;
    final first = widget.items.fold(
      DateTime.now(),
      (d, t) => t.time.isBefore(d) ? t.time : d,
    );
    final result = kind == -2
        ? await popover<Period>(anchor, PeriodPicker(period, first), width: 396)
        : Period(kind);
    if (result != null && mounted) setState(() => period = result);
  }

  Future<void> tags(BuildContext anchor) async {
    FocusScope.of(context).unfocus();
    final options = widget.items.expand((t) => t.tags).toSet().toList()..sort();
    final choice = await popover<String>(
      anchor,
      Builder(
        builder: (ctx) => ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.all(6),
          itemCount: options.length + 1,
          itemBuilder: (_, i) {
            final name = i == 0 ? '' : options[i - 1];
            return MenuRow(
              i == 0 ? '全部标签' : name,
              () => Navigator.pop(ctx, name),
              checked: name == (tag ?? ''),
            );
          },
        ),
      ),
    );
    if (choice != null && mounted) {
      setState(() => tag = choice.isEmpty ? null : choice);
    }
  }

  Widget filters() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      spacing: 8,
      children: [
        for (final value in HistorySection.values)
          prism.Chip(
            selected: section == value,
            label: value.label,
            onPressed: () => setState(() => section = value),
          ),
        if (tag != null || widget.items.any((t) => t.tags.isNotEmpty))
          Builder(
            builder: (anchor) => prism.Chip(
              selected: tag != null,
              label: tag ?? '标签',
              onPressed: () => tags(anchor),
            ),
          ),
        Builder(
          builder: (anchor) => prism.Chip(
            selected: period.kind != 0,
            label: period.kind == 0 ? '日期' : period.label,
            onPressed: () => dates(anchor),
          ),
        ),
      ],
    ),
  );

  AppBar toolbar(Set<Thread> visible) {
    final all = selected.length == visible.length;
    if (selecting) {
      return AppBar(
        leading: IconButton(
          tooltip: '退出多选',
          onPressed: busy ? null : () => setState(endSelection),
          icon: const Icon(LumaIcons.close, size: 20),
        ),
        title: Text('已选 ${selected.length}'),
        actions: [
          IconButton(
            tooltip: all ? '取消全选' : '全选当前结果',
            icon: Icon(all ? LumaIcons.deselect : LumaIcons.selectAll),
            onPressed: busy
                ? null
                : () => setState(() {
                    if (all) {
                      selected.clear();
                    } else {
                      selected.addAll(visible);
                    }
                  }),
          ),
          if (widget.onExportSelected case final export?)
            IconButton(
              tooltip: '导出所选',
              onPressed: selected.isEmpty || busy
                  ? null
                  : () => export(
                      context,
                      widget.items.where(selected.contains).toList(),
                    ),
              icon: const Icon(LumaIcons.download),
            ),
          IconButton(
            tooltip: '删除所选',
            onPressed: selected.isEmpty || busy
                ? null
                : () => remove(widget.items.where(selected.contains).toList()),
            icon: const Icon(LumaIcons.delete, size: 20),
            color: Theme.of(context).colorScheme.error,
          ),
        ],
      );
    }
    return AppBar(
      title: const Text('历史记录'),
      actions: [
        if (visible.isNotEmpty)
          IconButton(
            tooltip: '多选',
            icon: const Icon(LumaIcons.checklist),
            onPressed: busy ? null : select,
          ),
        if (widget.items.isNotEmpty)
          TextButton(
            onPressed: busy
                ? null
                : () => remove(List.of(widget.items), clear: true),
            child: const Text('清空'),
          ),
      ],
    );
  }

  Widget row(HistoryHit hit) {
    final thread = hit.thread;
    final marked = selected.contains(thread);
    final model =
        hit.turn?.model ??
        thread.listing?['model'] as String? ??
        thread.turns.lastOrNull?.model;
    final description = [
      if (thread.archived) '已归档',
      if (hasDraft(thread)) '草稿',
      displayTime(thread.time),
      if (hit.index != null)
        '第 ${hit.index! + 1} 轮'
      else
        '${thread.turns.length} 轮',
      ?model,
    ].join('  ·  ');
    return Semantics(
      selected: marked,
      child: Material(
        color: marked ? context.mist : context.card,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : () => open(hit),
          onLongPress: busy ? null : () => select(thread),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Row(
                        children: [
                          if (thread.pinned)
                            Icon(
                              LumaIcons.pin,
                              size: 16,
                              color: context.accent,
                              semanticLabel: '已置顶',
                            ),
                          Expanded(
                            child: Text(
                              thread.title,
                              style: context.strong.copyWith(fontSize: 16),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      if (query != null || hit.source != thread.title)
                        HistorySnippet(
                          hit,
                          query,
                          lines: query == null ? 1 : 2,
                        ),
                      if (thread.tags.isNotEmpty)
                        Text(
                          thread.tags.map((s) => '#$s').join('  '),
                          style: context.small.copyWith(color: context.accent),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Text(
                        description,
                        style: context.small,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (selecting)
                  Checkbox(
                    value: marked,
                    onChanged: busy ? null : (_) => select(thread),
                  )
                else ...[
                  if (widget.save != null)
                    Builder(
                      builder: (anchor) => IconButton(
                        tooltip: '对话操作',
                        icon: const Icon(LumaIcons.more, size: 20),
                        onPressed: busy ? null : () => edit(anchor, thread),
                      ),
                    ),
                  IconButton(
                    tooltip: '删除对话',
                    icon: const Icon(LumaIcons.delete, size: 20),
                    color: Theme.of(context).colorScheme.error,
                    onPressed: busy ? null : () => remove([thread]),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String displayTime(DateTime value) {
    final time = value.toLocal();
    final now = DateTime.now();
    if (DateUtils.isSameDay(time, now)) {
      return time.toString().substring(11, 16);
    }
    if (DateUtils.isSameDay(time, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    return '${time.year == now.year ? '' : '${time.year}/'}${time.month}/${time.day}';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final (start, end) = period.bounds(now, now);
    final items = period.kind == 0
        ? widget.items
        : widget.items
              .where((t) => !t.time.isBefore(start) && !t.time.isAfter(end))
              .toList();
    final visible = <Thread>{};
    final list = <HistoryHit>[];
    for (final hit in historyHits(items, section, query, tag: tag)) {
      final first = visible.add(hit.thread);
      if (!selecting || first) list.add(hit);
    }
    return PopScope<Thread>(
      canPop: !selecting && !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && selecting && !busy) setState(endSelection);
      },
      child: Scaffold(
        appBar: toolbar(visible),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (!selecting) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: TextField(
                          controller: search,
                          onChanged: (s) =>
                              setState(() => query = searchPattern(s)),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(LumaIcons.search),
                            hintText: '搜索标题、对话或标签',
                            suffixIcon: search.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除搜索',
                                    icon: const Icon(LumaIcons.close, size: 20),
                                    onPressed: () => setState(() {
                                      search.clear();
                                      query = null;
                                    }),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(child: filters()),
                  ],
                  if (busy)
                    const SliverToBoxAdapter(child: LinearProgressIndicator()),
                  if (list.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          query != null
                              ? '未找到匹配的对话'
                              : widget.items.isEmpty
                              ? '还没有对话记录'
                              : '当前筛选没有结果',
                          style: context.small,
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      sliver: SliverList.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: row(list[i]),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
