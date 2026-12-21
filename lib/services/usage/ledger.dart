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
    // Rows disappear optimistically. Only a committed clear resets spending.
    while (_clearing != null) {
      await _clearing;
    }
    if (loadFailed) {
      throw const BudgetExceeded('无法核对历史用量，请到用量统计中重试加载。');
    }
    _budget.check(
      gateway,
      rows,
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
      if (row.turnId case final id?) (_turns[id] ??= []).add(row);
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
        } else if (seen.add(row.id)) {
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

  Future<int> fillMissing(Book book) {
    final reading = _loading;
    if (reading != null) return reading.then((_) => fillMissing(book));
    final changed = rows
        .where((r) => r.estimate(book: book, historical: true))
        .toList();
    if (changed.isEmpty) return Future.value(0);
    final saved = _enqueue(() async {
      var failed = 0;
      for (final row in changed) {
        try {
          await vault.putRow(row.data);
        } catch (_) {
          failed++;
        }
      }
      return failed;
    });
    _changed();
    return saved;
  }

  Future<void> add(RecordRow row) {
    rows.removeWhere((old) => old.data['id'] == row.id);
    rows.insert(0, row);
    final saved = _enqueue(() => vault.putRow(row.data));
    _changed();
    return saved;
  }

  // Only the pre-dispatch reservation can be withdrawn. A request that
  // reached the transport, even with no usage, must remain in the budget.
  Future<void> discardUnsent(String id) async {
    while (_clearing != null) {
      await _clearing;
    }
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
    final after = <RecordRow>[];
    rows = after;
    final saved = _enqueue(() async {
      try {
        await vault.clearRows();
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
        if (_generation == generation) _clearing = null;
        _changed();
      }
    });
    _clearing = _pending;
    _changed();
    return saved;
  }
}
