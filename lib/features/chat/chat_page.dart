import 'package:prism_ui/prism_ui.dart' as prism;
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
import '../../popover.dart';
import '../../preferences.dart';
import '../../settings.dart';
import '../../stats.dart';
import '../../services/diagnostics/trace_store.dart';
import '../../style.dart';
import '../diagnostics/trace_page.dart';
import '../assistants/assistants.dart';
import '../attachments/attachments.dart';
import '../mcp/mcp_page.dart';
import '../usage/usage.dart';
import '../preview/preview.dart';
import 'chat_controller.dart';
import 'widgets/question_panel.dart';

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
  final _selections = Expando<TextSelection>();
  final followKey = GlobalKey<FollowChatState>();
  final scaffoldKey = GlobalKey<ScaffoldState>();
  ChatController get chat => ref.read(chatProvider.notifier);
  Gateway get g => chat.gateway;
  Book get book => chat.book;
  bool recovering = false;
  bool _drawerOpen = false;
  bool _collapsed = false;
  bool _fullPreview = false;
  int? _restoreInput;
  ({
    Thread thread,
    Turn turn,
    AnswerVersion version,
    String answer,
    BlockPreview block,
  })?
  _preview;

  void _closePreview() => setState(() => _preview = null);
  void _showPreview(
    Thread thread,
    Turn turn,
    AnswerVersion version,
    BlockPreview block,
  ) {
    if (!mounted ||
        chat.current != thread ||
        turn.current != version ||
        !thread.turns.contains(turn)) {
      return;
    }
    setState(
      () => _preview = (
        thread: thread,
        turn: turn,
        version: version,
        answer: version.answer,
        block: block,
      ),
    );
  }

  // New conversations may have no Thread yet. Invalidate late UI callbacks
  // even when moving between two blank conversations.
  int _view = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reportVisibility();
  }

  bool get _visible =>
      !_drawerOpen && !_fullPreview && ModalRoute.isCurrentOf(context) != false;

  void _syncPreview(bool full) {
    if (_fullPreview == full) return;
    _fullPreview = full;
    if (full) {
      _restoreInput = focus.hasFocus ? _view : null;
    } else if (_restoreInput != null) {
      final view = _restoreInput;
      _restoreInput = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _visible && view == _view) focus.requestFocus();
      });
    }
    _reportVisibility();
  }

  void _reportVisibility() {
    if (!_visible) {
      chat.setChatVisible(false);
      return;
    }
    // Closing the drawer may immediately push History or switch conversations.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _visible) chat.setChatVisible(true);
    });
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

  void _switchInput(Thread? previous, Thread? next) {
    final value = next?.draft ?? '';
    // The first edit creates a thread. Keep the keyboard's composing range.
    if (previous == null &&
        next != null &&
        next.turns.isEmpty &&
        input.text == value &&
        focus.hasFocus) {
      return;
    }
    _view++;
    if (previous != null) _selections[previous] = input.selection;
    final selection = next == null ? null : _selections[next];
    input.value = TextEditingValue(
      text: value,
      selection:
          selection != null &&
              selection.isValid &&
              selection.end <= value.length
          ? selection
          : TextSelection.collapsed(offset: value.length),
    );
  }

  void newChat({bool temporary = false}) {
    focus.unfocus();
    if (chat.current == null && !temporary) _view++;
    chat.newChat(temporary: temporary);
  }

  Future<void> setup([int? position]) async {
    focus.unfocus();
    final i = position ?? book.index;
    final draft = i == book.items.length ? Gateway.fresh() : book.items[i];
    final first = position == null && !draft.ready;
    Future<bool> save(Gateway v) async {
      if (!mounted) return false;
      if (chat.damagedConfig &&
          !await confirm(
            context,
            '替换无法读取的配置？',
            '请确认已保留原文件。也可以返回设置导入其他配置。',
            '替换',
          )) {
        return false;
      }
      if (!mounted) return false;
      final next = book.put(i, v).withoutLegacyPrompts();
      // An unsent first question belongs to this setup. Keep the usual
      // cross-provider confirmation when the user chooses to send it.
      await chat.applyBook(
        next,
        preserveThread: first && chat.current?.turns.isEmpty == true,
      );
      return mounted && identical(book, next);
    }

    final v = await Navigator.push<Gateway>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            Settings(draft, chat.ledger, onStart: first ? save : null),
      ),
    );
    if (v != null) await save(v);
  }

  Future<void> choose({bool compare = false}) async {
    focus.unfocus();
    final c = chat;
    final view = _view;
    final v = await snapPanel<(int, String)>(
      context,
      (controller) =>
          Chooser(book, scrollController: controller, onFavorite: c.favorite),
    );
    if (v == null || !mounted || view != _view || (compare && c.busy)) return;
    final (i, op) = v;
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
          mounted &&
          view == _view &&
          !c.busy) {
        await send(retry: true, override: next);
      }
      return;
    }
    await c.applyBook(book.put(i, next), preserveThread: true);
  }

  Future<void> selectAssistant() async {
    final c = chat;
    final view = _view;
    final profile = await showAssistantPicker(
      context,
      c.assistants,
      book: c.book,
      selectedId: c.assistant.id,
    );
    if (profile != null && mounted && view == _view) {
      await c.switchAssistant(profile);
    }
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
    final view = _view;
    await chat.submit(
      text: input.text,
      retry: retry,
      more: more,
      override: override,
      approveScript: (title, body) => mounted
          ? confirm(context, title, body, '允许这一次')
          : Future.value(false),
      approve: (request) =>
          mounted ? askMcpApproval(context, request) : Future.value(false),
      confirmTransfer: (url) => override != null && override.url == url
          ? Future.value(true)
          : confirm(
              context,
              more ? '确认续写目标？' : '切换对话供应商？',
              more
                  ? '将原问题、已有回答、选用的历史和附件发往 ${g.name}（$url），使用 ${g.model} 续写。'
                  : '继续会将当前提问、选用的历史内容和附件发送至 $url。取消后可另开新对话。',
              '继续',
            ),
      onSubmitted: () {
        if (!mounted || view != _view) return;
        if (!retry) input.clear();
        final follow = followKey.currentState;
        if (!more && follow != null && follow.widget.thread == chat.current) {
          follow.resume();
        }
      },
    );
  }

  void open(Thread t, [String? id]) {
    focus.unfocus();
    chat.open(t);
    if (id != null) jump(t, id);
  }

  void jump(Thread thread, String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && thread == chat.current) {
        followKey.currentState?.jumpToTurn(id);
      }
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
          onExport: exportRecords,
          onExportSelected: TraceStore.from(c.vault) == null
              ? null
              : (anchor, threads) => showTraceArchivePage(
                  anchor,
                  threads,
                  c.ledger,
                  book: c.book,
                ),
          onJump: (value) => match = value,
        ),
      ),
    );
    if (!mounted) return;
    if (v != null) open(v, match);
  }

  Future<void> findInChat(Thread t) async {
    final id = await searchThread(context, t);
    if (id != null && mounted) jump(t, id);
  }

  Future<void> attachments({bool recover = false}) async {
    final c = chat;
    final view = _view;
    final existing = c.current?.draftAttachments;
    final files = await (recover
        ? recoverAttachments(context, existing: existing ?? const [])
        : pickAttachments(context, existing: existing ?? const []));
    if (files == null || files.isEmpty) return;
    if (mounted &&
        view == _view &&
        !c.busy &&
        identical(existing, c.current?.draftAttachments)) {
      c.updateAttachments([...?existing, ...files]);
      return;
    }
    // A late picker result owns only its newly imported files.
    try {
      await deleteAttachments(files);
      if (mounted) toast(context, '草稿已切换，请重新选择附件');
    } catch (_) {
      if (mounted) toast(context, '未添加附件，部分本地文件未能清理');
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
    if (edit) focus.requestFocus();
  }

  Widget message(Thread t, int i) {
    final turn = t.turns[i], c = chat;
    final last = i == t.turns.length - 1;
    final version = turn.current;
    return PreviewTarget(
      open: (block) => _showPreview(t, turn, version, block),
      child: Exchange(
        turn,
        c.busy && last,
        !c.busy && last ? () => send(retry: true) : null,
        key: ValueKey(turn.id),
        busy: c.busy,
        connection: last ? c.connectionOf(t) : null,
        runStatus: last && c.busy ? c.statusOf(t) : null,
        ledger: c.ledger,
        thread: t,
        onTrace: t.temporary || TraceStore.from(c.vault) == null
            ? null
            : (id) => showTracePage(
                context,
                t,
                c.ledger,
                turnId: turn.id,
                requestId: id,
                secrets: [for (final g in c.book.items) g.key],
              ),
        onQuote: (text) {
          if (mounted && c.current == t && !c.busy) quote(text);
        },
        onChanged: () => c.save(t),
        onContinue: last ? () => send(retry: true, more: true) : null,
        onUndoContinuation: last ? () => c.undoContinuation(turn) : null,
        onCompare: last ? () => choose(compare: true) : null,
        onEdit: () => branch(i, true),
        onBranch: () => branch(i, false),
        onBookmark: () {
          turn.bookmarked = !turn.bookmarked;
          unawaited(c.save(t));
        },
      ),
    );
  }

  Future<void> exportRecords(BuildContext anchor, Thread thread) =>
      showTracePage(
        anchor,
        thread,
        chat.ledger,
        save: chat.save,
        secrets: [for (final g in chat.book.items) g.key],
      );

  Future<void> options(BuildContext anchor, Thread t, bool compress) async {
    final hasUsage = chat.ledger.forSession(t.id).isNotEmpty;
    final op = await popover<Object>(
      anchor,
      Builder(
        builder: (c) {
          void select(String op) => Navigator.pop(c, op);
          return MenuList([
            MenuRow(
              '在对话中查找',
              () => select('search'),
              icon: const Icon(Icons.search_rounded),
            ),
            if (hasUsage)
              MenuRow(
                '会话用量',
                () => select('usage'),
                icon: const Icon(Icons.bar_chart_rounded),
              ),
            if (!t.temporary)
              SubmenuRow(
                '管理与导出',
                icon: const Icon(Icons.folder_open_rounded),
                menu: threadActionMenu(t, export: true),
              ),
            if (!t.temporary && TraceStore.from(chat.vault) != null)
              MenuRow(
                '本机调试记录',
                () => select('trace'),
                icon: const Icon(Icons.bug_report_outlined),
                checked: t.debugLogging,
              ),
            Divider(height: 12, indent: 12, endIndent: 12, color: c.line),
            MenuRow(
              '保留早期摘录',
              () => select('summary'),
              icon: const Icon(Icons.notes_rounded),
              checked: compress,
            ),
          ]);
        },
      ),
      width: 216,
      hasSubmenu: !t.temporary,
    );
    if (!mounted || t != chat.current) return;
    switch (op) {
      case 'trace':
        await exportRecords(context, t);
      case 'search':
        findInChat(t);
      case 'usage':
        showSessionUsage(context, chat.ledger, t.id);
      case ThreadAction action:
        await runThreadAction(
          context,
          t,
          action,
          save: chat.save,
          onExport: exportRecords,
        );
      case 'summary':
        chat.toggleSummary();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    ref.listen(chatProvider, (previous, next) {
      if (previous?.thread != next.thread) {
        _switchInput(previous?.thread, next.thread);
      }
      if (next.notice != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && next.thread == chat.current) {
            toast(context, next.notice!);
          }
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
    final owner = _preview;
    if (owner != null &&
        (owner.thread != state.thread ||
            !owner.thread.turns.contains(owner.turn) ||
            owner.turn.current != owner.version ||
            owner.version.answer != owner.answer)) {
      _preview = null;
    }
    return PopScope(
      canPop: !_drawerOpen && _preview == null,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_drawerOpen) {
          closeMenu();
        } else if (_preview != null) {
          _closePreview();
        }
      },
      child: _chatView(state),
    );
  }

  // Keep the same message subtree while the keyboard resizes the viewport.
  // FollowChat still observes layout changes to preserve its scroll position.
  Widget _messages(ChatState state) {
    final t = state.thread;
    if (t == null || t.turns.isEmpty) {
      return Welcome(
        (s) {
          input.text = s;
          chat.updateDraft(s);
          focus.requestFocus();
        },
        g.ready,
        setup,
      );
    }
    return FollowChat.turns(
      key: followKey,
      thread: t,
      onPosition: (a) => chat.rememberPosition(t, a),
      itemBuilder: (_, i) => message(t, i),
    );
  }

  Widget _chatView(ChatState state) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 720;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    final block = _preview?.block;
    final dock = block != null && width >= (largeText ? 1080 : 960);
    final full = block != null && !dock;
    _syncPreview(full);
    final allowDrawer = !wide && !full;
    // Let DrawerController remove its local history entry and notify Scaffold
    // before detaching an open drawer when the window grows.
    if (!allowDrawer && _drawerOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _drawerOpen) closeMenu();
      });
    }
    final sidebar =
        wide &&
        !_collapsed &&
        (block == null || width >= (largeText ? 1400 : 1280));
    return Scaffold(
      key: scaffoldKey,
      onDrawerChanged: (open) {
        setState(() => _drawerOpen = open);
        _reportVisibility();
      },
      drawerEnableOpenDragGesture: allowDrawer,
      drawer: allowDrawer || _drawerOpen
          ? Builder(builder: (_) => menu())
          : null,
      body: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: full,
            child: Offstage(
              offstage: full,
              child: Row(
                children: [
                  SizedBox(
                    width: sidebar ? (width < 960 ? 232 : 272) : 0,
                    child: sidebar
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              color: context.paper,
                              border: Border(
                                right: BorderSide(color: context.line),
                              ),
                            ),
                            child: menu(permanent: true),
                          )
                        : null,
                  ),
                  Expanded(
                    child: _chatColumn(
                      state,
                      wide: wide,
                      sidebar: sidebar,
                      returnToList: dock && width < (largeText ? 1400 : 1280),
                    ),
                  ),
                  if (dock) ...[
                    VerticalDivider(width: 1, color: context.line),
                    SizedBox(
                      width: (width * .38).clamp(420.0, 680.0),
                      child: SafeArea(
                        child: PreviewPane(
                          key: ValueKey((_preview!.version.id, block.index)),
                          block: block,
                          close: _closePreview,
                          docked: true,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (full)
            SafeArea(
              child: PreviewPane(block: block, close: _closePreview),
            ),
        ],
      ),
    );
  }

  Widget _chatColumn(
    ChatState state, {
    required bool wide,
    required bool sidebar,
    required bool returnToList,
  }) {
    final active = state.busy, t = state.thread;
    final messages = _messages(state);
    final header = _header(
      state,
      wide: wide,
      sidebar: sidebar,
      returnToList: returnToList,
    );
    final wantsFloating = Appearance.of(context).look.floating;
    // One layout animation may deliver many heights. Reuse each input variant
    // only within this chat build, never across changes of thread or controls.
    final composers = <(bool, int), Widget>{};
    final empty = t == null || t.turns.isEmpty;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: empty && !(Appearance.of(context).look.black && context.dark)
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
        child: LayoutBuilder(
          builder: (ctx, space) {
            final room = space.maxHeight;
            final compact = room < 240;
            final lines = room < 340
                ? 1
                : room < 480
                ? 2
                : 4;
            final bar = composers.putIfAbsent(
              (compact, lines),
              () => composer(
                visibleLines: lines,
                compact: compact,
                floating: wantsFloating && !compact,
                active: active,
              ),
            );
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: Column(
                  children: [
                    if (!compact) header,
                    Expanded(child: messages),
                    if (chat.pendingPrompt case final prompt?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: room * (compact ? .85 : .62),
                          ),
                          child: QuestionPanel(
                            prompt,
                            key: ObjectKey(prompt),
                            onStop: chat.stop,
                          ),
                        ),
                      )
                    else
                      bar,
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _header(
    ChatState state, {
    required bool wide,
    required bool sidebar,
    required bool returnToList,
  }) {
    final active = state.busy, t = state.thread;
    final hasOptions =
        t != null &&
        (t.turns.isNotEmpty ||
            !t.temporary && TraceStore.from(chat.vault) != null);
    final assistant = chat.assistant;
    prism.ButtonStyle toolbarStyle({bool primary = false}) =>
        prism.ButtonStyle.from(
          minimumSize: const Size.square(48),
          padding: EdgeInsets.zero,
          foregroundColor: primary ? context.accent : context.ink,
          shape: prism.AppShape.circle,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          prism.IconButton(
            style: toolbarStyle(),
            tooltip: !wide
                ? '菜单'
                : sidebar
                ? '收起会话栏'
                : returnToList
                ? '返回会话栏'
                : '展开会话栏',
            onPressed: () {
              if (!wide) {
                focus.unfocus();
                scaffoldKey.currentState?.openDrawer();
                return;
              }
              setState(() {
                if (returnToList) {
                  _preview = null;
                  _collapsed = false;
                } else {
                  _collapsed = !_collapsed;
                }
              });
            },
            icon: ActionIcon(
              wide ? ActionGlyph.sidebar : ActionGlyph.menu,
              size: 22,
            ),
          ),
          // Mirror the optional action so the text itself
          // stays on the chat column's center line.
          if (hasOptions) const SizedBox(width: 48),
          Expanded(
            child: Center(
              child: LumaGlass(
                radius: 24,
                child: prism.TextButton(
                  onPressed: active ? null : selectAssistant,
                  style: prism.ButtonStyle.from(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                  ),
                  child: Text(
                    t?.temporary == true ? '临时对话' : assistant.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.strong.copyWith(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (hasOptions)
            Builder(
              builder: (anchor) => prism.IconButton(
                tooltip: '对话选项',
                style: toolbarStyle(),
                icon: const ActionIcon(ActionGlyph.more, size: 21),
                onPressed: () => options(anchor, t, state.compress),
              ),
            ),
          prism.IconButton(
            tooltip: '新对话',
            style: toolbarStyle(primary: true),
            onPressed: newChat,
            icon: const ActionIcon(ActionGlyph.compose, size: 22),
          ),
        ],
      ),
    );
  }
}
