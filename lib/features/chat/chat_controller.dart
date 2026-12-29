import 'dart:async';
import 'package:flutter/foundation.dart' show Listenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../agent.dart';
import '../../services/speech/controller.dart';
import '../../services/agent/interactive_tools.dart';
import '../../data.dart';
import '../../file_vault.dart';
import '../../meter.dart';
import '../../pricing.dart';
import '../../infrastructure/storage/conversation_store.dart';
import '../../services/attachments/attachments.dart';
import '../../services/diagnostics/trace_store.dart';
import '../../services/mcp/mcp_service.dart';
import '../../services/skills/skill_store.dart';
import '../../services/skills/skill_python.dart';
import '../assistants/assistant_store.dart';
import 'request_plan.dart';

part 'chat_run.dart';

final vaultProvider = Provider<Vault>(
  (ref) => throw StateError('Missing Luma vault'),
);
final createAgentProvider = Provider<Agent Function(Ledger)>(
  (ref) =>
      (ledger) => Agent(ledger),
);
final ledgerProvider = Provider((ref) {
  final ledger = Ledger(ref.watch(vaultProvider));
  ref.onDispose(ledger.dispose);
  return ledger;
}, dependencies: [vaultProvider]);
final chatProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
  dependencies: [vaultProvider, ledgerProvider, createAgentProvider],
);

enum ChatPhase { loading, ready, failed }

typedef SidebarSections = ({
  List<Thread> running,
  List<Thread> temporary,
  List<Thread> pinned,
  Map<DateTime, List<Thread>> recent,
});

class ChatState {
  final ChatPhase phase;
  final Book book;
  final Thread? thread;
  final bool busy;
  final String? notice;
  final String? effort;
  final bool? search;
  const ChatState(
    this.phase,
    this.book,
    this.thread,
    this.busy,
    this.effort,
    this.search, {
    this.notice,
  });
}

class ChatController extends Notifier<ChatState> {
  late final Vault vault;
  late final SpeechController speech;
  late final ConversationStore store;
  late final Ledger ledger;
  late final AssistantStore assistants;
  late final SkillStore skills;
  final all = <Thread>[];
  Book _book = Book.read(null);
  Book get book => _book;
  set book(Book value) {
    _book = value;
    ledger.setBook(value);
  }

  Thread? current;
  String? effort;
  bool? search;
  final _runs = <String, _ChatRun>{};
  final _backgroundTemporary = <Thread>{};
  final _options = Expando<_ChatOptions>();
  final _deleting = <Thread>{};
  final _draftRevision = ValueNotifier(0);
  Listenable get draftChanges => _draftRevision;
  SidebarSections? _sections;
  bool _visible = true;
  int _submission = 0;
  ValueNotifier<String?>? connectionOf(Thread t) => _runs[t.id]?.connection;
  bool get busy => _runs.containsKey(current?.id);
  Iterable<Thread> get visibleThreads sync* {
    if (current case final t? when t.temporary) yield t;
    yield* _backgroundTemporary;
    yield* all;
  }

  // Store only the displayed threads. Day labels depend on today's date and
  // are resolved by the drawer each time it is shown.
  SidebarSections get sidebarSections => _sections ??= _groupThreads();

  SidebarSections _groupThreads() {
    final running = <Thread>[], temporary = <Thread>[], history = <Thread>[];
    for (final t in visibleThreads) {
      if (t.temporary && t.turns.isEmpty) continue;
      if (_runs.containsKey(t.id)) {
        running.add(t);
      } else if (t.temporary) {
        temporary.add(t);
      } else if (!t.archived) {
        history.add(t);
      }
    }
    history.sort(
      (a, b) => a.pinned == b.pinned
          ? b.time.compareTo(a.time)
          : a.pinned
          ? -1
          : 1,
    );
    final pinned = <Thread>[], recent = <DateTime, List<Thread>>{};
    for (final t in history.take(32)) {
      if (t.pinned) {
        pinned.add(t);
      } else {
        final date = t.time;
        (recent[DateTime(date.year, date.month, date.day)] ??= []).add(t);
      }
    }
    return (
      running: running,
      temporary: temporary,
      pinned: pinned,
      recent: recent,
    );
  }

