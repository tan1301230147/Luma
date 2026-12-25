import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/pricing.dart';

class _Vault extends Vault {
  final reading = Completer<List>();
  final writes = <String>[];
  final settings = <String, Object>{};
  @override
  Future<List> loadRows() => reading.future;
  @override
  Future<void> putRow(Json row) async => writes.add(row['id']);
  @override
  Future<void> deletePendingRow(String id) async => writes.remove(id);
  @override
  Future<void> clearRows() async => writes.clear();
  @override
  Future<dynamic> read(String name) async => settings[name];
  @override
  Future<void> save(String name, Object data) async => settings[name] = data;
}

class _HeldWrite extends _Vault {
  final release = Completer<void>();
  @override
  Future<void> putRow(Json row) => release.future;
}

class _LiveVault extends _Vault {
  @override
  Future<List> loadRows() async => [for (final id in writes) _row(id)];
}

class _FailFirstClear extends _Vault {
  final release = Completer<void>();
  int clears = 0;

  @override
  Future<void> clearRows() async {
    if (++clears == 1) {
      await release.future;
      throw StateError('clear failed');
    }
    await super.clearRows();
  }
}

class _FailOneWrite extends _Vault {
  @override
  Future<void> putRow(Json row) async {
    if (row['id'] == '1') throw StateError('write failed');
    await super.putRow(row);
  }
}

Json _row(String id) => {
  'id': id,
  'time': 1700000000000,
  'provider': 'OpenAI',
  'name': 'Sample',
  'model': defaultModel,
  'state': '进行中',
};

