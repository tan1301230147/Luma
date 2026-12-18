import 'action_glyph.dart';
import 'package:material_ui/material_ui.dart';
import 'data.dart';
import 'style.dart';

class History extends StatefulWidget {
  final List<Thread> items;
  final Future<bool> Function(List<Thread>) remove;
  const History(this.items, this.remove, {super.key});
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  String query = '';
  String display(DateTime time) {
    final now = DateTime.now();
    final hm = time.toString().substring(11, 16);
    if (DateUtils.isSameDay(time, now)) return hm;
    if (DateUtils.isSameDay(time, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    return '${time.year == now.year ? '' : '${time.year}/'}${time.month}/${time.day}';
  }

  bool deleting = false;
  Future<void> remove(Thread? thread) async {
    if (deleting ||
        !await confirm(
          context,
          thread == null ? '清空历史记录？' : '删除这段对话？',
          '本机上的记录将永久删除。',
          '删除',
        ) ||
        !mounted) {
      return;
    }
    setState(() => deleting = true);
    final ok = await widget.remove(
      thread == null ? [...widget.items] : [thread],
    );
    if (mounted) {
      setState(() => deleting = false);
      if (!ok) toast(context, '删除失败，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.items
        .where(
          (t) => t.turns.any(
            (p) =>
                p.question.toLowerCase().contains(query) ||
                p.answer.toLowerCase().contains(query),
          ),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text('历史记录'),
        actions: [
          if (widget.items.isNotEmpty)
            TextButton(
              onPressed: deleting ? null : () => remove(null),
              child: Text('清空'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
              child: TextField(
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: '搜索对话内容',
                ),
              ),
            ),
            if (list.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    query.isEmpty ? '还没有对话记录' : '未找到匹配的对话',
                    style: context.small,
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final t = list[i];
                    return Material(
                      color: context.card,
                      borderRadius: BorderRadius.circular(20),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: deleting
                            ? null
                            : () => Navigator.pop(context, t),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 15, 5, 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t.title,
                                      style: context.strong.copyWith(
                                        fontSize: 16,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    SizedBox(height: 6),
                                    Text(
                                      t.turns.last.answer.isEmpty
                                          ? t.turns.last.error
                                          : t.turns.last.answer,
                                      style: context.small,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    SizedBox(height: 12),
                                    Text(
                                      '${display(t.time)}   ·   ${t.turns.length} 轮   ·   ${t.turns.last.model}',
                                      style: context.small.copyWith(
                                        fontSize: 12,
                                        color: context.accent,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '删除对话',
                                style: IconButton.styleFrom(
                                  minimumSize: const Size.square(48),
                                ),
                                icon: ActionIcon(
                                  ActionGlyph.trash,
                                  size: 22,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                                onPressed: () => remove(t),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Padding(
              padding: EdgeInsets.all(14),
              child: Text('仅保存在这台设备上', style: context.small),
            ),
          ],
        ),
      ),
    );
  }
}