  UserPrompt? get pendingPrompt => _runs[current?.id]?.prompt;

  String? statusOf(Thread t) {
    final run = _runs[t.id];
    if (run?.prompt != null) return '待回答';
    if (run != null) return run.approval == null ? '生成中' : '待确认';
    final listed = t.listing;
    final turn = listed == null ? t.turns.lastOrNull : null;
    final status = listed == null
        ? turn?.versions[turn.lastRequestIndex].status
        : AnswerStatus.values.byName(listed['status']);
    return switch (status) {
      AnswerStatus.success => '已完成',
      AnswerStatus.failed => '失败',
      AnswerStatus.stopped => '已停止',
      AnswerStatus.interrupted => '已中断',
      _ => null,
    };
  }

  void setChatVisible(bool visible) {
    _visible = visible;
    if (visible) _resumeApproval();
  }

  void _resumeApproval() {
    final run = _runs[current?.id];
    if (run?.approval == null) return;
    scheduleMicrotask(() {
      if (alive && _visible && current == run!.thread) run.present();
    });
  }

  ChatPhase _phase = ChatPhase.loading;
  Timer? _draft, _anchor;
  bool _configDamaged = false;
  bool get damagedConfig => _configDamaged;
  bool get alive => ref.mounted;
  AssistantProfile get assistant => assistants.byId(current?.assistantId);
  Gateway get gateway {
    var g = assistant.apply(book.active);
    if (effort != null) g = g.tune(effort!);
    if (search == false && g.uses('web_search')) {
      g = g.withTools(g.selectedTools.where((t) => t != 'web_search').toList());
    }
    return g;
  }

  @override
  ChatState build() {
    vault = ref.watch(vaultProvider);
    ledger = ref.watch(ledgerProvider);
    speech = SpeechController(vault, notice: (message) => refresh(message));
    unawaited(speech.load());
    store = ConversationStore(vault);
    assistants = AssistantStore(vault, reload: _reloadAssistants);
    skills = SkillStore(vault);
    ref.onDispose(() {
      speech.dispose();
      _draftRevision.dispose();
      _draft?.cancel();
      _anchor?.cancel();
      for (final run in _runs.values) {
        run.stop();
      }
      assistants.dispose();
      skills.dispose();
    });
    Future.microtask(load);
    return _view();
  }

  ChatState _view([String? notice]) =>
      ChatState(_phase, book, current, busy, effort, search, notice: notice);
  void refresh([String? notice]) {
    _sections = null;
    if (alive) state = _view(notice);
  }

  Future<void> load() async {
    if (!alive || _runs.isNotEmpty) return;
    _phase = ChatPhase.loading;
    refresh();
    final warnings = <String>[];
    try {
      try {
        book = Book.read(await vault.read('gateway'));
        _configDamaged = false;
      } catch (_) {
        _configDamaged = true;
        warnings.add('配置无法读取，请到设置导入有效配置');
      }
      if (!alive) return;
      await Prices.instance.load(vault.read);
      if (!alive) return;
      unawaited(ledger.load());
      try {
        if (!_configDamaged) {
          book = await assistants.loadWithBook(book);
          warnings.addAll(assistants.warnings);
          if (book.active.model != book.active.defaultId) {
            book = book.put(
              book.index,
              book.active.choose(book.active.defaultId),
            );
          }
        }
      } catch (_) {
        warnings.add('助手配置未能载入');
      }
      if (!alive) return;
      try {
        await skills.load();
      } catch (_) {
        warnings.add('技能未能载入');
      }
      if (!alive) return;
      await McpService.instance.load(vault);
      if (!alive) return;
      final threads = await store.load();
      if (!alive) return;
      all
        ..clear()
        ..addAll(threads);
      if (store.damagedCount != 0) {
        warnings.add('有 ${store.damagedCount} 条会话无法读取，已保留原文件');
      }
      if (store.tornTail) warnings.add('部分记录不完整，已恢复完整轮次');
      if (store.indexRecovered) warnings.add('已从会话文件重建列表');
      if (vault case final FileVault disk
          when store.damagedCount == 0 &&
              !store.indexRecovered &&
              !store.tornTail) {
        try {
          await pruneAttachments(_retained, store: AttachmentStore(disk.root));
        } catch (_) {
          warnings.add('未能清理失效附件');
        }
      }
      _defaults(assistants.active);
      _phase = ChatPhase.ready;
      refresh(warnings.isEmpty ? null : warnings.join('。'));
    } catch (_) {
      _phase = ChatPhase.failed;
      refresh();
    }
  }

