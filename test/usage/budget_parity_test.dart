import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

const _limits = {
  defaultModel: ModelOptions(contextWindow: 10, outputBudget: 2),
};
const _paid = Gateway(
  prompt: 'abc',
  modelOptions: _limits,
  rates: {
    defaultModel: [1000, 2000, 3000, 4000],
  },
);
const _free = Gateway(
  rates: {
    defaultModel: [0, 0, 0],
  },
);
const _question = [
  {'role': 'user', 'content': 'abc'},
];

RecordRow _row(
  double? cost, {
  String session = 's',
  String turn = 't',
  bool probe = false,
}) => RecordRow({
  'sessionId': session,
  'turnId': turn,
  'test': probe,
  'cost': cost,
});

String? _check(
  CostBudget budget, {
  Gateway gateway = _paid,
  List<RecordRow> history = const [],
  String? session = 's',
  String? turn = 't',
  bool probe = false,
  bool external = false,
  List<Json>? messages = _question,
}) {
  try {
    budget.check(
      gateway,
      history,
      sessionId: session,
      turnId: turn,
      test: probe,
      externalTool: external,
      messages: messages,
    );
    return null;
  } on BudgetExceeded catch (error) {
    return error.message;
  }
}

void main() {
  test('Forecast counts instructions once and uses the highest input rate', () {
    // (4 framing + 1 user + 1 system) * 4000 + 2 output * 2000 = 28000 µUSD.
    expect(_check(const CostBudget(turn: .028)), isNull);
    expect(_check(const CostBudget(turn: .027)), contains(r'本次预留 $0.0280'));
    const cap = CostBudget(session: .024);
    expect(
      _check(
        cap,
        messages: const [
          {'role': 'system', 'content': 'abc'},
        ],
      ),
      isNull,
    );
    expect(_check(cap, messages: null), contains(r'本次预留 $0.0360'));
    expect(
      _check(
        cap,
        probe: true,
        session: null,
        turn: null,
        history: [_row(null)],
      ),
      isNull,
    );
    expect(
      _check(const CostBudget(session: .023), probe: true),
      startsWith('本次会话预算不足'),
    );
  });

  test(
    'Unpriced history and the already reached limit block even a free request',
    () {
      const cap = CostBudget(turn: .25, session: .5);
      final history = [
        _row(null, session: 'other'),
        _row(null, probe: true),
        _row(0),
        _row(.25, turn: 'other'),
      ];
      String? send() => _check(cap, gateway: _free, history: history);
      expect(send(), isNull);
      history.add(_row(null, turn: 'other'));
      expect(send(), startsWith('本次会话有未计价请求'));
      history.add(_row(.25));
      expect(send(), startsWith('本轮预算不足'));
      history.add(_row(null));
      expect(send(), startsWith('本轮有未计价请求'));
    },
  );

  test(
    'Disabled budgets, tools, unknown rates and missing IDs keep precedence',
    () {
      const unknown = Gateway(model: 'no-such-price');
      const cap = CostBudget(turn: .1);
      expect(
        _check(const CostBudget(), gateway: unknown, external: true),
        isNull,
      );
      expect(
        _check(cap, gateway: unknown, external: true),
        startsWith('外部工具费用未知'),
      );
      expect(_check(cap, gateway: unknown, turn: null), startsWith('模型单价未知'));
      expect(_check(cap, turn: ''), startsWith('缺少会话或轮次标识'));
      expect(_check(cap, session: null), isNull);
    },
  );

  test('Overflowing estimates and history must block a request', () {
    const extreme = Gateway(
      rates: {
        defaultModel: [double.maxFinite, 0, 0],
      },
    );
    const cap = CostBudget(turn: 1);
    final invalid = startsWith('无法核对请求预算');
    expect(_check(const CostBudget(turn: double.nan)), invalid);
    expect(_check(cap, gateway: extreme), invalid);
    expect(
      _check(cap, history: [_row(double.maxFinite), _row(double.maxFinite)]),
      invalid,
    );
  });

  test('A token count overflow cannot turn a forecast into a credit', () {
    const huge = [
      {'kind': 'text', 'size': 0x7fffffffffffffff},
    ];
    expect(_check(const CostBudget(turn: 1), messages: huge), isNotNull);
    expect(
      _check(
        const CostBudget(turn: 1),
        messages: huge,
        gateway: _free,
        probe: true,
      ),
      isNotNull,
    );
  });

  // Run alone with --dart-define=LUMA_BUDGET_BENCHMARK=true --plain-name "budget benchmark".
  if (!const bool.fromEnvironment('LUMA_BUDGET_BENCHMARK')) return;
  test('budget benchmark', () {
    const cap = CostBudget(turn: 1, session: 10);
    final clock = Stopwatch()..start();
    final first = _check(cap);
    clock.stop();
    expect(first, isNull);
    debugPrintSynchronously('cold=${clock.elapsedMicroseconds}us');
    final rows = List.generate(
      1000,
      (i) => _row(
        .001,
        session: i.isEven ? 's' : 'b',
        turn: i % 4 == 0 ? 't' : 'u',
      ),
    );
    for (final (history, n) in [(<RecordRow>[], 1000), (rows, 100)]) {
      final times = <int>[];
      for (var i = 0; i < 38; i++) {
        clock
          ..reset()
          ..start();
        for (var j = 0; j < n; j++) {
          if (_check(cap, history: history) != null) fail('unexpected denial');
        }
        clock.stop();
        if (i >= 8) times.add(clock.elapsedMicroseconds);
      }
      times.sort();
      debugPrintSynchronously(
        'rows=${history.length}, n=$n median=${times[15]}us p95=${times[28]}us maxRss=${ProcessInfo.maxRss}',
      );
    }
  });
}
