import 'package:flutter/foundation.dart';

import '../../data.dart';
import '../../domain/usage/budget.dart';
import '../../domain/usage/record.dart';

/// Writes execute in issue order. History is loaded independently so opening
/// the app never delays the first request on an unrestricted account.
class Ledger extends ChangeNotifier {
  final Vault vault;
  Ledger(this.vault);
  List<RecordRow> rows = [];
  int damagedRows = 0;
  bool loadFailed = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void>? _loading;
  final _withdrawnDuringRead = <String>{};
  final _forgottenDuringRead = <String>{};
  final _clearingSessions = <String, Future<void>>{};
  final _retiring = <String>{};
  final _revoked = <String, ({String? session, String? turn})>{};

  final _threads = <String, WeakReference<Thread>>{};
  Map<String, Gateway>? _providers;
  final _pricing = <(String, String), UsagePricing>{};

  /// Refresh every view of the same supplier/model without touching storage.
  void setBook(Book book) {
    _providers = {for (final gateway in book.items) gateway.id: gateway};
    _pricing.clear();
    for (final row in rows) {
      _price(row);
    }
    _changed();
  }

  void _price(RecordRow row) {
    final providers = _providers;
    if (providers == null) return;
    final gateway = providers[row.data['providerId']];
    row.pricing = gateway == null
        ? const UsagePricing()
        : _pricing.putIfAbsent((
            gateway.id,
            row.model,
          ), () => UsagePricing.forGateway(gateway, row.model));
  }

  /// Chat history keeps request links only. Token counts and amounts never
  /// live in the conversation. A fork keeps its parent's links as context.
  void trackHistory(Thread thread) {
    _threads[thread.id] = WeakReference(thread);
  }

  void _link(RecordRow row) {
    if (row.isAsk || row.data['test'] == true || row.state == '进行中') return;
    final thread = _threads[row.sessionId]?.target;
    if (thread == null) return;
    final index = thread.indexOfTurn(row.turnId);
    if (index < 0) return;
    final turn = thread.turns[index];
    final version = turn.versions
        .where((v) => v.id == row.attemptId)
        .firstOrNull;
    if (version == null || version.usage.any((v) => v['id'] == row.id)) return;
    // A continuation reuses the old answer version. If an earlier answer
    // predates the log, a new request ID cannot account for its missing usage.
    if (turn.continuing && version.usage.isEmpty) {
      version.usage.add({'sessionId': thread.id, 'missing': true});
    }
    version.usage.add({'sessionId': thread.id, 'id': row.id});
  }

  bool _missingHistory(String? sessionId, String? turnId) {
    if (_revoked.values.any(
      (scope) =>
          scope.session == sessionId &&
          (_budget.session != null || scope.turn == turnId),
    )) {
      return true;
    }
    final thread = _threads[sessionId]?.target;
    if (thread == null) return false;
    final known = {for (final row in forSession(thread.id)) row.id};
    for (final turn in thread.turns) {
      if (_budget.session == null && turn.id != turnId) continue;
      for (final version in turn.versions) {
        if (version.usage.isEmpty) {
          // An unsent failure, including a previous budget refusal, has no
          // observed response. Never infer a free request from a saved reply.
          if (version.answer.isNotEmpty ||
              version.tools.isNotEmpty ||
              version.images.isNotEmpty ||
              version.reasoningSummaries.isNotEmpty ||
              version.status == AnswerStatus.interrupted) {
            return true;
          }
          continue;
        }
        for (final link in version.usage) {
          if (link['sessionId'] == null ||
              link['sessionId'] == thread.id && !known.contains(link['id'])) {
            return true;
          }
        }
      }
    }
    return false;
  }

  void _revokePending(Iterable<RecordRow> removed) {
    for (final row in removed) {
      if (row.state == '进行中') {
        _revoked[row.id] = (session: row.sessionId, turn: row.turnId);
      }
    }
  }

