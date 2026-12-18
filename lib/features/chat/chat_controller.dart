import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../agent.dart';
import '../../data.dart';
import '../../file_vault.dart';
import '../../meter.dart';
import '../../pricing.dart';
import '../../infrastructure/storage/conversation_store.dart';
import '../../services/attachments/attachments.dart';
import '../../services/mcp/mcp_service.dart';
import '../../services/skills/skill_store.dart';
import '../assistants/assistant_store.dart';
import 'request_plan.dart';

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

class ChatState {
  final ChatPhase phase;
  final Book book;
  final Thread? thread;
  final bool busy;
  final String? notice;
  final String? effort;
  final bool compress;
  final bool? search;
  const ChatState(
    this.phase,
    this.book,
    this.thread,
    this.busy,
    this.effort,
    this.search,
    this.compress, {
    this.notice,
  });
}

class ChatController extends Notifier<ChatState> {
  late final Vault vault;
  late final ConversationStore store;
  late final Ledger ledger;
  late final AssistantStore assistants;
  late final SkillStore skills;
  final all = <Thread>[];
  Book book = Book.read(null);
  Thread? current;
  String? effort;
  bool? search;
  bool compress = false;
  Agent? _run;
  bool get busy => _run != null;
  ChatPhase _phase = ChatPhase.loading;
  Timer? _repaint, _draft, _anchor, _partial;
  bool _configDamaged = false;
  bool get damagedConfig => _configDamaged;
  bool get alive => ref.mounted;
  AssistantProfile get assistant => assistants.byId(current?.assistantId);
  Gateway get gateway {
    var g = assistant.apply(book.active);
    if (effort != null) g = g.tune(effort!);
    if (search != null) {
      final active = g.enabledTools.toSet();
      if (search!) {
        active.add('web_search');
      } else {
        active.remove('web_search');
      }
      g = g.withTools(active.toList());
    }
    return g;
  }

  @override
  ChatState build() {
    vault = ref.watch(vaultProvider);
    ledger = ref.watch(ledgerProvider);
    store = ConversationStore(vault);
    assistants = AssistantStore(vault);
    skills = SkillStore(vault);
    ref.onDispose(() {
      _draft?.cancel();
      _anchor?.cancel();
      _repaint?.cancel();
      _partial?.cancel();
      _run?.stop();
      assistants.dispose();
      skills.dispose();
    });
    Future.microtask(load);
    return _view();
  }

  ChatState _view([String? notice]) => ChatState(
    _phase,
    book,
    current,
    busy,
    effort,
    search,
    compress,
    notice: notice,
  );
  void refresh([String? notice]) {
    if (alive) state = _view(notice);
  }

