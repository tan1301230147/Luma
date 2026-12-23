part of '../chat_page.dart';

extension _Drawer on _ChatPageState {
  void closeMenu() => scaffoldKey.currentState?.closeDrawer();
  Future<void> preferences() async {
    final c = chat;
    final initialAssistant = c.assistants.active;
    final original = c.assistant;
    await Navigator.push(
      context,
      prism.CardPageRoute(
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
        prism.CardPageRoute(builder: (_) => Stats(c.ledger)),
      ),
    );
    if (await saved > 0 && mounted) toast(context, '部分补估费用未能保存');
  }

  Widget menu({bool permanent = false}) {
    final sections = chat.sidebarSections;
    final groups = <String, List<Thread>>{
      if (sections.running.isNotEmpty) '进行中': sections.running,
      if (sections.temporary.isNotEmpty) '临时': sections.temporary,
      if (sections.pinned.isNotEmpty) '置顶': sections.pinned,
      for (final day in sections.recent.entries) group(day.key): day.value,
    };
    final body = SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 22, 14, 12),
              children: [
                LumaRow(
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
                LumaRow(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('聊天历史'),
                  trailing: const Icon(Icons.search_rounded),
                  onTap: () {
                    closeMenu();
                    history();
                  },
                ),
                Divider(color: context.line),
                LumaRow(
                  leading: const ActionIcon(ActionGlyph.compose, size: 23),
                  title: const Text('新对话'),
                  onTap: () {
                    closeMenu();
                    newChat();
                  },
                ),
                LumaRow(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('临时对话'),
                  onTap: () {
                    closeMenu();
                    newChat(temporary: true);
                    toast(context, '不保存聊天历史，仍会记录用量与费用');
                  },
                ),
                for (final section in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 8, 6),
                    child: Text(
                      section.key,
                      style: context.strong.copyWith(
                        color: context.accent,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  for (final t in section.value)
                    if (t == chat.current)
                      ListenableBuilder(
                        listenable: chat.draftChanges,
                        builder: (_, _) => _threadTile(t),
                      )
                    else
                      _threadTile(t),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: context.line),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              children: [
                LumaRow(
                  leading: const Icon(Icons.bar_chart_rounded),
                  title: const Text('用量统计'),
                  onTap: () {
                    closeMenu();
                    statistics();
                  },
                ),
                LumaRow(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('设置'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    closeMenu();
                    preferences();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (permanent) return Material(color: Colors.transparent, child: body);
    return Drawer(
      width: MediaQuery.sizeOf(context).width * .83,
      backgroundColor: context.paper,
      child: body,
    );
  }

  Widget _threadTile(Thread t) {
    final status = chat.statusOf(t);
    final secondary = t == chat.current ? context.ink : context.secondary;
    final draft = t.draft.isNotEmpty || t.draftAttachments.isNotEmpty;
    final detail = [
      if (t.temporary &&
          (status == '生成中' || status == '待确认' || status == '待回答'))
        '临时',
      if (draft && status != null) '草稿',
    ];
    final color = switch (status) {
      '生成中' || '待确认' || '待回答' => context.accent,
      '失败' || '已中断' => Theme.of(context).colorScheme.error,
      _ => secondary,
    };
    return Builder(
      key: ValueKey(('entry', t.id)),
      builder: (anchor) {
        void actions() =>
            threadActions(anchor, t, save: chat.save, onExport: exportRecords);
        return GestureDetector(
          onSecondaryTap: t.temporary ? null : actions,
          child: ListTile(
            key: ValueKey(t.id),
            dense: true,
            selected: t == chat.current,
            selectedTileColor: context.mist,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: detail.isEmpty
                ? null
                : Text(
                    detail.join(' · '),
                    style: context.small.copyWith(color: secondary),
                  ),
            trailing: status == null && !draft
                ? null
                : Text(
                    status ?? '草稿',
                    style: context.small.copyWith(color: color),
                  ),
            onTap: () {
              closeMenu();
              open(t);
            },
            onLongPress: t.temporary ? null : actions,
          ),
        );
      },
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
