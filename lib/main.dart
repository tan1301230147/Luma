import 'dart:io';
import 'file_vault.dart';
import 'follow_chat.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'agent.dart';
import 'action_glyph.dart';
import 'models.dart';
import 'meter.dart';
import 'stats.dart';
import 'data.dart';
import 'style.dart';
import 'project_links.dart';
import 'settings.dart';
import 'preferences.dart';
import 'pricing.dart';
import 'history.dart';
import 'chat.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = Platform.isAndroid
      ? Directory((await Vault.channel.invokeMethod<String>('directory'))!)
      : desktopDirectory();
  runApp(Luma(FileVault(dir)));
}

class Luma extends StatefulWidget {
  final Vault vault;
  const Luma(this.vault, {super.key});
  @override
  State<Luma> createState() => _LumaState();
}

class _LumaState extends State<Luma> {
  Look look = initialLook;
  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    try {
      final saved = await widget.vault.read("theme");
      if (saved != null && mounted) {
        final map = saved is String ? {'mode': saved} : saved as Map;
        final loaded = (
          mode: ThemeMode.values.byName(map['mode']),
          tone: ((map['tone'] ?? 0) as int).clamp(0, tones.length - 1),
          black: map['black'] == true,
          floating: map['floating'] != false,
          zoom: ((map['zoom'] ?? 100) as int).clamp(90, 130),
        );
        setState(() => look = loaded);
      }
    } catch (_) {}
  }

  Future<void> change(Look next) async {
    setState(() => look = next);
    await widget.vault.save("theme", {
      'mode': next.mode.name,
      'tone': next.tone,
      'black': next.black,
      'floating': next.floating,
      'zoom': next.zoom,
    });
  }

  @override
  Widget build(BuildContext context) => Appearance(
    look: look,
    change: change,
    child: MaterialApp(
      title: 'Luma',
      debugShowCheckedModeBanner: false,
      theme: design(look: look),
      darkTheme: design(dark: true, look: look),
      themeMode: look.mode,
      builder: (ctx, child) {
        final media = MediaQuery.of(ctx);
        return MediaQuery(
          data: media.copyWith(
            textScaler: ReaderScale(media.textScaler, look.zoom / 100),
          ),
          child: child!,
        );
      },
      home: Home(widget.vault),
    ),
  );
}

class Home extends StatefulWidget {
  final Vault vault;
  const Home(this.vault, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  Book book = Book.read(null);
  String? chatEffort;
  Gateway get g =>
      chatEffort == null ? book.active : book.active.tune(chatEffort!);

  void newChat() {
    focus.unfocus();
    setState(() {
      current = null;
      input.clear();
      chatEffort = null;
    });
    if (g.model != g.defaultId) {
      final reset = book.put(book.index, book.active.choose(g.defaultId));
      setState(() => book = reset);
    }
  }

  Future<void> toggleSearch() async {
    final active = book.active;
    final tools = active.apiTools.toSet();
    if (!tools.remove('web_search')) tools.add('web_search');
    await applyBook(
      book.put(
        book.index,
        Gateway.from({...active.toJson(), 'apiTools': tools.toList()}),
      ),
      keepEffort: true,
    );
  }

  late final ledger = Ledger(widget.vault);
  List<Thread> all = [];
  Thread? current;
  Agent? running;
  final input = TextEditingController(), focus = FocusNode();
  final followKey = GlobalKey<FollowChatState>();
  bool loaded = false, failed = false;
  Timer? repaint;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    running?.stop();
    repaint?.cancel();
    input.dispose();
    focus.dispose();

    super.dispose();
  }

