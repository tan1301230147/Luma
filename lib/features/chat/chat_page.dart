import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../action_glyph.dart';
import '../../chat.dart';
import '../../data.dart';
import '../../follow_chat.dart';
import '../../history.dart';
import '../../models.dart';
import '../../preferences.dart';
import '../../settings.dart';
import '../../stats.dart';
import '../../style.dart';
import '../assistants/assistants.dart';
import '../attachments/attachments.dart';
import '../mcp/mcp_page.dart';
import '../usage/usage.dart';
import 'chat_controller.dart';

part 'widgets/drawer.dart';
part 'widgets/composer.dart';

class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key});
  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage>
    with WidgetsBindingObserver {
  final input = TextEditingController(), focus = FocusNode();
  final followKey = GlobalKey<FollowChatState>();
  final scaffoldKey = GlobalKey<ScaffoldState>();
  ChatController get chat => ref.read(chatProvider.notifier);
  Gateway get g => chat.gateway;
  Book get book => chat.book;
  bool recovering = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      chat.flush();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void restoreInput() {
    final value = chat.current?.draft ?? '';
    input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void newChat({bool temporary = false}) {
    focus.unfocus();
    chat.newChat(temporary: temporary);
    restoreInput();
  }

  Future<void> setup([int? position]) async {
    if (chat.busy) return;
    focus.unfocus();
    final i = position ?? book.index;
    final v = await Navigator.push<Gateway>(
      context,
      MaterialPageRoute(
        builder: (_) => Settings(
          i == book.items.length ? const Gateway() : book.items[i],
          chat.ledger,
        ),
      ),
    );
    if (v != null && mounted) {
      if (chat.damagedConfig &&
          !await confirm(
            context,
            '替换无法读取的配置？',
            '请确认已保留原文件。也可以返回设置导入其他配置。',
            '替换',
          )) {
        return;
      }
      if (mounted) await chat.applyBook(book.put(i, v));
    }
  }

  Future<void> choose({bool compare = false}) async {
    focus.unfocus();
    final c = chat;
    final v = await showModalBottomSheet<(int, String)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => Chooser(book, onFavorite: c.favorite),
    );
    if (v == null || !mounted) return;
    final (i, op) = v;
    if (op == 'edit') return setup(i);
    if (op == 'delete') {
      if (await confirm(context, '删除供应商？', '同时移除该配置的密钥和模型，历史与用量仍会保留。', '删除') &&
          mounted) {
        await c.applyBook(book.remove(i));
      }
      return;
    }
    if (!op.startsWith('model:')) return;
    final next = book.items[i].remember(op.substring(6));
    if (compare) {
      if (!next.ready) {
        toast(context, '请先配置该供应商');
        return;
      }
      if (await confirm(
            context,
            '用 ${next.model} 回答？',
            '将向 ${Uri.parse(next.url).authority} 发送本轮提问、所需历史和附件，按一次新请求计量。原回答会保留。',
            '生成新版本',
          ) &&
          mounted) {
        await send(retry: true, override: next);
      }
      return;
    }
    await c.applyBook(book.put(i, next), preserveThread: true);
  }

  Future<void> selectAssistant() async {
    final c = chat;
    final profile = await showAssistantPicker(
      context,
      c.assistants,
      selectedId: c.assistant.id,
    );
    if (profile != null && mounted) await c.switchAssistant(profile);
  }

  Future<void> send({
    bool retry = false,
    bool more = false,
    Gateway? override,
  }) async {
    if (chat.busy) return;
    if (override == null && !g.ready) {
      await setup();
      return;
    }
    focus.unfocus();
    await chat.submit(
      text: input.text,
      retry: retry,
      more: more,
      override: override,
      approve: (request) =>
          mounted ? askMcpApproval(context, request) : Future.value(false),
      confirmTransfer: (url) => override != null && override.url == url
          ? Future.value(true)
          : confirm(
              context,
              '切换对话供应商？',
              '继续会将当前提问、选用的历史内容和附件发送至 $url。取消后可另开新对话。',
              '继续',
            ),
      onSubmitted: () {
        if (!mounted) return;
        if (!retry) input.clear();
        followKey.currentState?.resume();
      },
    );
  }

  void open(Thread t, [String? id]) {
    chat.open(t);
    restoreInput();
    if (id != null) jump(id);
  }

  void jump(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) followKey.currentState?.jumpToTurn(id);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> history() async {
    focus.unfocus();
    final c = chat;
    String? match;
    final v = await Navigator.push<Thread>(
      context,
      MaterialPageRoute(
        builder: (_) => History(
          c.all,
          c.remove,
          save: c.save,
          undo: c.restore,
          onJump: (value) => match = value,
        ),
      ),
    );
    if (!mounted) return;
    if (v != null) {
      open(v, match);
    } else if (c.current == null) {
      restoreInput();
    }
  }

  Future<void> findInChat(Thread t) async {
    final id = await searchThread(context, t);
    if (id != null && mounted) jump(id);
  }

  Future<void> attachments({bool recover = false}) async {
    final c = chat;
    final existing = c.current?.draftAttachments ?? <Json>[];
    final files = await (recover
        ? recoverAttachments(context, existing: existing)
        : pickAttachments(context, existing: existing));
    if (mounted && files != null && files.isNotEmpty) {
      c.updateAttachments([...existing, ...files]);
    }
  }

  void quote(String text) {
    final quoted = text.trim().split('\n').map((s) => '> $s').join('\n');
    final value = '${input.text.isEmpty ? '' : '${input.text}\n\n'}$quoted\n\n';
    input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    chat.updateDraft(value);
    focus.requestFocus();
  }

  void branch(int index, bool edit) {
    chat.fork(index, edit: edit);
    restoreInput();
    if (edit) focus.requestFocus();
  }

  Widget message(Thread t, int i) {
    final turn = t.turns[i], c = chat;
    final last = i == t.turns.length - 1;
    return Exchange(
      turn,
      c.busy && last,
      !c.busy && last ? () => send(retry: true) : null,
      key: ValueKey(turn.id),
      busy: c.busy,
      ledger: c.ledger,
      thread: t,
      onQuote: quote,
      onChanged: () => c.save(t),
      onContinue: last ? () => send(retry: true, more: true) : null,
      onCompare: last ? () => choose(compare: true) : null,
      onEdit: () => branch(i, true),
      onBranch: () => branch(i, false),
      onBookmark: () {
        turn.bookmarked = !turn.bookmarked;
        unawaited(c.save(t));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    ref.listen(chatProvider, (previous, next) {
      if (previous?.thread != next.thread && next.thread == null) {
        restoreInput();
      }
      if (next.notice != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) toast(context, next.notice!);
        });
      }
      if (next.phase == ChatPhase.ready && !recovering && Platform.isAndroid) {
        recovering = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(attachments(recover: true));
        });
      }
    });
    if (state.phase != ChatPhase.ready) {
      return Scaffold(
        body: Center(
          child: state.phase == ChatPhase.failed
              ? TextButton(
                  onPressed: chat.load,
                  child: const Text('本机数据读取失败，点击重试'),
                )
              : const Mark(70),
        ),
      );
    }
    final active = state.busy, t = state.thread;
    final media = MediaQuery.of(context);
    final room =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compact = room < 240;
    final floating = Appearance.of(context).look.floating && !compact;
    final empty = t == null || t.turns.isEmpty;
    final assistant = chat.assistant;
    return Scaffold(
      key: scaffoldKey,
      drawerEnableOpenDragGesture: !active,
      drawer: menu(),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors:
                empty && !(Appearance.of(context).look.black && context.dark)
                ? [
                    Color.alphaBlend(
                      context.accent.withValues(alpha: .08),
                      context.paper,
                    ),
                    context.paper,
                    context.mist,
                  ]
                : [context.paper, context.paper, context.paper],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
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
                              child: TextButton(
                                onPressed: active ? null : selectAssistant,
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        t?.temporary == true
                                            ? '临时对话'
                                            : assistant.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.strong.copyWith(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -.6,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.expand_more_rounded,
                                      color: context.secondary,
                                      size: 18,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (!empty)
                            PopupMenuButton<String>(
                              tooltip: '对话选项',
                              onSelected: (op) {
                                if (op == 'search') findInChat(t);
                                if (op == 'usage') {
                                  showSessionUsage(context, chat.ledger, t.id);
                                }
                                if (op == 'more') {
                                  threadActions(
                                    context,
                                    t,
                                    save: chat.save,
                                    onSearch: () => findInChat(t),
                                  );
                                }
                                if (op == 'summary') chat.toggleSummary();
                              },
                              enabled: !active,
                              itemBuilder: (_) => [
                                if (chat.ledger.forSession(t.id).isNotEmpty)
                                  const PopupMenuItem(
                                    value: 'usage',
                                    child: Text('会话用量'),
                                  ),
                                const PopupMenuItem(
                                  value: 'search',
                                  child: Text('在对话中查找'),
                                ),
                                if (!t.temporary)
                                  const PopupMenuItem(
                                    value: 'more',
                                    child: Text('管理与导出'),
                                  ),
                                CheckedPopupMenuItem(
                                  value: 'summary',
                                  checked: state.compress,
                                  child: const Text('超出预算时保留早期摘录'),
                                ),
                              ],
                            ),
                          IconButton(
                            tooltip: '新对话',
                            onPressed: active ? null : newChat,
                            icon: const ActionIcon(
                              ActionGlyph.compose,
                              size: 24,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: empty
                        ? Welcome(
                            (s) {
                              input.text = s;
                              chat.updateDraft(s);
                              focus.requestFocus();
                            },
                            g.ready,
                            setup,
                          )
                        : FollowChat.turns(
                            key: followKey,
                            thread: t,
                            onPosition: (a) => chat.rememberPosition(t, a),
                            itemBuilder: (_, i) => message(t, i),
                          ),
                  ),
                  composer(
                    room: room,
                    compact: compact,
                    floating: floating,
                    active: active,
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