  // Repair only the paired documents. Startup restoration replaces live
  // Thread objects and prunes attachments that may still be in a draft.
  Future<void> _reloadAssistants() async {
    if (!alive || _runs.isNotEmpty) return;
    final config = Book.read(await vault.read('gateway'));
    if (!alive || _runs.isNotEmpty) return;
    final next = await assistants.loadWithBook(config);
    if (!alive) return;
    _configDamaged = false;
    final active = book.active;
    final index = next.items.indexWhere(
      (g) => g.id == active.id && g.ids.contains(active.model),
    );
    if (current != null && index >= 0) {
      book = next.put(index, next.items[index].choose(active.model));
    } else {
      book = next.put(next.index, next.active.choose(next.active.defaultId));
      _defaults(assistant);
    }
    final warnings = assistants.warnings;
    refresh(warnings.isEmpty ? null : warnings.join('。'));
  }

  void _defaults(AssistantProfile p) {
    final next = p.defaults(book);
    final selected = book.items[next.index].choose(next.active.model);
    book = book.put(next.index, selected);
    effort = null;
    search = null;
  }

  void applyChatOptions(String level, bool? webSearch) {
    final defaults = assistant.apply(book.active);
    effort = level.isEmpty || level == defaults.effort ? null : level;
    search = webSearch == false && defaults.uses('web_search') ? false : null;
    refresh();
  }

  Future<void> applyBook(
    Book next, {
    bool keepEffort = false,
    bool preserveThread = false,
  }) async {
    if (assistants.migrationPending) {
      refresh('请先在助手页重试保存配置迁移');
      return;
    }
    // Only startup migration can transfer an inherited legacy role. An
    // imported provider must never replace an already configured assistant.
    // An independent title-model choice must not reset conversation controls.
    if (next.titleGeneration != book.titleGeneration &&
        identical(next.active, book.active)) {
      keepEffort = true;
    }
    next = next.withoutLegacyPrompts();
    final owner = current;
    final previous = book.active;
    final submission = _submission;
    try {
      await vault.save('gateway', next.toJson());
      if (!alive) return;
      _configDamaged = false;
      String? warning;
      if (!assistants.loaded) {
        // Startup skipped assistant migration while the provider file was
        // damaged. Restore the role and effective permissions before sending.
        try {
          next = await assistants.loadWithBook(next);
          if (assistants.warnings.isNotEmpty) {
            warning = assistants.warnings.join('。');
          }
        } catch (_) {
          warning = '助手配置未能载入，请到助手页重试';
        }
        if (!alive) return;
      }
      if (current != owner || submission != _submission) {
        if (owner != null && owner != current && preserveThread) {
          _options[owner] = (
            provider: next.active.id,
            model: next.active.model,
            effort: keepEffort ? _options[owner]?.effort : null,
            search: keepEffort ? _options[owner]?.search : null,
          );
        }
        final selected = book.active;
        final index = next.items.indexWhere((g) => g.id == selected.id);
        if (index >= 0 && next.items[index].ids.contains(selected.model)) {
          book = next.put(index, next.items[index].choose(selected.model));
        } else {
          book = next;
          _defaults(assistant);
        }
        refresh(warning);
        return;
      }
      if (!preserveThread && next.active.url != previous.url) {
        _activate(null);
      }
      if (!keepEffort) {
        effort = null;
        search = null;
      }
      book = next;
      refresh(warning);
    } catch (_) {
      refresh('供应商配置保存失败');
    }
  }

