import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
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
  Future<void> clearRows() async => writes.clear();
  @override
  Future<dynamic> read(String name) async => settings[name];
  @override
  Future<void> save(String name, Object data) async => settings[name] = data;
}

class _LiveVault extends _Vault {
  @override
  Future<List> loadRows() async => [for (final id in writes) _row(id)];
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
    'A running request retains its initial model rates and price source',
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
      expect(row.cost, closeTo(.007032, 1e-10));
      expect(row.data['rateSource'], 'before');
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

  test(
    'An unknown price stays unknown until deliberate historical backfill',
    () async {
      final prices = Prices.instance;
      final initial = prices.values;
      addTearDown(() => prices.values = initial);
      prices.values = {};
      final meter = Meter(unknown, false);
      prices.values = {
        unknown.model: [1, 1, 1],
      };
      meter.raw({'input_tokens': 1, 'output_tokens': 1});
      final row = meter.finish('成功');
      expect(row.cost, isNull);
      final ledger = Ledger(_Vault())..rows = [row];
      await ledger.fillMissing(Book.read(null));
      expect(row.cost, .000002);
      expect(row.data['rateSource'], contains('历史补估'));
    },
  );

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