void main() {
  test('An overlapping load cannot restore a withdrawn reservation', () async {
    final vault = _Vault();
    final ledger = Ledger(vault);
    await ledger.add(RecordRow(_row('3')));
    final loading = ledger.load();
    await Future<void>.delayed(Duration.zero);
    await ledger.discardUnsent('3');
    vault.reading.complete([_row('3'), _row('2')]);
    await loading;
    expect(ledger.rows.map((row) => row.id), ['2']);
  });

  test('Withdrawing an unsent row only removes the pending file', () async {
    final dir = await Directory.systemTemp.createTemp('luma-unsent-');
    addTearDown(() => dir.delete(recursive: true));
    final vault = FileVault(dir);
    final ledger = Ledger(vault);
    await ledger.add(RecordRow(_row('3')));
    await ledger.add(RecordRow({..._row('4'), 'state': '已停止'}));
    await ledger.discardUnsent('3');
    await ledger.discardUnsent('4');
    await expectLater(vault.deletePendingRow('4'), throwsFormatException);
    final restored = Ledger(vault);
    await restored.load();
    expect(restored.rows.single.id, '4');
    expect(restored.rows.single.state, '已停止');
  });

  test(
    'Opening history preserves live additions and replaces stale snapshots',
    () async {
      final vault = _Vault();
      final ledger = Ledger(vault);
      final loading = ledger.load();
      await ledger.add(RecordRow({..._row('2'), 'state': '成功'}));
      await ledger.add(RecordRow(_row('3')));
      vault.reading.complete([_row('2'), _row('1')]);
      await loading;
      expect(ledger.rows.map((r) => r.data['id']), ['3', '2', '1']);
      expect(ledger.rows.map((r) => r.state), ['进行中', '成功', '已中断']);
    },
  );

  test(
    'A reload queued during clear cannot reintroduce deleted rows',
    () async {
      final ledger = Ledger(_LiveVault());
      await ledger.add(RecordRow(_row('1')));
      final clear = ledger.clear();
      final reload = ledger.load();
      await Future.wait([clear, reload]);
      expect(ledger.rows, isEmpty);
    },
  );

  test('Bad fields do not discard unrelated requests', () async {
    final vault = _Vault()
      ..reading.complete([
        _row('1'),
        {..._row('2'), 'cost': 'bad'},
        {..._row('3'), 'time': -9223372036854775808},
        {
          ..._row('4'),
          'rates': [1, 2, 'bad'],
        },
        {..._row('5'), 'out': -1},
        _row('6'),
      ]);
    final ledger = Ledger(vault);
    await ledger.load();
    expect(ledger.rows.map((r) => r.data['id']), ['1', '6']);
  });

  test('Clear wins over an older load and preserves later additions', () async {
    final vault = _Vault();
    final ledger = Ledger(vault);
    final loading = ledger.load();
    final clear = ledger.clear();
    final add = ledger.add(RecordRow(_row('2')));
    vault.reading.complete([_row('1')]);
    await Future.wait([loading, clear, add]);
    expect(ledger.rows.single.data['id'], '2');
    expect(vault.writes, ['2']);
  });

  test(
    'Changing the price table reprices history without changing observations',
    () {
      final prices = Prices.instance;
      final initial = prices.values;
      final origin = prices.origin;
      addTearDown(() {
        prices.values = initial;
        prices.origin = origin;
      });
      prices.values = {
        defaultModel: [8, 40, .4, 10],
      };
      prices.origin = 'before';
      final meter = Meter(const Gateway(), false);
      final pending = meter.finish('进行中');
      prices.values = {
        defaultModel: [80, 400, 4, 100],
      };
      prices.origin = 'after';
      meter.raw({'input_tokens': 94, 'output_tokens': 157});
      final row = meter.finish('成功');
      expect(row.data['id'], pending.data['id']);
      expect(row.cost, closeTo(.07032, 1e-10));
      expect(row.data, isNot(contains('rateSource')));
      expect(row.data, isNot(contains('rates')));
      expect(row.data['cost'], isNull);
      expect(row.data['fresh'], isNull);
      prices.values = {};
      expect(row.cost, isNull);
    },
  );

  test('A standalone supplier cost is not lost without token counts', () {
    final meter = Meter(const Gateway(), false)..raw({'cost_usd': 0});
    final row = meter.finish('成功');
    expect(row.cost, 0);
    expect(row.data['billed'], isTrue);
    expect(row.total, isNull);
  });

  const gratis = Gateway(
    rates: {
      defaultModel: [0, 0, 0],
    },
  );
  const unknown = Gateway(model: 'missing-price');
  const paid = Gateway(
    rates: {
      defaultModel: [10, 20, 1],
    },
  );
  final denied = throwsA(isA<BudgetExceeded>());
  test('A damaged history cannot silently open a session budget', () async {
    final vault = _Vault()
      ..reading.complete([
        {'id': 'bad'},
      ]);
    final ledger = Ledger(vault);
    await ledger.saveBudget(const CostBudget(session: 1));
    await expectLater(ledger.checkBudget(gratis, sessionId: 's'), denied);
    await ledger.checkBudget(gratis, test: true);
  });

  test(
    'Budget uses today’s prices, including lost rates, before continuation',
    () async {
      final prices = Prices.instance;
      final initial = prices.values;
      addTearDown(() => prices.values = initial);
      prices.values = {
        defaultModel: [1, 0, 0],
      };
      final ledger = Ledger(_Vault()..reading.complete([]));
      await ledger.saveBudget(const CostBudget(session: 1));
      final meter = Meter(const Gateway(), false, sessionId: 's')
        ..raw({'input_tokens': 100000, 'output_tokens': 0});
      await ledger.add(meter.finish('成功'));
      const next = Gateway(
        model: 'next',
        rates: {
          'next': [0, 0, 0],
        },
      );
      await ledger.checkBudget(next, sessionId: 's');
      prices.values = {
        defaultModel: [10, 0, 0],
      };
      await expectLater(ledger.checkBudget(next, sessionId: 's'), denied);
      prices.values = {};
      await expectLater(ledger.checkBudget(next, sessionId: 's'), denied);
      await ledger.checkBudget(next, sessionId: 'other');
    },
  );
  test(
    'Current supplier prices and payment terms survive restart without rewriting usage',
    () async {
      final dir = await Directory.systemTemp.createTemp('luma-reprice-');
      addTearDown(() => dir.delete(recursive: true));
      final vault = FileVault(dir);
      const first = Gateway(
        id: 'first',
        model: 'model-x',
        rates: {
          'model-x': [8, 40, .4, 10],
        },
        cnyEnabled: true,
        cnyExchangeRate: 7,
        paymentMultiplier: .1,
      );
      const second = Gateway(
        id: 'second',
        model: 'model-x',
        rates: {
          'model-x': [1, 2, .4, 0],
        },
      );
      final ledger = Ledger(vault)..setBook(Book([first, second]));
      final thread = Thread(first.url);
      final turn = Turn('问题', 'model-x')..answer = '正文';
      thread.turns.add(turn);
      ledger.trackHistory(thread);
      for (final service in [first, second]) {
        final meter = Meter(
          service,
          false,
          sessionId: thread.id,
          turnId: turn.id,
          attemptId: turn.current.id,
        )..raw({'input_tokens': 94, 'output_tokens': 157});
        await ledger.add(meter.finish('成功'));
      }
      expect(Totals(ledger.rows).amount, closeTo(.00744, 1e-12));
      expect(ledger.rows.last.paymentCny, closeTo(.0049224, 1e-12));
      final before = await vault.loadRows();
      expect(before, hasLength(2));
      for (final row in before) {
        expect(
          row.keys,
          isNot(
            contains(
              anyOf(
                'rates',
                'cost',
                'cnyExchangeRate',
                'paymentMultiplier',
                'rateSource',
              ),
            ),
          ),
        );
      }
      const adjusted = Gateway(
        id: 'first',
        label: 'renamed',
        model: 'model-y',
        rates: {
          'model-x': [80, 400, 4, 100],
        },
        cnyEnabled: true,
        cnyExchangeRate: 8,
        paymentMultiplier: .5,
      );
      ledger.setBook(Book([adjusted, second]));
      expect(ledger.rows.last.paymentCny, closeTo(.28128, 1e-12));
      expect(ledger.rows.first.paymentCny, isNull);
      expect(Totals(ledger.rows).amount, closeTo(.070728, 1e-12));
      final reopened = Ledger(FileVault(dir))
        ..setBook(Book([adjusted, second]))
        ..trackHistory(Thread.from(thread.toJson()));
      await reopened.saveBudget(const CostBudget(session: .0707));
      await expectLater(
        reopened.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
      expect(Totals(reopened.rows).amount, closeTo(.070728, 1e-12));
      reopened.setBook(Book([first, second]));
      await reopened.checkBudget(gratis, sessionId: thread.id);
      expect(await vault.loadRows(), before);
      reopened.setBook(Book([second]));
      await expectLater(
        reopened.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
    },
  );

  test(
    'A detached or missing request cannot reset a saved conversation budget',
    () async {
      final vault = _Vault()..reading.complete([]);
      final ledger = Ledger(vault);
      await ledger.saveBudget(const CostBudget(session: 1));
      final thread = Thread(gratis.url)..debugLogging = false;
      final turn = Turn('问题', 'm')..answer = '正文';
      thread.turns.add(turn);
      ledger.trackHistory(thread);
      await expectLater(
        ledger.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
      final meter = Meter(
        gratis,
        false,
        sessionId: thread.id,
        turnId: turn.id,
        attemptId: turn.current.id,
      )..raw({'cost_usd': .1});
      await ledger.add(meter.finish('成功'));
      expect(turn.usage.single, {'sessionId': thread.id, 'id': meter.id});
      await ledger.checkBudget(gratis, sessionId: thread.id);
      final branch = thread.branchFrom(0, includeAnswer: true);
      ledger.trackHistory(branch);
      await ledger.checkBudget(gratis, sessionId: branch.id);
      final reopened = Ledger(vault)..trackHistory(thread);
      await expectLater(
        reopened.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
      await ledger.clear();
      await expectLater(
        ledger.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
      await ledger.saveBudget(const CostBudget(turn: 1));
      await ledger.checkBudget(gratis, sessionId: thread.id, turnId: 'new');
      await expectLater(
        ledger.checkBudget(gratis, sessionId: thread.id, turnId: turn.id),
        denied,
      );
    },
  );

  test(
    'A deleted session stays forgotten across an overlapping read',
    () async {
      final vault = _Vault();
      final ledger = Ledger(vault);
      final loading = ledger.load();
      await ledger.add(RecordRow({..._row('3'), 'sessionId': 'a'}));
      ledger.forgetSession('a');
      vault.reading.complete([
        {..._row('1'), 'sessionId': 'a'},
        {..._row('2'), 'sessionId': 'b'},
      ]);
      await loading;
      expect(ledger.forSession('a'), isEmpty);
      expect(ledger.rows.single.id, '2');
    },
  );

  test(
    'A temporary chat checks in-memory spend before its pending write completes',
    () async {
      final vault = _HeldWrite()..reading.complete([]);
      final ledger = Ledger(vault);
      await ledger.saveBudget(const CostBudget(session: 1));
      await ledger.load();
      final thread = Thread(gratis.url, temporary: true);
      ledger.trackHistory(thread);
      final meter = Meter(gratis, false, sessionId: thread.id)
        ..raw({'cost_usd': 1});
      final write = ledger.add(meter.finish('成功'));
      await expectLater(
        ledger.checkBudget(gratis, sessionId: thread.id),
        denied,
      );
      await ledger.checkBudget(gratis, sessionId: 'other');
      vault.release.complete();
      await write;
    },
  );

  test(
    'A continuation forecasts with current prices for its original model',
    () async {
      final ledger = Ledger(_Vault()..reading.complete([]));
      await ledger.saveBudget(const CostBudget(session: .1));
      ledger.setBook(Book([paid]));
      await expectLater(ledger.checkBudget(gratis, sessionId: 's'), denied);
      ledger.setBook(Book([gratis]));
      await ledger.checkBudget(paid, sessionId: 's');
    },
  );

  test('旧回答作为分支上下文不占新预算，分支自身的缺失用量仍会阻断', () async {
    final ledger = Ledger(_Vault()..reading.complete([]));
    await ledger.saveBudget(const CostBudget(session: 1));
    final parent = Thread(gratis.url)
      ..turns.add(Turn('旧问题', defaultModel)..answer = '旧回答')
      ..turns.add(Turn('下一问', defaultModel)..answer = '下一答');
    ledger.trackHistory(parent);
    for (final include in [false, true]) {
      final child = parent.branchFrom(1, includeAnswer: include);
      final restored = Thread.from(jsonDecode(jsonEncode(child)));
      ledger.trackHistory(restored);
      await ledger.checkBudget(gratis, sessionId: restored.id, turnId: 'new');
      final turn = Turn('本地问题', defaultModel)..answer = '分支回答';
      restored.turns.add(turn);
      await expectLater(
        ledger.checkBudget(gratis, sessionId: restored.id),
        denied,
      );
    }
    expect(parent.turns.first.usage, isEmpty);
    await expectLater(ledger.checkBudget(gratis, sessionId: parent.id), denied);
  });

  test('A new continuation cannot repair a missing earlier charge', () async {
    final ledger = Ledger(_Vault()..reading.complete([]));
    final thread = Thread(gratis.url);
    final turn = Turn('问题', defaultModel)
      ..answer = '旧回答'
      ..finish(stopped: true);
    thread.turns.add(turn);
    ledger.trackHistory(thread);
    turn.beginContinuation();
    final continued = Meter(
      gratis,
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    )..raw({'cost_usd': 0});
    await ledger.add(continued.finish('成功'));
    turn.current.appendText('续写');
    turn.finish();
    await ledger.saveBudget(const CostBudget(session: 1));
    await expectLater(ledger.checkBudget(gratis, sessionId: thread.id), denied);
  });

  test(
    'Rollout identifiers cannot carry a reflected credential or header',
    () async {
      final dir = await Directory.systemTemp.createTemp('luma-usage-privacy-');
      addTearDown(() => dir.delete(recursive: true));
      final ledger = Ledger(FileVault(dir));
      const service = Gateway(key: 'fixture-credential-98435');
      for (final unsafe in [
        'echo-fixture-credential-98435',
        'Authorization:Bearer unauthorized-sample',
        'Set-Cookie:session=secret-sample',
        'X-API-Key:private-sample',
        'Basic private-sample',
        'sk-hidden_example_147258',
        'https://host.invalid?signature=private-sample',
        'signature:private-sample',
        'id\r\nCookie: private-sample',
      ]) {
        final meter = Meter(service, false, sessionId: 's')
          ..requestId = unsafe
          ..responseId = unsafe
          ..returnedModel = unsafe;
        await ledger.add(meter.finish('失败'));
      }
      final normal = Meter(service, false, sessionId: 's')
        ..requestId = 'req_123'
        ..responseId = 'resp-456'
        ..returnedModel = 'demo/model:v1';
      await ledger.add(normal.finish('成功'));
      final jsonl = dir
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('.jsonl'));
      final raw = await jsonl.readAsString();
      expect(raw, contains('req_123'));
      expect(raw, contains('resp-456'));
      expect(raw, contains('demo/model:v1'));
      for (final private in [
        'fixture-credential',
        'unauthorized-sample',
        'secret-sample',
        'private-sample',
        'hidden_example',
      ]) {
        expect(raw.contains(private), isFalse, reason: private);
      }
      final reopened = Ledger(FileVault(dir));
      await reopened.load();
      expect(reopened.rows, hasLength(10));
      for (final row in reopened.rows.where((row) => row.id != normal.id)) {
        for (final key in ['requestId', 'responseId', 'returned']) {
          expect(row.data[key], isNull);
        }
      }
    },
  );

  for (final all in [true, false]) {
    test('A late completion cannot recreate a deleted log, all=$all', () async {
      final dir = await Directory.systemTemp.createTemp('luma-late-usage-');
      addTearDown(() => dir.delete(recursive: true));
      final vault = FileVault(dir);
      final ledger = Ledger(vault);
      await ledger.saveBudget(const CostBudget(session: 1));
      await ledger.load();
      final pending = Meter(gratis, false, sessionId: 's', turnId: 't');
      await ledger.add(pending.finish('进行中'));
      if (all) {
        await ledger.clear();
      } else {
        await vault.log.clear('s');
        ledger.forgetSession('s');
      }
      pending.raw({'cost_usd': 1});
      await ledger.add(pending.finish('成功'));
      await ledger.add(pending.finish('成功'));
      expect(ledger.forSession('s'), isEmpty);
      expect(await vault.loadRows(), isEmpty);
      expect(
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.jsonl')),
        isEmpty,
      );
      await expectLater(ledger.checkBudget(gratis, sessionId: 's'), denied);
      await ledger.checkBudget(gratis, sessionId: 'other');
    });
  }

  for (final fail in [true, false]) {
    test(
      'A completion during session clear follows the committed result, fail=$fail',
      () async {
        final vault = _Vault()..reading.complete([]);
        final ledger = Ledger(vault);
        await ledger.load();
        final meter = Meter(gratis, false, sessionId: 's');
        await ledger.add(meter.finish('进行中'));
        final release = Completer<void>();
        final clear = ledger.clearSession('s', () async {
          await release.future;
          if (fail) throw StateError('disk');
          await vault.clearRows();
        });
        final clearing = expectLater(
          clear,
          fail ? throwsStateError : completes,
        );
        final lateResult = ledger.add(
          (meter..raw({'cost_usd': .5})).finish('成功'),
        );
        release.complete();
        await Future.wait([clearing, lateResult]);
        if (fail) {
          expect(ledger.rows.single.cost, .5);
          expect(vault.writes, [meter.id, meter.id]);
        } else {
          expect(ledger.rows, isEmpty);
          expect(vault.writes, isEmpty);
          final current = Meter(gratis, false, sessionId: 's');
          await ledger.add(current.finish('进行中'));
          expect(ledger.rows.single.id, current.id);
          expect(vault.writes, [current.id]);
        }
      },
    );
  }

  test('Budget cannot spend a pending clear that fails', () async {
    final vault = _FailFirstClear()..reading.complete([]);
    final ledger = Ledger(vault);
    await ledger.load();
    await ledger.saveBudget(const CostBudget(session: 1));
    await ledger.add(RecordRow({..._row('1'), 'sessionId': 's', 'cost': 1}));
    final clearing = expectLater(ledger.clear(), throwsStateError);
    final checking = expectLater(
      ledger.checkBudget(gratis, sessionId: 's', turnId: 'a'),
      denied,
    );
    await Future.wait([
      clearing,
      checking,
      Future<void>(vault.release.complete),
    ]);
    expect(Totals(ledger.forSession('s')).amount, 1);
  });

  test('A stale failed clear cannot undo a later successful clear', () async {
    final vault = _FailFirstClear();
    final ledger = Ledger(vault);
    await ledger.add(RecordRow(_row('1')));
    final first = expectLater(ledger.clear(), throwsStateError);
    final second = ledger.clear();
    final latest = ledger.add(RecordRow(_row('2')));
    vault.release.complete();
    await Future.wait([first, second, latest]);
    expect(ledger.rows.map((row) => row.id), ['2']);
    expect(vault.writes, ['2']);
  });

  test('Branches sharing a reply keep usage and budget independent', () async {
    final vault = _Vault();
    final ledger = Ledger(vault);
    await ledger.saveBudget(const CostBudget(turn: 1, session: 1));
    final blocked = expectLater(
      ledger.checkBudget(gratis, sessionId: 'a', turnId: 't'),
      denied,
    );
    final allowed = ledger.checkBudget(gratis, sessionId: 'b', turnId: 't');
    vault.reading.complete([
      for (final (id, session, cost) in [('1', 'a', 1.0), ('2', 'b', .2)])
        {
          ..._row(id),
          'state': '成功',
          'sessionId': session,
          'turnId': 't',
          'attemptId': 'r',
          'cost': cost,
        },
    ]);
    await Future.wait([blocked, allowed]);
    final reply = ledger.forReply('t', sessionId: 'b', attemptId: 'r');
    expect(Totals(reply).amount, .2);
    expect(ledger.forReply('t', sessionId: 'a', attemptId: 'r').single.id, '1');
  });

  test('An unsaved charge still counts only against its own session', () async {
    final vault = _FailOneWrite();
    final ledger = Ledger(vault);
    await ledger.saveBudget(const CostBudget(session: 1));
    final loading = ledger.load();
    final failed = expectLater(
      ledger.add(RecordRow({..._row('1'), 'sessionId': 'a', 'cost': 1})),
      throwsStateError,
    );
    final saved = ledger.add(
      RecordRow({..._row('2'), 'sessionId': 'b', 'cost': .1}),
    );
    vault.reading.complete([_row('1')]);
    await Future.wait([failed, saved, loading]);
    expect(vault.writes, ['2']);
    await expectLater(ledger.checkBudget(gratis, sessionId: 'a'), denied);
    await ledger.checkBudget(gratis, sessionId: 'b');
  });

  test(
    'Budget only blocks unknown models and unpriced tools when enabled',
    () async {
      final vault = _Vault()..reading.complete([]);
      final ledger = Ledger(vault);
      await ledger.load();
      await ledger.checkBudget(unknown);
      await ledger.checkBudget(gratis, externalTool: true);
      await ledger.saveBudget(const CostBudget(turn: .1));
      final reopened = Ledger(vault);
      await reopened.load();
      expect(reopened.budget.turn, .1);
      await reopened.checkBudget(gratis, turnId: 't');
      await expectLater(reopened.checkBudget(unknown, turnId: 't'), denied);
      await expectLater(
        reopened.checkBudget(gratis, turnId: 't', externalTool: true),
        denied,
      );
      await expectLater(reopened.checkBudget(paid, turnId: 't'), denied);
    },
  );

  test(
    'Budget counts retries and tool continuations without mixing sessions',
    () async {
      final vault = _Vault()..reading.complete([]);
      final ledger = Ledger(vault);
      await ledger.load();
      await ledger.saveBudget(const CostBudget(turn: .5, session: 1));
      Future<void> charge(String turn, String attempt, double? cost) async {
        final meter = Meter(
          gratis,
          false,
          sessionId: 's',
          turnId: turn,
          attemptId: attempt,
        );
        if (cost != null) meter.raw({'cost_usd': cost});
        await ledger.add(meter.finish('成功'));
      }

      Future<void> send(String session, String turn) =>
          ledger.checkBudget(gratis, sessionId: session, turnId: turn);
      await charge('a', 'v1', .25);
      await send('s', 'a');
      await charge('a', 'v2', .25);
      await expectLater(send('s', 'a'), denied);
      await send('s', 'b');
      await charge('b', 'v3', .5);
      await expectLater(send('s', 'c'), denied);
      await send('other', 'a');
      await ledger.saveBudget(const CostBudget(session: 2));
      await charge('c', 'v4', null);
      await expectLater(send('s', 'd'), denied);
    },
  );

  test('Malformed budget does not silently disable an existing cap', () async {
    final vault = _Vault()..reading.complete([]);
    vault.settings['budget'] = {'turn': -1, 'session': null};
    final ledger = Ledger(vault);
    await ledger.load();
    expect(ledger.budgetFailed, isTrue);
    await expectLater(ledger.checkBudget(gratis, turnId: 'a'), denied);
    await ledger.saveBudget(const CostBudget());
    await ledger.checkBudget(unknown);
  });

  test(
    'Summaries separate visible answer, retries, unrelated sessions and tests',
    () async {
      final ledger = Ledger(_Vault());
      Future<void> record(
        String session,
        String attempt,
        double price, {
        bool test = false,
      }) async {
        final meter = Meter(
          gratis,
          test,
          sessionId: session,
          turnId: 'turn',
          attemptId: attempt,
        );
        await ledger.add(meter.finish('进行中'));
        meter.raw({'input_tokens': 30, 'output_tokens': 20, 'cost_usd': price});
        await ledger.add(meter.finish('成功'));
      }

      await record('s', 'a', .5);
      await record('s', 'b', .1);
      await record('s', 'b', .15);
      await record('other', 'c', 1);
      await record('s', 'b', 2, test: true);
      final reply = ledger.forReply('turn', attemptId: 'b');
      expect(reply.map((r) => r.id).toSet(), hasLength(2));
      expect(Totals(reply).amount, .25);
      expect(Totals(ledger.forSession('s')).amount, .75);
      expect(Totals(ledger.forSession('s')).tokens, 150);
      await ledger.clear();
      expect(ledger.forSession('s'), isEmpty);
    },
  );

  test(
    'Partial usage snapshots preserve raw counters without counting them twice',
    () {
      final meter = Meter(paid, false)
        ..raw({
          'input_tokens': 12,
          'input_tokens_details': {'cached_tokens': 2},
        })
        ..raw({'output_tokens': 2})
        ..raw({'output_tokens': 3})
        ..usage({'outputTokens': 1000});
      final row = meter.finish('成功');
      expect(row.total, 15);
      expect(row.cache, 2);
      expect(row.cost, closeTo(.000162, 1e-10));
    },
  );

  test('A newly available price applies immediately without a write', () async {
    final prices = Prices.instance;
    final initial = prices.values;
    addTearDown(() => prices.values = initial);
    prices.values = {};
    final meter = Meter(unknown, false)
      ..raw({'input_tokens': 1, 'output_tokens': 1});
    final row = meter.finish('成功');
    expect(row.cost, isNull);
    prices.values = {
      unknown.model: [1, 1, 1],
    };
    expect(row.cost, .000002);
    expect(row.data, isNot(contains('cost')));
    expect(row.data, isNot(contains('rates')));
  });

  test(
    'A damaged cached source cannot replace the last valid price table',
    () async {
      final prices = Prices()
        ..values = {
          'model': [1, 2, 3, 4],
        };
      await prices.load(
        (key) async => key == 'prices'
            ? {
                'time': '2026-12-01',
                'values': {
                  for (var i = 0; i < 200; i++) 'row$i': [5, 6, 7, 8],
                },
                'origin': 42,
              }
            : null,
      );
      expect(prices.find('model'), [1, 2, 3, 4]);
    },
  );

  test('Guard waits for restored charges only when enabled', () async {
    final vault = _Vault();
    final ledger = Ledger(vault);
    final loading = ledger.load();
    await ledger.checkBudget(unknown);
    await ledger.saveBudget(const CostBudget(session: 1));
    final check = ledger.checkBudget(gratis, sessionId: 's', turnId: 'a');
    vault.reading.complete([
      {..._row('1'), 'state': '成功', 'sessionId': 's', 'cost': 1.0},
    ]);
    await expectLater(check, denied);
    await loading;
  });
}