  void _changed() => _repaint ??= Timer(const Duration(milliseconds: 45), () {
    _repaint = null;
    refresh();
  });
  Future<void> load() async {
    if (!alive) return;
    _phase = ChatPhase.loading;
    refresh();
    final warnings = <String>[];
    try {
      try {
        book = Book.read(await vault.read('gateway'));
        _configDamaged = false;
        if (book.active.model != book.active.defaultId) {
          book = book.put(
            book.index,
            book.active.choose(book.active.defaultId),
          );
        }
      } catch (_) {
        _configDamaged = true;
        warnings.add('配置无法读取，请到设置导入有效配置');
      }
      if (!alive) return;
      await Prices.instance.load(vault.read);
      if (!alive) return;
      unawaited(ledger.load());
      try {
        await assistants.load();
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
      try {
        compress = await vault.read('summarize') == true;
      } catch (_) {
        compress = false;
      }
      final threads = await store.load();
      if (!alive) return;
      all
        ..clear()
        ..addAll(threads);
      if (store.damagedCount != 0) {
        warnings.add('有 ${store.damagedCount} 条会话无法读取，已保留原文件');
      }
      if (store.indexRecovered) warnings.add('已从会话文件重建列表');
      if (vault case final FileVault disk
          when store.damagedCount == 0 && !store.indexRecovered) {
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

  void _defaults(AssistantProfile p) {
    final next = p.defaults(book);
    final selected = book.items[next.index].choose(next.active.model);
    book = book.put(next.index, selected);
    effort = p.effort.isEmpty ? null : next.active.effort;
    search = null;
  }

  void setEffort(String value) {
    effort = value;
    refresh();
  }

  void toggleSearch() {
    search = !gateway.uses('web_search');
    refresh();
  }

  Future<void> toggleSummary() async {
    try {
      await vault.save('summarize', !compress);
      compress = !compress;
      refresh();
    } catch (_) {
      refresh('无法保存上下文设置');
    }
  }

  Future<void> applyBook(
    Book next, {
    bool keepEffort = false,
    bool preserveThread = false,
  }) async {
    try {
      await vault.save('gateway', next.toJson());
      if (!alive) return;
      _configDamaged = false;
      if (!preserveThread && next.active.url != book.active.url) {
        _activate(null);
      }
      if (!keepEffort) {
        effort = null;
        search = null;
      }
      book = next;
      refresh();
    } catch (_) {
      refresh('供应商配置保存失败');
    }
  }

  Future<void> favorite(int i, String id) async {
    final copy = [...book.items];
    copy[i] = copy[i].toggleFavorite(id);
    final next = Book(copy, book.index);
    await vault.save('gateway', next.toJson());
    book = next;
    refresh();
  }

  Future<void> switchAssistant(AssistantProfile p) async {
    if (busy) return;
    try {
      await assistants.select(p.id);
      if (!alive) return;
      _defaults(p);
      final t = current;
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
    if (busy) return;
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
    if (busy) return;
    _activate(value);
    if (value.assistantId != null) _defaults(assistant);
    refresh();
  }

  void _activate(Thread? value) {
    final old = current;
    if (old != null && !identical(old, value)) {
      flush();
      if (old.temporary && value?.temporary != true) {
        unawaited(_cleanTemporary(old));
      }
    }
    current = value;
    effort = null;
    search = null;
  }

  Iterable<Json> _files(Thread t) sync* {
    yield* t.draftAttachments;
    for (final turn in t.turns) {
      yield* turn.attachments;
    }
  }

  Iterable<Json> get _retained => all.expand(_files);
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
    final thread = _ensure();
    thread.draft = text;
    if (thread.turns.isEmpty &&
        text.isEmpty &&
        thread.draftAttachments.isEmpty) {
      all.remove(thread);
    }
    if (state.thread != thread) refresh();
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
    if (current != t || t.temporary) return;
    t.anchor = a;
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
  }

  Future<bool> save(Thread t, {bool repaint = true}) async {
    if (repaint) refresh();
    if (t.temporary) return true;
    try {
      await store.save(all, changed: all.contains(t) ? t : null);
      return true;
    } catch (_) {
      refresh('未能写入本地历史，请检查设备存储');
      return false;
    }
  }

  Future<bool> remove(List<Thread> items) async {
    if (busy) return false;
    final before = List.of(all);
    _draft?.cancel();
    _anchor?.cancel();
    all.removeWhere(items.contains);
    try {
      await store.save(all);
    } catch (_) {
      all
        ..clear()
        ..addAll(before);
      return false;
    }
    if (items.contains(current)) {
      _draft?.cancel();
      _anchor?.cancel();
      current = null;
    }
    refresh();
    return true;
  }

  Future<bool> restore(List<Thread> before) async {
    final keep = [...all.where((v) => !before.contains(v)), ...before];
    try {
      await store.save(keep);
    } catch (_) {
      return false;
    }
    all
      ..clear()
      ..addAll(keep);
    refresh();
    return true;
  }

  void fork(int index, {required bool edit}) {
    final original = current;
    if (busy || original == null) return;
    final child = original.branchFrom(index, includeAnswer: !edit);
    _activate(child);
    if (!child.temporary) all.insert(0, child);
    unawaited(save(child));
    refresh();
  }

  void stop() => _run?.stop();

  Future<void> submit({
    required String text,
    required McpConsent approve,
    required Future<bool> Function(String) confirmTransfer,
    required void Function() onSubmitted,
    bool retry = false,
    bool more = false,
    Gateway? override,
  }) async {
    if (busy || !alive) return;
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
    var g = override == null ? gateway : profile.apply(override);
    final why = attachmentProblem(files, g);
    if (why != null) {
      refresh(why);
      return;
    }
    if (!g.ready) {
      refresh('请先配置当前供应商');
      return;
    }
    final needs = t.requiresConfirmation(g.url);
    if (needs &&
        (!await confirmTransfer(g.url) || !alive || t != current || busy)) {
      return;
    }
    final extra = skills.promptFor(question, skillIds: profile.skillIds);
    if (extra.isNotEmpty) g = g.withPrompt('${g.instructions}\n\n$extra');
    final partial = more ? original?.answer : null;
    final plan = planRequest(
      t,
      question,
      files,
      g,
      retry: retry,
      partial: partial,
      compress: compress,
    );
    if (plan.error != null) {
      refresh(plan.error);
      return;
    }
    if (needs) t.confirmEndpoint(g.url);
    final turn =
        original ??
        Turn(
          question,
          g.model,
          provider: g.name,
          endpoint: g.url,
          attachments: files,
          status: AnswerStatus.streaming,
        );
    if (retry) {
      turn.regenerate(g.model, endpoint: g.url, provider: g.name);
      if (partial != null) turn.answer = partial;
    } else {
      t.turns.add(turn);
      t.draft = '';
      t.draftAttachments = [];
    }
    t.time = DateTime.now();
    t.anchor = null;
    t.archived = false;
    if (!t.temporary) {
      all.remove(t);
      all.insert(0, t);
    }
    final agent = _run = ref.read(createAgentProvider)(ledger);
    _draft?.cancel();
    refresh(plan.warning);
    onSubmitted();
    final session = McpService.instance.forChat(
      serverIds: profile.mcpServerIds,
      toolIds: profile.mcpToolIds,
      onApproval: approve,
    );
    var error = '';
    try {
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
        _changed();
        if (!t.temporary) {
          _partial ??= Timer(const Duration(seconds: 3), () {
            _partial = null;
            unawaited(save(t, repaint: false));
          });
        }
      }

      await agent.run(
        g,
        wire,
        (delta) {
          turn.answer += delta;
          changed();
        },
        (note) {
          turn.note = [if (turn.note.isNotEmpty) turn.note, note].join('\n');
          changed();
        },
        sessionId: t.id,
        turnId: turn.id,
        attemptId: turn.current.id,
        callMcp: session.callMcp,
        mcpTools: session.mcpTools,
        cancelMcp: session.stop,
        onActivity: (a) {
          final i = turn.tools.indexWhere((item) => item['id'] == a['id']);
          if (i < 0) {
            turn.tools.add(a);
          } else {
            turn.tools[i] = a;
          }
          changed();
        },
      );
    } catch (e) {
      error = switch (e) {
        AttachmentException() => e.message,
        BudgetExceeded() => e.message,
        _ => describe(e),
      };
    } finally {
      session.stop();
      _partial?.cancel();
      _partial = null;
      _repaint?.cancel();
      _repaint = null;
      turn.finish(error: error, stopped: agent.stopped);
      await save(t, repaint: false);
      _run = null;
      refresh(agent.unsaved ? '用量未能写入本地' : null);
    }
  }
}