  void forgetSession(String sessionId) {
    if (_loading != null) _forgottenDuringRead.add(sessionId);
    _revokePending(rows.where((row) => row.sessionId == sessionId));
    rows.removeWhere((row) => row.sessionId == sessionId);
    _changed();
  }

  /// The store and ledger must agree on the deletion boundary. A terminal
  /// event racing the clear only proceeds if the clear failed.
  Future<void> clearSession(String sessionId, Future<void> Function() remove) {
    late final Future<void> barrier;
    final saved = _enqueue(() async {
      try {
        await remove();
        forgetSession(sessionId);
      } catch (_) {
        loadFailed = true;
        _changed();
        rethrow;
      } finally {
        if (identical(_clearingSessions[sessionId], barrier)) {
          _clearingSessions.remove(sessionId);
        }
      }
    });
    _clearingSessions[sessionId] = barrier = _pending;
    return saved;
  }

  Future<void>? _clearing;
  Future<void> _pending = Future.value();

  CostBudget _budget = const CostBudget();
  CostBudget get budget => _budget;
  bool budgetFailed = false;
  late final Future<void> budgetReady = _readBudget();

  Future<void> _readBudget() async {
    try {
      _budget = CostBudget.read(await vault.read('budget'));
    } catch (_) {
      budgetFailed = true;
    }
  }

  Future<void> saveBudget(CostBudget next) async {
    await budgetReady;
    final data = next.toJson();
    CostBudget.read(data);
    await vault.save('budget', data);
    _budget = next;
    budgetFailed = false;
    _changed();
  }

  Future<void> checkBudget(
    Gateway gateway, {
    String? sessionId,
    String? turnId,
    bool test = false,
    List<Json>? messages,
    bool externalTool = false,
  }) async {
    await budgetReady;
    if (budgetFailed) {
      throw const BudgetExceeded('无法读取费用预算，请重新设置并保存后再试。');
    }
    if (!_budget.enabled) return;
    if (!_loaded || loading) await load();
    // A failed clear restores its rows. A successful clear leaves the
    // conversation's request links unresolved until a new session starts.
    while (_clearing != null || _clearingSessions[sessionId] != null) {
      await (_clearing ?? _clearingSessions[sessionId]);
    }
    if (loadFailed) {
      throw const BudgetExceeded('无法核对历史用量，请到用量统计中重试加载。');
    }
    if (!test && damagedRows > 0) {
      throw const BudgetExceeded('用量日志损坏，无法核对已用预算。请检查用量统计或调整费用预算。');
    }
    if (!test && _missingHistory(sessionId, turnId)) {
      throw const BudgetExceeded('历史用量缺失，无法核对已用预算。请新建会话或调整费用预算。');
    }
    final active = _providers?[gateway.id];
    _budget.check(
      gateway,
      sessionId == null ? rows : forSession(sessionId),
      pricing: active == null
          ? null
          : UsagePricing.forGateway(active, gateway.model),
      sessionId: sessionId,
      turnId: turnId,
      test: test,
      messages: messages,
      externalTool: externalTool,
    );
  }

  bool _loaded = false;
  // Build once per ledger change, not once per visible reply on every delta.
  final _turns = <String, List<RecordRow>>{};
  final _sessions = <String, List<RecordRow>>{};
  bool _indexed = false;

  void _index() {
    if (_indexed) return;
    _turns.clear();
    _sessions.clear();
    for (final row in rows) {
      if (row.data['test'] == true) continue;
      if (row.turnId case final id? when !row.isAsk) {
        (_turns[id] ??= []).add(row);
      }
      if (row.sessionId case final id?) (_sessions[id] ??= []).add(row);
    }
    _indexed = true;
  }

  List<RecordRow> forReply(
    String turnId, {
    String? sessionId,
    String? attemptId,
  }) {
    _index();
    final records = _turns[turnId] ?? const <RecordRow>[];
    return List.unmodifiable(
      records.where(
        (r) =>
            (sessionId == null || r.sessionId == sessionId) &&
            (attemptId == null || r.attemptId == attemptId),
      ),
    );
  }