  Future<void> saveModelOrder(Book next) async {
    if (assistants.migrationPending) throw StateError('助手配置待迁移');
    final before = book;
    await vault.save('gateway', next.toJson());
    if (!alive) return;
    if (identical(before, book)) {
      book = next;
    } else {
      // A different conversation may have become active during the write.
      final updated = {for (final g in next.items) g.id: g};
      book = Book(
        [
          for (final g in book.items)
            if (updated[g.id] case final change?)
              Gateway.from({
                ...g.toJson(),
                'models': change.ids,
                'favorites': change.favorites,
                'favoriteRanks': change.favoriteRanks,
              })
            else
              g,
        ],
        book.index,
        book.titleGeneration,
      );
    }
    refresh();
  }

  Future<void> switchAssistant(AssistantProfile p) async {
    if (busy) return;
    final t = current;
    try {
      await assistants.select(p.id);
      if (!alive || current != t || busy) return;
      _defaults(p);
      if (t != null) {
        t.assistantId = p.id;
        await save(t);
      }
      refresh();
    } catch (_) {
      refresh('未能保存助手设置');
    }
  }

  void newChat({bool temporary = false}) {
    _activate(null);
    book = book.put(book.index, book.active.choose(book.active.defaultId));
    _defaults(assistants.active);
    if (temporary) {
      current = Thread(gateway.url, temporary: true)
        ..assistantId = assistant.id;
    }
    refresh();
  }

  void open(Thread value) {
    if (current == value || _deleting.contains(value)) return;
    _activate(value);
    final choices = _options[value];
    final index = book.items.indexWhere((g) => g.id == choices?.provider);
    if (choices != null &&
        index >= 0 &&
        book.items[index].ids.contains(choices.model)) {
      book = book.put(index, book.items[index].choose(choices.model));
      effort = choices.effort;
      search = choices.search;
    } else if (value.assistantId != null) {
      _defaults(assistant);
    }
    refresh();
    _resumeApproval();
  }

  void _activate(Thread? value) {
    _submission++;
    final old = current;
    speech.stop();
    current = value;
    if (value != null) _backgroundTemporary.remove(value);
    if (old != null && !identical(old, value)) {
      _options[old] = (
        provider: book.active.id,
        model: book.active.model,
        effort: effort,
        search: search,
      );
      _draft?.cancel();
      _anchor?.cancel();
      if (!old.temporary) {
        unawaited(save(old, repaint: false));
      } else if (_runs.containsKey(old.id)) {
        _backgroundTemporary.add(old);
      } else {
        unawaited(_cleanTemporary(old));
      }
    }
    effort = null;
    search = null;
  }

  Iterable<Json> _files(Thread t) sync* {
    yield* t.draftAttachments;
    if (t.listing?['files'] case final List ids) {
      for (final id in ids) {
        yield {'id': id};
      }
      return;
    }
    for (final turn in t.turns) {
      yield* turn.attachments;
      for (final version in turn.versions) {
        yield* version.images;
      }
    }
  }

  Iterable<Json> get _retained => visibleThreads.expand(_files);

  Future<void> _cleanTemporary(Thread t) async {
    if (vault case final FileVault disk) {
      try {
        await deleteAttachments(
          _files(t).toList(),
          retained: _retained.toList(),
          store: AttachmentStore(disk.root),
        );
      } catch (_) {
        refresh('部分临时附件未能清理');
      }
    }
  }