  Future<void> load() async {
    try {
      final config = await widget.vault.read('gateway');
      book = Book.read(config);
      if (g.model != g.defaultId) {
        book = book.put(book.index, g.choose(g.defaultId));
      }
      await Prices.instance.load(widget.vault.read);
      await ledger.load();
      final items = await widget.vault.read('history') as List? ?? [];
      all = items.map((j) => Thread.from(j)).toList();
      for (final t in all) {
        final last = t.turns.last;
        if (last.answer.isEmpty && last.error.isEmpty) last.error = '上次回复中断';
      }
      if (mounted) setState(() => loaded = true);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> applyBook(Book next, {bool keepEffort = false}) async {
    try {
      await widget.vault.save('gateway', next.toJson());
      if (mounted) {
        setState(() {
          if (next.active.url != g.url) current = null;
          if (!keepEffort) chatEffort = null;
          book = next;
        });
      }
    } catch (_) {
      if (mounted) toast(context, '供应商配置保存失败');
    }
  }

  Future<void> setup([int? position]) async {
    if (running != null) return;
    focus.unfocus();
    final i = position ?? book.index;
    final v = await Navigator.push<Gateway>(
      context,
      MaterialPageRoute(
        builder: (_) => Settings(
          i == book.items.length ? const Gateway() : book.items[i],
          ledger,
        ),
      ),
    );
    if (v != null && mounted) await applyBook(book.put(i, v));
  }

  Future<void> choose() async {
    focus.unfocus();
    final v = await showModalBottomSheet<(int, String)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => Chooser(book),
    );
    if (v == null || !mounted) return;
    final (i, op) = v;
    if (op == 'edit') return setup(i);
    if (op == 'delete') {
      if (await confirm(context, '删除供应商？', '同时移除该配置的密钥和模型，历史与用量仍会保留。', '删除')) {
        await applyBook(book.remove(i));
      }
      return;
    }
    await applyBook(book.put(i, book.items[i].choose(op.substring(6))));
  }

  Future<bool> remove(List<Thread> items) async {
    final keep = all.where((t) => !items.contains(t)).toList();
    try {
      await widget.vault.save('history', keep);
    } catch (_) {
      return false;
    }
    if (mounted) {
      setState(() {
        all.removeWhere(items.contains);
        if (items.contains(current)) current = null;
      });
    }
    return true;
  }

  final scaffoldKey = GlobalKey<ScaffoldState>();
  void closeMenu() => scaffoldKey.currentState?.closeDrawer();
  String group(DateTime date) {
    final now = DateTime.now();
    if (DateUtils.isSameDay(date, now)) return '今天';
    if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    return '${date.year == now.year ? '' : '${date.year} 年 '}${date.month} 月 ${date.day} 日';
  }

  Widget menu() => Drawer(
    width: MediaQuery.sizeOf(context).width * .83,
    backgroundColor: context.paper,
    child: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 23, 14, 12),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 8, 22),
                  child: Row(
                    children: [
                      const Mark(43),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Luma',
                              style: context.strong.copyWith(fontSize: 20),
                            ),
                            Text(
                              g.name,
                              style: context.small,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('聊天历史'),
                  trailing: const Icon(Icons.search),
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
                  onTap: () async {
                    closeMenu();
                    final saved = ledger.fillMissing(book);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => Stats(ledger)),
                    );
                    final failed = await saved;
                    if (mounted && failed > 0) toast(context, '部分补估费用未能保存');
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
                for (final (i, t) in all.take(32).indexed) ...[
                  if (i == 0 || group(all[i - 1].time) != group(t.time))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 8, 6),
                      child: Text(
                        group(t.time),
                        style: context.strong.copyWith(
                          color: context.accent,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ListTile(
                    dense: true,
                    selected: t == current,
                    selectedTileColor: context.mist,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    title: Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      closeMenu();
                      setState(() {
                        chatEffort = null;
                        current = t;
                        input.clear();
                      });
                      followKey.currentState?.resume();
                    },
                  ),
                ],
              ],
            ),
          ),
          const StarLink(),
          Divider(height: 1, color: context.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 6, 13, 10),
            child: ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                closeMenu();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        Preferences(() => book, setup, applyBook, widget.vault),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
  Future<void> history() async {
    focus.unfocus();
    final v = await Navigator.push<Thread>(
      context,
      MaterialPageRoute(builder: (_) => History(all, remove)),
    );
    if (v != null && mounted) {
      setState(() {
        chatEffort = null;
        current = v;
        input.clear();
      });
      followKey.currentState?.resume();
    }
  }

  Future<void> persist() async {
    try {
      await widget.vault.save('history', all);
    } catch (_) {
      if (mounted) toast(context, '未能写入本地历史，请检查设备存储');
    }
  }

  Future<void> send({bool retry = false}) async {
    if (running != null) return;
    final question = retry ? current!.turns.last.question : input.text.trim();
    if (question.isEmpty) {
      if (!g.ready) await setup();
      return;
    }
    focus.unfocus();
    if (!g.ready) {
      await setup();
      return;
    }
    if (current != null && current!.url != g.url) {
      if (!await confirm(
            context,
            '切换对话供应商？',
            '继续会把最近的对话上下文发送至 ${g.url}。',
            '继续',
          ) ||
          !mounted) {
        return;
      }
    }
    final t = current ??= Thread(g.url);
    all.remove(t);
    all.insert(0, t);
    t.time = DateTime.now();
    if (retry) {
      t.turns.removeLast();
    } else {
      input.clear();
    }
    final turn = Turn(question, g.model);
    t.turns.add(turn);
    final agent = Agent(ledger);
    setState(() => running = agent);
    followKey.currentState?.resume();
    await persist();
    void update() {
      repaint ??= Timer(Duration(milliseconds: 45), () {
        repaint = null;
        if (mounted) {
          setState(() {});
        }
      });
    }

    try {
      await agent.run(
        g,
        t.context(),
        (s) {
          turn.answer += s;
          update();
        },
        (s) {
          turn.note = [if (turn.note.isNotEmpty) turn.note, s].join('\n');
          update();
        },
      );
    } catch (e) {
      turn.error = describe(e);
    } finally {
      repaint?.cancel();
      repaint = null;
      if (agent.unsaved && mounted) toast(context, '用量未能写入本地');
      if (agent.stopped) turn.error = '已停止生成';
      await persist();
      if (mounted) {
        setState(() => running = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) {
      return Scaffold(
        body: Center(
          child: failed
              ? TextButton(
                  onPressed: () {
                    setState(() => failed = false);
                    load();
                  },
                  child: Text('本机数据读取失败，点击重试'),
                )
              : Mark(70),
        ),
      );
    }
    final active = running != null;
    final appearance = Appearance.of(context).look;
    final media = MediaQuery.of(context);
    final room =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compact = room < 240;
    final floating = appearance.floating && !compact;
    final t = current;
    return Scaffold(
      key: scaffoldKey,
      drawerEnableOpenDragGesture: !active,
      drawer: menu(),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: t != null || appearance.black && context.dark
                ? [context.paper, context.paper, context.paper]
                : context.dark
                ? [
                    Color.alphaBlend(
                      context.accent.withValues(alpha: .08),
                      context.paper,
                    ),
                    context.paper,
                    context.paper,
                  ]
                : [context.mist, context.paper, context.paper],
            stops: [0, .44, 1],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 680),
              child: Column(
                children: [
                  if (!compact)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: '菜单',
                            onPressed: active
                                ? null
                                : () {
                                    focus.unfocus();
                                    scaffoldKey.currentState?.openDrawer();
                                  },
                            icon: const Icon(Icons.menu_rounded, size: 26),
                          ),
                          Expanded(
                            child: Center(
                              child: Text(
                                'Luma',
                                style: context.strong.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.6,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '新对话',
                            onPressed: active ? null : newChat,
                            style: IconButton.styleFrom(
                              minimumSize: const Size.square(48),
                            ),
                            icon: const ActionIcon(
                              ActionGlyph.compose,
                              size: 24,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: t == null
                        ? Welcome(
                            (s) {
                              input.text = s;
                              focus.requestFocus();
                            },
                            g.ready,
                            setup,
                          )
                        : FollowChat(
                            (scroll) => ListView.builder(
                              controller: scroll,
                              key: ObjectKey(t),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: t.turns.length,
                              itemBuilder: (_, i) {
                                final last = i == t.turns.length - 1;
                                return Exchange(
                                  t.turns[i],
                                  active && last,
                                  !active && last
                                      ? () => send(retry: true)
                                      : null,
                                  key: ObjectKey(t.turns[i]),
                                );
                              },
                            ),
                            key: followKey,
                          ),
                  ),
                  Container(
                    margin: floating
                        ? const EdgeInsets.fromLTRB(15, 8, 15, 10)
                        : EdgeInsets.zero,
                    padding: compact
                        ? const EdgeInsets.symmetric(horizontal: 8)
                        : const EdgeInsets.fromLTRB(12, 3, 10, 10),
                    decoration: BoxDecoration(
                      color: context.card,
                      borderRadius: BorderRadius.circular(floating ? 27 : 0),
                      border: floating
                          ? Border.all(color: context.line)
                          : Border(top: BorderSide(color: context.line)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0f134035),
                          blurRadius: 24,
                          offset: Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        TextField(
                          controller: input,
                          focusNode: focus,

                          minLines: 1,
                          maxLines: room < 340
                              ? 1
                              : room < 480
                              ? 2
                              : 4,
                          textInputAction: TextInputAction.newline,
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: compact
                                ? const EdgeInsets.all(6)
                                : const EdgeInsets.fromLTRB(8, 16, 8, 16),
                            hintText: '给 Luma 发消息…',
                          ),
                        ),
                        Row(
                          children: [
                            IconButton(
                              tooltip: '切换模型 · ${g.provider} · ${g.model}',
                              onPressed: active ? null : choose,
                              icon: Brand(g.provider, size: 25),
                            ),
                            if (g.active.availableTools.contains('web_search'))
                              IconButton(
                                tooltip: g.uses('web_search')
                                    ? '联网搜索已开启，点击关闭'
                                    : '开启联网搜索',
                                onPressed: active ? null : toggleSearch,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size.square(48),
                                ),
                                icon: Icon(
                                  Icons.language_rounded,
                                  size: 22,
                                  color: g.uses('web_search')
                                      ? context.accent
                                      : context.secondary,
                                ),
                                isSelected: g.uses('web_search'),
                                selectedIcon: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: context.mist,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.language_rounded,
                                    size: 22,
                                    color: context.accent,
                                  ),
                                ),
                              ),
                            if (g.effort.isEmpty)
                              const Spacer()
                            else
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed: active
                                        ? null
                                        : () async {
                                            focus.unfocus();
                                            final level = await panel<String>(
                                              context,
                                              EffortPanel(
                                                book.active,
                                                selected: g.effort,
                                              ),
                                            );
                                            if (level != null && mounted) {
                                              setState(
                                                () => chatEffort = level,
                                              );
                                            }
                                          },
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            MediaQuery.sizeOf(context).width <
                                                        360 ||
                                                    MediaQuery.textScalerOf(
                                                          context,
                                                        ).scale(14) >
                                                        18
                                                ? efforts[g.effort]!
                                                : '推理 · ${efforts[g.effort]}',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const Icon(
                                          Icons.expand_more_rounded,
                                          size: 17,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            IconButton.filled(
                              tooltip: active ? '停止生成' : '发送',
                              style: IconButton.styleFrom(
                                minimumSize: Size(48, 48),
                                backgroundColor: context.accent,
                                foregroundColor: Theme.of(
                                  context,
                                ).colorScheme.onPrimary,
                              ),
                              onPressed: active ? running!.stop : send,
                              icon: Icon(
                                active
                                    ? Icons.stop_rounded
                                    : Icons.arrow_upward_rounded,
                                size: 25,
                              ),
                            ),
                          ],
                        ),
                      ],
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