  List<RecordRow> forSession(String sessionId) {
    _index();
    return List.unmodifiable(_sessions[sessionId] ?? const <RecordRow>[]);
  }

  bool get loading => _loading != null;
  Future<void> ensureLoaded() async {
    if (!_loaded || loading || loadFailed) await load();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    _indexed = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> load() {
    if (_loading != null) return _loading!;
    final task = Future.wait([budgetReady, _loadRows(_generation)])
        .then<void>((_) {})
        .whenComplete(() {
          _loading = null;
          _withdrawnDuringRead.clear();
          _forgottenDuringRead.clear();
          _loaded = true;
          _changed();
        });
    _loading = task;
    _changed();
    return task;
  }

  Future<void> _loadRows(int generation) async {
    try {
      // Only wait on writes issued before this read, especially a queued clear.
      await _pending;
      if (_generation != generation) return;
      final data = await vault.loadRows();
      if (_generation != generation) return;
      var damaged = vault.damagedRowCount;
      final seen = {..._withdrawnDuringRead, for (final row in rows) row.id};
      final restored = <RecordRow>[];
      for (final item in data) {
        final row = RecordRow.restore(item);
        if (row == null) {
          damaged++;
        } else if (!_forgottenDuringRead.contains(row.sessionId) &&
            seen.add(row.id)) {
          _price(row);
          restored.add(row);
        }
      }
      rows = [...rows, ...restored];
      damagedRows = damaged;
      loadFailed = false;
    } catch (_) {
      if (_generation == generation) loadFailed = true;
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final task = _pending.then((_) => operation());
    // Preserve the error for this caller while keeping the queue usable.
    _pending = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  Future<void> add(RecordRow row) {
    final clearing =
        _clearingSessions[row.sessionId] ??
        (_retiring.contains(row.id) ? _clearing : null);
    if (clearing != null) return clearing.then((_) => add(row));
    if (_revoked.containsKey(row.id)) {
      _link(row);
      return Future.value();
    }
    _price(row);
    _link(row);
    rows.removeWhere((old) => old.data['id'] == row.id);
    rows.insert(0, row);
    final saved = _enqueue(() => vault.putRow(row.data));
    _changed();
    return saved;
  }

  // Only the pre-dispatch reservation can be withdrawn. A request that
  // reached the transport, even with no usage, must remain in the budget.
  Future<void> discardUnsent(String id) async {
    final session = rows.where((r) => r.id == id).firstOrNull?.sessionId;
    while (_clearing != null || _clearingSessions[session] != null) {
      await (_clearing ?? _clearingSessions[session]);
    }
    _revoked.remove(id);
    if (!rows.any((r) => r.id == id && r.state == '进行中')) return;
    if (_loading != null) _withdrawnDuringRead.add(id);
    try {
      await _enqueue(() => vault.deletePendingRow(id));
    } finally {
      rows.removeWhere((r) => r.id == id && r.state == '进行中');
      _changed();
    }
  }

  Future<void> clear() {
    final generation = ++_generation;
    final before = rows;
    final pending = before.where((row) => row.state == '进行中').toList();
    _retiring.addAll(pending.map((row) => row.id));
    final after = <RecordRow>[];
    rows = after;
    final saved = _enqueue(() async {
      try {
        await vault.clearRows();
        _revokePending(before);
        damagedRows = 0;
        loadFailed = false;
      } catch (_) {
        // A later clear may already own a new list. Restore to this clear's
        // list, which that later clear will only reuse if it also fails.
        final added = {for (final row in after) row.id};
        after.addAll(before.where((row) => !added.contains(row.id)));
        loadFailed = true;
        rethrow;
      } finally {
        _retiring.removeAll(pending.map((row) => row.id));
        if (_generation == generation) _clearing = null;
        _changed();
      }
    });
    _clearing = _pending;
    _changed();
    return saved;
  }
}