  Thread _ensure() {
    final t = current ??= Thread(gateway.url)..assistantId = assistant.id;
    if (!t.temporary && !all.contains(t)) all.insert(0, t);
    return t;
  }

  void updateDraft(String text) {
    if (text.isEmpty && current == null) return;
    final count = all.length;
    final thread = _ensure();
    final badgeChanged =
        thread.draftAttachments.isEmpty && thread.draft.isEmpty != text.isEmpty;
    thread.draft = text;
    if (thread.turns.isEmpty &&
        text.isEmpty &&
        thread.draftAttachments.isEmpty) {
      all.remove(thread);
    }
    if (state.thread != thread || all.length != count) {
      refresh();
    } else if (badgeChanged || thread.turns.isEmpty) {
      // Only the selected row needs the new badge or draft-derived title.
      _draftRevision.value++;
    }
    _draft?.cancel();
    if (!thread.temporary) {
      _draft = Timer(
        const Duration(milliseconds: 500),
        () => save(thread, repaint: false),
      );
    }
  }

  void updateAttachments(List<Json> items) {
    _ensure().draftAttachments = List.of(items);
    updateDraft(current!.draft);
    flush();
    refresh();
  }

  void rememberPosition(Thread t, ReadingAnchor? a) {
    if (current != t) return;
    t.anchor = a;
    if (t.temporary) return;
    _anchor?.cancel();
    _anchor = Timer(
      const Duration(milliseconds: 700),
      () => save(t, repaint: false),
    );
  }

  void flush() {
    _draft?.cancel();
    _anchor?.cancel();
    final t = current;
    if (t != null && !t.temporary) unawaited(save(t, repaint: false));
    for (final run in _runs.values) {
      if (run.thread != t &&
          !run.thread.temporary &&
          all.contains(run.thread)) {
        unawaited(save(run.thread, repaint: false));
      }
    }
  }

  Future<bool> save(Thread t, {bool repaint = true}) async {
    if (repaint) refresh();
    if (t.temporary || _deleting.contains(t)) return true;
    try {
      await store.save(all, changed: all.contains(t) ? t : null);
      return true;
    } catch (_) {
      refresh('未能写入本地历史，请检查设备存储');
      return false;
    }
  }

  Future<bool> remove(List<Thread> items) async {
    final before = List.of(all);
    final removed = before.where(items.contains).toSet();
    if (removed.isEmpty) return true;
    _deleting.addAll(removed);
    for (final t in removed) {
      _runs[t.id]?.stop();
    }
    final selected = current;
    if (removed.contains(selected)) newChat();
    final selection = _submission;
    all.removeWhere(removed.contains);
    try {
      await store.save(all);
    } catch (_) {
      _merge(
        before.where((t) => removed.contains(t) || all.contains(t)).toList(),
      );
      _deleting.removeAll(removed);
      if (selected != null &&
          current == null &&
          removed.contains(selected) &&
          selection == _submission) {
        open(selected);
      }
      await _repairMembership();
      return false;
    } finally {
      _deleting.removeAll(removed);
      refresh();
    }
    for (final thread in removed) {
      try {
        await ledger.clearSession(thread.id, () async {
          await TraceStore.from(vault)?.clear(thread.id);
        });
      } catch (_) {
        refresh('对话已删除，调试记录未清理完，请检查设备存储');
      }
    }
    return true;
  }

  void _merge(List<Thread> before) {
    final keep = [...all.where((v) => !before.contains(v)), ...before];
    all
      ..clear()
      ..addAll(keep);
  }

  // Supersede snapshots queued by other tasks while the failed write awaited I/O.
  Future<void> _repairMembership() async {
    try {
      await store.save(all);
    } catch (_) {
      refresh('未能写入本地历史，请检查设备存储');
    }
  }

  Future<bool> restore(List<Thread> before) async {
    final restored = before.where((t) => !all.contains(t)).toSet();
    _merge(before);
    try {
      await store.save(all);
    } catch (_) {
      all.removeWhere(restored.contains);
      await _repairMembership();
      return false;
    }
    refresh();
    return true;
  }

