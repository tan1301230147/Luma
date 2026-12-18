part of '../chat_page.dart';

extension _Drawer on _ChatPageState {
  void closeMenu() => scaffoldKey.currentState?.closeDrawer();
  Future<void> preferences() async {
    final c = chat;
    final initialAssistant = c.assistants.active;
    final original = c.assistant;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Preferences(
          () => c.book,
          setup,
          c.applyBook,
          c.vault,
          assistants: c.assistants,
          skills: c.skills,
          ledger: c.ledger,
        ),
      ),
    );
    if (!mounted) return;
    if (!identical(original, c.assistant)) c.search = null;
    if (c.current == null &&
        !identical(initialAssistant, c.assistants.active)) {
      newChat();
    } else {
      c.refresh();
    }
  }

  Future<void> statistics() async {
    final c = chat;
    await c.ledger.load();
    if (!mounted) return;
    final saved = c.ledger.fillMissing(c.book);
    unawaited(
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => Stats(c.ledger)),
      ),
    );
    if (await saved > 0 && mounted) toast(context, '部分补估费用未能保存');
  }

  Widget menu() {
    final recent = chat.all.where((t) => !t.archived).toList()
      ..sort(
        (a, b) => a.pinned == b.pinned
            ? b.time.compareTo(a.time)
            : a.pinned
            ? -1
            : 1,
      );
    return Drawer(
      width: MediaQuery.sizeOf(context).width * .83,
      backgroundColor: context.paper,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 22, 14, 12),
                children: [
                  ListTile(
                    leading: const Mark(42),
                    title: Text(
                      'Luma',
                      style: context.strong.copyWith(fontSize: 20),
                    ),
                    subtitle: Text(
                      g.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: const Text('聊天历史'),
                    trailing: const Icon(Icons.search_rounded),
                    onTap: () {
                      closeMenu();
                      history();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.layers_outlined),
                    title: const Text('模型与供应商'),
                    onTap: () {
                      closeMenu();
                      choose();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.bar_chart_rounded),
                    title: const Text('用量统计'),
                    onTap: () {
                      closeMenu();
                      statistics();
                    },
                  ),
                  Divider(color: context.line),
                  ListTile(
                    leading: const ActionIcon(ActionGlyph.compose, size: 23),
                    title: const Text('新对话'),
                    onTap: () {
                      closeMenu();
                      newChat();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.timer_outlined),
                    title: const Text('临时对话'),
                    onTap: () {
                      closeMenu();
                      newChat(temporary: true);
                      toast(context, '不保存聊天历史，仍会记录用量与费用');
                    },
                  ),
                  for (final (i, t) in recent.take(32).indexed) ...[
                    if (i == 0 ||
                        t.pinned != recent[i - 1].pinned ||
                        !t.pinned && group(t.time) != group(recent[i - 1].time))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 8, 6),
                        child: Text(
                          t.pinned ? '置顶' : group(t.time),
                          style: context.strong.copyWith(
                            color: context.accent,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ListTile(
                      dense: true,
                      selected: t == chat.current,
                      selectedTileColor: context.mist,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing:
                          t.draft.isNotEmpty || t.draftAttachments.isNotEmpty
                          ? Text('草稿', style: context.small)
                          : null,
                      onTap: () {
                        closeMenu();
                        open(t);
                      },
                      onLongPress: () =>
                          threadActions(context, t, save: chat.save),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: context.line),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              child: ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('设置'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  closeMenu();
                  preferences();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String group(DateTime date) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(date, now)) return '今天';
    if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    return '${date.year == now.year ? '' : '${date.year} 年 '}${date.month} 月 ${date.day} 日';
  }
}