  void fork(int index) {
    final original = current;
    if (busy || original == null) return;
    final child = original.branchFrom(index);
    _activate(child);
    if (!child.temporary) all.insert(0, child);
    unawaited(save(child));
    refresh();
  }

  void stop() {
    speech.stop();
    _runs[current?.id]?.stop();
  }

  Future<void> undoContinuation(Turn turn) async {
    final thread = current;
    if (!alive ||
        busy ||
        thread == null ||
        thread.turns.lastOrNull != turn ||
        !turn.canUndoContinuation) {
      return;
    }
    speech.stop();
    turn.undoContinuation();
    await save(thread);
  }

  Future<void> submit({
    required String text,
    required McpConsent approve,
    ScriptConsent? approveScript,
    required Future<bool> Function(String) confirmTransfer,
    required void Function() onSubmitted,
    bool retry = false,
    bool more = false,
  }) async {
    if (busy || !alive || _phase != ChatPhase.ready) return;
    if (more && !retry) return;
    if (retry && (current == null || current!.turns.isEmpty)) return;
    if (!retry &&
        text.trim().isEmpty &&
        (current?.draftAttachments.isEmpty ?? true)) {
      return;
    }
    final t = _ensure();
    final original = retry ? t.turns.last : null;
    final question = original?.question ?? text.trim();
    final files = List<Json>.of(original?.attachments ?? t.draftAttachments);
    if (question.isEmpty && files.isEmpty) return;
    final profile = assistant;
    if (!assistants.loaded) {
      refresh('助手配置未能载入，请先检查配置');
      return;
    }
    if (profile.unavailable(book)) {
      refresh('助手的默认模型已失效，请在助手页重新选择');
      return;
    }
    var g = gateway;
    final previous = original?.current;
    if (more) {
      if (!original!.canContinue) return;
      if (previous!.usedKey == true && g.key.trim().isEmpty) {
        refresh('请先恢复原供应商的密钥再继续生成');
        return;
      }
      if (previous.model != g.model ||
          previous.endpoint != g.url ||
          (previous.providerId != null
              ? previous.providerId != g.id
              : previous.provider != g.name) ||
          previous.protocol != null && previous.protocol != g.protocol) {
        refresh('请切回原供应商、接口和模型后继续生成，或选择重新生成');
        return;
      }
      // This is a new text-only request. Never replay calls or authorize
      // new local or hosted tools (including the persistent clock).
      g = Gateway.from({
        ...g.withTools(const []).toJson(),
        if (g.persistent) 'levels': {...g.levels, g.model: const <String>[]},
      });
    }
    final why = attachmentProblem(files, g);
    if (why != null) {
      refresh(why);
      return;
    }
    if (!g.ready) {
      refresh('请先配置当前供应商');
      return;
    }
    final submission = ++_submission;
    final needs =
        t.requiresConfirmation(g.url) ||
        more &&
            (previous!.providerId == null ||
                previous.protocol == null ||
                previous.usedKey == null);
    final bookAtPrompt = book;
    if (needs &&
        (!await confirmTransfer(g.url) ||
            !alive ||
            submission != _submission ||
            t != current ||
            busy ||
            book != bookAtPrompt ||
            assistant != profile ||
            more && (original!.current != previous || !original.canContinue))) {
      return;
    }
    ledger.trackHistory(t);
    final agent = ref.read(createAgentProvider)(ledger);
    agent.trace = TraceStore.from(vault)?.forThread(t);
    final run = _ChatRun(t, agent);
    bool accepting() =>
        alive && !agent.stopped && !run.finished && _runs[t.id] == run;
    Future<bool> consent(Future<bool> Function() ask) async {
      if (!accepting() || run.approval != null) return false;
      final approval = run.approval = _Approval(ask);
      refresh();
      _resumeApproval();
      try {
        final allowed = await approval.result.future;
        return accepting() && current == t && allowed;
      } finally {
        run.approval = null;
        if (accepting()) refresh();
      }
    }

    // Resolve the exact extensions before selecting history. A continuation
    // reuses the role only, without access to this or any previous tool set.
    final session = McpService.instance.forChat(
      serverIds: g.uses('function') ? profile.mcpServerIds : const [],
      toolIds: g.uses('function') ? profile.mcpToolIds : const [],
      onApproval: (request) => consent(() => approve(request)),
    );
    final mcpTools = session.mcpTools;
    final selected = more
        ? const <LumaSkill>[]
        : skills.match(question, skillIds: profile.skillIds);
    if (!more &&
        selected.isEmpty &&
        mcpTools.isEmpty &&
        files.isEmpty &&
        profile.prompt == defaultPrompt) {
      g = toolsForQuestion(g, question);
    }
    if (approveScript != null &&
        g.uses('skill_python') &&
        selected.any((skill) => skill.scripts.isNotEmpty)) {
      agent.skillPython = SkillPython(
        skills,
        selected,
        (title, body) => consent(() => approveScript(title, body)),
        Uri.parse(g.url).host,
        () => !accepting(),
      );
    }
    if (!more && g.uses('ask_user')) {
      agent.askUser = (questions) async {
        if (!accepting()) throw const Problem('提问已结束');
        final prompt = run.prompt = UserPrompt(
          questions,
          Uri.parse(g.url).host,
        );
        refresh();
        try {
          return await prompt.response;
        } finally {
          run.prompt = null;
          if (accepting()) refresh();
        }
      };
    }
    final functions = ToolExecutor.preview(
      g,
      python: agent.skillPython,
      canAsk: agent.askUser != null,
      mcpTools: mcpTools,
      callMcp: session.callMcp,
    );
    if (functions.isNotEmpty) {
      agent.instructionsWithoutFunctions = () => profile.instructions(
        g.withTools([if (g.uses('web_search')) 'web_search']),
        question: question,
        skillPrompt: skillInstructions(selected, question),
      );
    }
    g = g.withPrompt(
      profile.instructions(
        g,
        question: question,
        hasFunctions: functions.isNotEmpty,
        skillPrompt: skillInstructions(
          selected,
          question,
          python: functions.any((fn) => fn['name'] == 'skill_python'),
        ),
      ),
    );
    final partial = more ? original?.answer : null;
    final plan = planRequest(
      t,
      question,
      files,
      g,
      retry: retry,
      partial: partial,
      functions: functions,
    );
    if (needs) t.confirmEndpoint(g.url);
    final turn =
        original ??
        Turn(
          question,
          g.model,
          provider: g.name,
          providerId: g.id,
          protocol: g.protocol,
          usedKey: g.key.isNotEmpty,
          endpoint: g.url,
          attachments: files,
          status: AnswerStatus.streaming,
        );
    if (more) {
      turn.beginContinuation();
    } else if (retry) {
      turn.regenerate(
        g.model,
        endpoint: g.url,
        provider: g.name,
        providerId: g.id,
        protocol: g.protocol,
        usedKey: g.key.isNotEmpty,
      );
    } else {
      t.turns.add(turn);
      t.draft = '';
      t.draftAttachments = [];
    }
    t.time = DateTime.now();
    if (!more) t.anchor = null;
    t.archived = false;
    if (!t.temporary) {
      all.remove(t);
      all.insert(0, t);
    }
    _runs[t.id] = run;
    // Keep the original profile and grants bound to this run, even while a
    // different conversation is visible. Revocation also cancels pending
    // approvals and any unreturned results from the same batch.
    void checkGrants() {
      if (!accepting()) return;
      final active = assistants.byId(profile.id);
      if (!session.stillAuthorized(active.mcpServerIds, active.mcpToolIds) ||
          selected.any(
            (skill) =>
                !skills.items.contains(skill) ||
                !(active.skillIds?.contains(skill.id) ?? true),
          )) {
        session.stop(notify: false);
        run.stop();
      }
    }

    if (selected.isNotEmpty || mcpTools.isNotEmpty) {
      assistants.addListener(checkGrants);
    }
    if (selected.isNotEmpty) skills.addListener(checkGrants);
    if (mcpTools.isNotEmpty) McpService.instance.addListener(checkGrants);
    final version = turn.current;
    if (current == t) speech.begin(version);
    if (plan.compacted != null) version.compacted = plan.compacted;
    _draft?.cancel();
    var error = '';
    try {
      refresh(plan.warning);
      onSubmitted();
      await save(t, repaint: false);
      if (agent.stopped || !alive) return;
      final wire = await hydrateAttachmentMessages(
        plan.messages,
        gateway: g,
        cancelled: () => agent.stopped,
        store: vault is FileVault
            ? AttachmentStore((vault as FileVault).root)
            : null,
      );
      if (!alive || agent.stopped) return;
      void changed() {
        if (current == t) {
          run.repaint ??= Timer(const Duration(milliseconds: 45), () {
            run.repaint = null;
            // Content deltas never change membership, order or approval state.
            if (current == t && accepting()) state = _view();
          });
        }
        if (!t.temporary) {
          run.partial ??= Timer(const Duration(seconds: 3), () {
            run.partial = null;
            if (accepting()) unawaited(save(t, repaint: false));
          });
        }
      }

      agent.onConnection = (message) {
        if (!accepting()) return;
        run.hideConnection?.cancel();
        run.connection.value = message;
        if (message == '已重新连接') {
          run.hideConnection = Timer(
            const Duration(seconds: 2),
            () => run.connection.value = null,
          );
        }
      };
      agent.onReasoningSummary = (requestId, text) {
        if (!accepting()) return;
        version.reasoningSummaries[requestId] = text;
        changed();
      };

      await agent.run(
        g,
        wire,
        (delta) {
          if (!accepting()) return;
          version.appendText(delta);
          if (current == t) speech.append(version, delta);
          changed();
        },
        (note) {
          if (more || !accepting()) return;
          version.note = [
            if (version.note.isNotEmpty) version.note,
            note,
          ].join('\n');
          changed();
        },
        sessionId: t.id,
        turnId: turn.id,
        attemptId: version.id,
        callMcp: session.callMcp,
        mcpTools: mcpTools,
        cancelMcp: session.stop,
        onImages: (values) async {
          if (!accepting()) return;
          if (more) throw const Problem('续写仅支持文字');
          final files = vault is FileVault
              ? AttachmentStore((vault as FileVault).root)
              : await AttachmentStore.open();
          final saved = await files.importFiles(
            generatedImages(values),
            existing: version.images,
            cancelled: () => !accepting(),
          );
          if (!accepting()) return;
          version.images.addAll(saved);
          changed();
        },
        onActivity: (a) {
          if (more || !accepting()) return;
          final i = version.tools.indexWhere((item) => item['id'] == a['id']);
          if (i < 0) {
            version.tools.add({...a, 'offset': version.answer.length});
          } else {
            version.tools[i] = {...a, 'offset': version.tools[i]['offset']};
          }
          changed();
        },
      );
      if (!more && accepting()) version.initialClock = agent.initialClock;
    } catch (e) {
      error = switch (e) {
        AttachmentException() => e.message,
        BudgetExceeded() => e.message,
        _ => describe(e),
      };
    } finally {
      assistants.removeListener(checkGrants);
      skills.removeListener(checkGrants);
      McpService.instance.removeListener(checkGrants);
      session.stop();
      run.finish();
      speech.finish(version, stopped: agent.stopped || error.isNotEmpty);
      turn.finish(error: error, stopped: agent.stopped);
      if (all.contains(t)) await save(t, repaint: false);
      _runs.remove(t.id);
      refresh(agent.unsaved ? '用量未能写入本地' : null);
    }
  }
}
