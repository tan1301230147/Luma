import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import 'package:luma_agent/details.dart';
import 'package:luma_agent/features/usage/usage.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/stats.dart';
import 'package:luma_agent/style.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

Widget _actions(Widget? time, VoidCallback? requests) => Wrap(
  children: [
    ?time,
    TextButton(onPressed: requests, child: const Text('打开流水')),
  ],
);
Future<void> _requests(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  await tester.tap(find.text('打开流水'));
  await tester.pumpAndSettle();
  expect(find.text('请求明细'), findsOneWidget);
}

Finder _requestButton(int index) => find.byWidgetPredicate(
  (w) =>
      w is Semantics &&
      w.properties.button == true &&
      w.properties.hint == '查看第 $index 次请求详情',
  description: '第 $index 次请求详情按钮',
);

Finder _inRow(String label, String value) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
  matching: find.text(value),
);

class _Storage extends Vault {
  final reading = Completer<List>();
  Object? saved;
  @override
  Future<List> loadRows() => reading.future;
  @override
  Future<dynamic> read(String name) async => saved;
  @override
  Future<void> save(String name, Object data) async => saved = data;
}

Json _request(String id, {double? cost, int tokens = 150}) => {
  'id': id,
  'time': DateTime.now().millisecondsSinceEpoch,
  'provider': 'OpenAI',
  'model': 'sample',
  'state': '成功',
  'sessionId': 'session',
  'turnId': 'turn',
  'attemptId': 'attempt',
  'in': tokens - 50,
  'out': 50,
  'total': tokens,
  'contextWindow': 1000,
  'first': 100,
  'ms': 1100,
  'speed': 50.0,
  'cost': cost,
  'billed': cost != null,
};

Widget _reply(Ledger ledger, {String attempt = 'attempt'}) => TestPage(
  home: Scaffold(
    body: ReplyUsage(
      actionsBuilder: _actions,
      ledger: ledger,
      sessionId: 'session',
      turnId: 'turn',
      attemptId: attempt,
    ),
  ),
);

void main() {
  setUpMobileViewport();
  testWidgets('汇率为 1 时原始计价分项、合计和换算公式保持相同精度', (tester) async {
    final row = RecordRow(
      {
        ..._request('1', tokens: 4167),
        'in': 4161,
        'out': 6,
        'fresh': 417,
        'cache': 3744,
        'billed': false,
      },
      pricing: const UsagePricing(
        manual: [1, 5, 0.05, 1.25],
        exchangeRate: 1,
        multiplier: 0.11,
      ),
    );
    await tester.pumpWidget(TestPage(home: RequestPage(row)));
    final expand = find.text('展开原始计价');
    await tester.ensureVisible(expand);
    await tester.pumpAndSettle();
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.text(r'$0.0006342'), findsOneWidget);
    expect(find.text(r'$0.0001872'), findsOneWidget);
    expect(find.text('¥0.000069762'), findsOneWidget);
    expect(
      find.textContaining(r'原始金额 $0.0006342 × 1 × 0.11 = ¥0.000069762'),
      findsOneWidget,
    );
  });
  for (final size in Viewports.all) {
    testWidgets('请求详情收起原始金额并保留换算结果 $size', (tester) async {
      tester.useViewport(size);
      final row = RecordRow(
        {..._request('1', cost: 0.04)},
        pricing: const UsagePricing(
          manual: [1, 2, 0.5],
          exchangeRate: 7.2,
          multiplier: 0.11,
        ),
      );
      await tester.pumpWidget(TestPage(home: RequestPage(row)));
      final expand = find.text('展开原始计价');
      await tester.ensureVisible(expand);
      await tester.pumpAndSettle();
      expect(find.text('¥0.03168'), findsOneWidget);
      expect(find.textContaining(r'$'), findsNothing);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(r'原始扣费 $0.0400 × 7.2 × 0.11 = ¥0.03168'),
        findsOneWidget,
      );
      await tester.tap(find.text('收起原始计价'));
      await tester.pumpAndSettle();
      expect(find.textContaining(r'$'), findsNothing);
    });
    testWidgets('新增输入来源在请求明细中可见且可关闭 $size', (tester) async {
      tester.useViewport(size);
      final row = RecordRow({
        ..._request('1', tokens: 8871),
        'cache': 3712,
        'fresh': 5109,
        'instructionInput': 4083,
        'instructionCache': 0,
        'toolInput': 4624,
        'toolCache': 3712,
      });
      await tester.pumpWidget(
        TestPage(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => requestDetails(context, row),
                child: const Text('查看'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('查看'));
      await tester.pumpAndSettle();
      for (final (label, value) in [
        ('供应商指令新增', '4,083 Tokens'),
        ('工具定义新增', '912 Tokens'),
        ('其他新增', '114 Tokens'),
      ]) {
        final target = _inRow(label, value);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(target).center.dy,
          inInclusiveRange(0.0, size.height),
        );
        expect(tester.getRect(target).right, lessThanOrEqualTo(size.width));
      }
      await tester.tap(find.byTooltip('关闭请求详情'));
      await tester.pumpAndSettle();
      expect(find.text('请求详情'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final scale in [1.3, 2.0]) {
    testWidgets('大字号下费用面板可滚动查看完整算式，关闭后回到标签 $scale', (tester) async {
      tester.useAccessibility(scale: scale);
      final row = RecordRow(
        {..._request('1'), 'cache': 10, 'write': 20},
        pricing: const UsagePricing(
          manual: [1, 5, .05, 2],
          exchangeRate: 7.2,
          multiplier: .11,
        ),
      );
      await tester.pumpWidget(_reply(Ledger(_Storage())..rows = [row]));
      final amount = find.text(yuan(row.paymentCny!));
      await tester.tap(amount);
      await tester.pumpAndSettle();
      final formula = find.textContaining('× 7.2 × 0.11');
      await tester.ensureVisible(formula);
      await tester.pumpAndSettle();
      expect(formula.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(amount.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('工具和推理用量归入 Token 面板，单价算式归入费用面板', (tester) async {
    final meter = Meter(
      const Gateway(
        rates: {
          defaultModel: [2, 10, .1, 2.5],
        },
      ),
      false,
      sessionId: 'session',
      turnId: 'turn',
      attemptId: 'attempt',
    );
    const usage = {
      'input_tokens': 4986,
      'input_tokens_details': {'cached_tokens': 3840, 'cache_write_tokens': 0},
      'output_tokens': 710,
      'output_tokens_details': {'reasoning_tokens': 23},
      'total_tokens': 5696,
      'attribution': {
        'request_fields': {
          'tools': {
            'input_tokens': 4475,
            'cached_tokens': 3840,
            'cache_write_tokens': 0,
          },
          'instructions': {
            'input_tokens': 408,
            'cached_tokens': 0,
            'cache_write_tokens': 0,
          },
        },
      },
    };
    meter
      ..raw(usage)
      ..raw(usage)
      ..raw({'total_tokens': 5696});
    final row = RecordRow.restore(
      meter.finish('成功').data,
      pricing: UsagePricing.forGateway(meter.g),
    )!;
    expect((row.total, row.measuredFresh, row.cache), (5696, 1146, 3840));
    expect(row.cost, closeTo(.009776, 1e-12));
    expect((row.toolInput, row.reasoningTokens), (4475, 23));
    final [header, values] = usageTable([row]).split('\r\n');
    final table = Map.fromIterables(header.split('\t'), values.split('\t'));
    expect(table['输入中的工具定义'], '4475');
    expect(table['输出中的推理'], '23');
    expect(table['工具定义新增输入'], '635');
    expect(table['供应商指令新增输入'], '408');
    final ledger = Ledger(_Storage())..rows = [row];
    await tester.pumpWidget(_reply(ledger));
    await tester.tap(find.text('5.7k tokens'));
    await tester.pumpAndSettle();
    for (final label in [
      '4,986 Tokens',
      '3,840 Tokens',
      '1,146 Tokens',
      '710 Tokens',
      '23 Tokens',
      '687 Tokens',
      '4,475 Tokens',
      '511 Tokens',
      '635 Tokens',
      '408 Tokens',
      '103 Tokens',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(r'$0.009776'));
    await tester.pumpAndSettle();
    expect(find.text(r'0 Tokens × $2.5 ÷ 1,000,000 Tokens'), findsOneWidget);
    expect(
      find.text(r'3,840 Tokens × $0.1 ÷ 1,000,000 Tokens'),
      findsOneWidget,
    );
  });

  test('小额和折扣后费用的有效数字不会被总计截断', () {
    expect(money(.00000003), r'$0.00000003');
    expect(money(.0006342), r'$0.0006342');
    expect(money(2.3481), r'$2.3481');
  });

  test('用量缩写从 1000 起使用十进制 K 和 M', () {
    expect(compact(999), '999');
    expect(compact(1000), '1K');
    expect(compact(1500), '1.5K');
    expect(compact(23104), '23.1K');
    expect(compact(999999), '1M');
    expect(compact(1000000), '1M');
    expect(compact(1230000), '1.23M');
  });

  test('复制旧流水的速度与详情一致，缺少首字的请求保持空白', () {
    final row = RecordRow({
      ..._request('1'),
      'speed': null,
      'first': 120,
      'ms': 2120,
      'out': 170,
    });
    final lines = usageTable([
      row,
      RecordRow({...row.data, 'first': null}),
    ]).split('\r\n');
    final i = lines.first.split('\t').indexOf('速度 Tokens/s');
    expect(lines[1].split('\t')[i], '85.0');
    expect(lines[2].split('\t')[i], isEmpty);
  });

  testWidgets('微小分项保留计价精度，不将未上报的命中量显示成零', (tester) async {
    final row = RecordRow({
      ..._request('1', tokens: 502),
      'cache': 124,
      'write': 64,
      'fresh': 264,
    }, pricing: const UsagePricing(manual: [1.75, 14, .175, 2.5]));
    final ledger = Ledger(_Storage())..rows = [row];
    await tester.pumpWidget(_reply(ledger));
    await tester.tap(find.text(r'$0.0013437'));
    await tester.pumpAndSettle();
    expect(find.text(r'$0.0000217'), findsOneWidget);
    expect(
      find.textContaining(r'$0.0006437 + $0.0007 = $0.0013437'),
      findsOneWidget,
    );
  });
  testWidgets('回答分项与单价算式直接对齐，合计采用实报', (tester) async {
    final row = RecordRow({
      ..._request('1', cost: .1),
      'cache': 60,
      'fresh': 30,
      'write': 10,
    }, pricing: const UsagePricing(manual: [8, 40, .4, 10]));
    final ledger = Ledger(_Storage())..rows = [row];
    await tester.pumpWidget(_reply(ledger));
    await tester.tap(find.text(r'$0.1000'));
    await tester.pumpAndSettle();
    double y = 0;
    for (final (name, price, formula) in [
      ('新增输入', r'$0.000240', r'30 Tokens × $8 ÷ 1,000,000 Tokens'),
      ('缓存命中', r'$0.000024', r'60 Tokens × $0.4 ÷ 1,000,000 Tokens'),
      ('缓存写入', r'$0.000100', r'10 Tokens × $10 ÷ 1,000,000 Tokens'),
      ('输出', r'$0.002000', r'50 Tokens × $40 ÷ 1,000,000 Tokens'),
    ]) {
      final next = tester.getCenter(find.text(name)).dy;
      expect(next, greaterThan(y));
      expect(tester.getCenter(find.text(price)).dy, closeTo(next, 1));
      y = tester.getCenter(find.text(formula)).dy;
      expect(y, greaterThan(next));
    }
    expect(find.text(r'$0.1000'), findsNWidgets(3));
    expect(find.text('实报合计（美元）'), findsOneWidget);
  });

  testWidgets('分项在多笔计费时保留各自的现价和部分标记，不把总账金额当作分项', (tester) async {
    final ledger = Ledger(_Storage())
      ..rows = [
        for (final (id, rate) in [('1', 8), ('2', 9), ('3', null)])
          RecordRow(
            {..._request(id, cost: .1), 'cache': 0, 'fresh': 100},
            pricing: UsagePricing(manual: rate == null ? null : [rate, 40, .4]),
          ),
      ];
    await tester.pumpWidget(_reply(ledger));
    await tester.tap(find.text(r'$0.3000'));
    await tester.pumpAndSettle();
    expect(find.text(r'$0.001700'), findsOneWidget);
    expect(
      find.text(r'100 Tokens × $8 ÷ 1,000,000 Tokens = $0.000800'),
      findsOneWidget,
    );
    expect(
      find.text(r'100 Tokens × $9 ÷ 1,000,000 Tokens = $0.000900'),
      findsOneWidget,
    );
    expect(find.text(r'100 Tokens × $40 ÷ 1,000,000 Tokens'), findsOneWidget);
    expect(find.textContaining(r'第 1 次 · 供应商实报'), findsNothing);
  });

  test('只有缓存写入量时也按当前费率单列，矛盾数据和缺失单价不计价', () {
    RecordRow sample(List<num>? rates, {bool conflict = false}) => RecordRow({
      'write': 100,
      'cacheConflict': conflict,
    }, pricing: UsagePricing(manual: rates));
    final single = sample([8, 40, .4, 10]);
    expect(single.inputAmounts.write, closeTo(.001, 1e-12));
    expect(single.inputAmounts.fresh, isNull);
    expect(single.breakdown.total, isNull);
    expect(sample([8, 40, .4]).inputAmounts.write, closeTo(.0008, 1e-12));
    expect(sample([8, 40, .4, 0]).inputAmounts.write, 0);
    expect(sample([8, 40, .4], conflict: true).inputAmounts.write, isNull);
    expect(sample(null).inputAmounts.write, isNull);
  });
  testWidgets('本次回答按流水汇总，点金额与点名称均可进入请求详情', (tester) async {
    final storage = _Storage();
    final ledger = Ledger(storage);
    storage.reading.complete([
      {..._request('11', cost: .0071, tokens: 4507), 'state': '已停止'},
      {..._request('10', cost: .004, tokens: 3000), 'model': '工具续调'},
      _request('9', cost: .003, tokens: 2000),
      _request('9', cost: 1),
      {..._request('8', cost: 1), 'attemptId': 'older'},
      {..._request('7', cost: 1), 'turnId': 'unrelated'},
      {..._request('6', cost: 1), 'sessionId': 'branch'},
      {..._request('5', cost: 1), 'test': true},
    ]);
    await ledger.load();
    await tester.pumpWidget(_reply(ledger));
    expect(find.text('9.5k tokens'), findsOneWidget);
    expect(find.text('≈'), findsNothing);
    expect(find.text(r'$0.0141'), findsOneWidget);
    expect(find.text('3.3 s'), findsOneWidget);
    expect(find.text('50.0 tok/s'), findsOneWidget);
    await tester.tap(find.text('9.5k tokens'));
    await tester.pumpAndSettle();
    expect(find.text('9,507 Tokens'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(r'$0.0141'));
    await tester.pumpAndSettle();
    expect(find.text('实报 3 · 计价 0 · 未知 0'), findsNothing);
    expect(
      find.textContaining(r'$0.0030 + $0.0040 + $0.0071 = $0.0141'),
      findsOneWidget,
    );
    await _requests(tester);
    for (final text in [
      '1 · sample · 成功',
      '2 · 工具续调 · 成功',
      '3 · sample · 已停止',
      '2,000 Tokens',
      '3,000 Tokens',
      '4,507 Tokens',
      r'$0.0030',
      r'$0.0040',
      r'$0.0071',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    await tester.tap(find.text(r'$0.0030'));
    await tester.pumpAndSettle();
    expect(find.text('请求详情'), findsOneWidget);
    expect(find.byKey(const ValueKey('usage-popup')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 · 工具续调 · 成功'));
    await tester.pumpAndSettle();
    expect(find.text('请求详情'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭请求详情'));
    await tester.pumpAndSettle();
    expect(find.text('2 · 工具续调 · 成功'), findsOneWidget);
  });

  testWidgets('切换供应商续写分别按现价计费，重复帧不叠加，切版本只看本版', (tester) async {
    Gateway service(double rate) => Gateway(
      id: 's-$rate',
      rates: {
        defaultModel: [rate, 10, .1],
      },
    );
    Meter start(double rate, String attempt) => Meter(
      service(rate),
      false,
      sessionId: 'session',
      turnId: 'turn',
      attemptId: attempt,
    );
    const usage = {
      'input_tokens': 9208,
      'output_tokens': 299,
      'cached_tokens': 3840,
    };
    final original = start(2, 'attempt')
      ..raw(usage)
      ..raw(usage);
    final resumed = start(4, 'attempt')..raw(usage);
    final next = start(2, 'next')..raw({'cost_usd': 0});
    final ledger = Ledger(_Storage())
      ..rows = [next.finish('失败'), original.finish('已停止'), resumed.finish('成功')]
      ..setBook(Book([service(2), service(4)]));
    await tester.pumpWidget(_reply(ledger));
    expect(find.text('19k tokens'), findsOneWidget);
    // The unrounded costs are .014110 and .024846.
    await tester.tap(find.text(r'$0.038956'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(r'$0.01411 + $0.024846 = $0.038956'),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('19k tokens'));
    await tester.pumpAndSettle();
    expect(find.text('19,014 Tokens'), findsOneWidget);
    expect(find.text('18,416 Tokens'), findsOneWidget);
    expect(find.text('7,680 Tokens'), findsOneWidget);
    expect(find.text('10,736 Tokens'), findsOneWidget);
    expect(find.text('598 Tokens'), findsOneWidget);
    await _requests(tester);
    for (final (amount, formula) in [
      (r'$0.01411', r'5,368 Tokens × $2 ÷ 1,000,000 Tokens'),
      (r'$0.024846', r'5,368 Tokens × $4 ÷ 1,000,000 Tokens'),
    ]) {
      await tester.tap(find.text(amount));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('新增输入金额'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(RequestPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text(formula), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pumpWidget(_reply(ledger, attempt: 'next'));
    expect(find.text('— tokens'), findsNothing);
    expect(find.text(r'$0.0000'), findsOneWidget);
    await tester.tap(find.text(r'$0.0000'));
    await tester.pumpAndSettle();
    expect(find.text('请求明细'), findsNothing);
  });

  testWidgets('旧流水缺总量时回答、详情和复制表格都用完整输入输出之和', (tester) async {
    final row = RecordRow.restore({
      ..._request('1'),
      'in': 300,
      'out': 10,
      'total': null,
    })!;
    final ledger = Ledger(_Storage())..rows = [row];
    await tester.pumpWidget(_reply(ledger));
    expect(find.text('310 tokens'), findsOneWidget);
    await tester.tap(find.text('310 tokens'));
    await tester.pumpAndSettle();
    await _requests(tester);
    await tester.tap(find.text('1 · sample · 成功'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(RequestPage),
        matching: find.text('310 Tokens'),
      ),
      findsOneWidget,
    );
    expect(find.text('31.0%'), findsOneWidget);
    final [header, values] = usageTable([row]).split('\r\n');
    expect(values.split('\t')[header.split('\t').indexOf('总Tokens')], '310');
    expect(row.data['total'], isNull);
  });

  testWidgets('新增输入排除计价时假定的未命中，保留明确的零次', (tester) async {
    for (final measured in [false, true]) {
      final row = RecordRow({
        ..._request('1'),
        if (measured) 'fresh': 0,
      }, pricing: const UsagePricing(manual: [8, 40, .4]));
      expect(row.cost, isNotNull);
      final saved = RecordRow.restore(row.data, pricing: row.pricing)!;
      final ledger = Ledger(_Storage())..rows = [saved];
      await tester.pumpWidget(_reply(ledger));
      await tester.tap(find.text('150 tokens'));
      await tester.pumpAndSettle();
      for (final type in [Wrap, Row]) {
        if (type == Row) {
          await _requests(tester);
          await tester.tap(find.text('1 · sample · 成功'));
          await tester.pumpAndSettle();
        }
        if (measured) {
          final line = find
              .ancestor(of: find.text('新增输入'), matching: find.byType(type))
              .first;
          expect(
            find.descendant(of: line, matching: find.text('0 Tokens')),
            findsOneWidget,
          );
        } else {
          expect(find.text('新增输入'), findsNothing);
        }
      }
      final [header, values] = usageTable([saved]).split('\r\n');
      expect(
        values.split('\t')[header.split('\t').indexOf('新增输入')],
        measured ? '0' : '',
      );
      expect(saved.data['fresh'], measured ? 0 : null);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('部分计量与部分计价分别标注，保留实报零元和完全缺失', (tester) async {
    final ledger = Ledger(_Storage())
      ..rows = [
        RecordRow({
          ..._request('2'),
          'out': null,
          'total': null,
          'state': '失败',
        }),
        RecordRow(_request('1', cost: 0)),
      ];
    await tester.pumpWidget(_reply(ledger));
    expect(find.text('150 tokens'), findsOneWidget);
    await tester.tap(find.text(r'$0.0000'));
    await tester.pumpAndSettle();
    expect(find.text(r'$0.0000'), findsNWidgets(3));

    expect(find.text('实报 1 · 计价 0 · 未知 1'), findsNothing);
    await _requests(tester);
    expect(find.text('— Tokens'), findsNothing);
    final failed = _requestButton(2);
    expect(
      find.descendant(of: failed, matching: find.text('2 · sample · 失败')),
      findsOneWidget,
    );
    expect(find.descendant(of: failed, matching: find.text('—')), findsNothing);
  });

  testWidgets('未知命中隐藏分项，实报零次仍列完整算式', (tester) async {
    for (final cache in [null, 0]) {
      final row = RecordRow({
        ..._request('1'),
        'cache': cache,
      }, pricing: const UsagePricing(manual: [8, 40, .4]));
      expect(row.cost, isNotNull);
      final ledger = Ledger(_Storage())..rows = [row];
      await tester.pumpWidget(_reply(ledger));
      await tester.tap(find.text(r'$0.0028'));
      await tester.pumpAndSettle();
      if (cache == null) {
        expect(find.text('缓存命中'), findsNothing);
      } else {
        final line = find
            .ancestor(of: find.text('缓存命中'), matching: find.byType(Wrap))
            .first;
        expect(
          find.descendant(of: line, matching: find.text(r'$0.000000')),
          findsOneWidget,
        );
      }
      expect(
        find.text(r'0 Tokens × $0.4 ÷ 1,000,000 Tokens'),
        cache == null ? findsNothing : findsOneWidget,
      );
      expect(find.textContaining('— ×'), findsNothing);
      expect(
        find.textContaining(r'100 Tokens × $8 ÷ 1,000,000 Tokens'),
        findsOneWidget,
      );
      expect(
        find.textContaining('按未命中计'),
        cache == null ? findsOneWidget : findsNothing,
      );
      expect(find.text(r'50 Tokens × $40 ÷ 1,000,000 Tokens'), findsOneWidget);
      expect(find.text(r'$0.0028'), findsNWidgets(3));
      expect(find.textContaining('笔 · 金额'), findsNothing);
      expect(find.textContaining('美元 / 百万 Tokens'), findsNothing);
      expect(find.textContaining('CC Switch'), findsNothing);
      expect(find.textContaining('未返回命中量'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('供应商实报零元保留，缓存和写入计入分项计价', (tester) async {
    final ledger = Ledger(_Storage())
      ..rows = [
        RecordRow({
          ..._request('1', cost: 0),
          'fresh': 30,
          'write': 10,
        }, pricing: const UsagePricing(manual: [8, 40, .4])),
      ];
    await tester.pumpWidget(_reply(ledger));
    await tester.tap(find.text(r'$0.0000'));
    await tester.pumpAndSettle();
    expect(find.text(r'$0.0000'), findsNWidgets(3));
    expect(find.text('实报合计（美元）'), findsOneWidget);
    expect(find.text(r'10 Tokens × $8 ÷ 1,000,000 Tokens'), findsOneWidget);
    expect(
      find.text(r'按新增输入反推 60 Tokens × $0.4 ÷ 1,000,000 Tokens'),
      findsOneWidget,
    );
    expect(find.text(r'$0.000024'), findsOneWidget);
  });

  testWidgets('独立写入价只在有写入量时列算式，实报零次也有效', (tester) async {
    for (final write in [null, 0]) {
      final row = RecordRow({
        ..._request('1'),
        'cache': 60,
        'write': write,
      }, pricing: const UsagePricing(manual: [8, 40, .4, 10]));
      expect(row.cost, isNotNull);
      final ledger = Ledger(_Storage())..rows = [row];
      await tester.pumpWidget(_reply(ledger));
      await tester.tap(find.text(r'$0.002344'));
      await tester.pumpAndSettle();
      expect(
        find.text(r'0 Tokens × $10 ÷ 1,000,000 Tokens'),
        write == null ? findsNothing : findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('分支复制了轮次与回答 ID 仍只显示本会话的用量', (tester) async {
    final original = Thread('https://example.invalid');
    final turn = Turn('问题', 'sample')..answer = '回答';
    original.turns.add(turn);
    final branch = original.branchFrom(0);
    final ledger = Ledger(_Storage());
    for (final (thread, count) in [(original, 200), (branch, 150)]) {
      ledger.rows.add(
        RecordRow({
          ..._request(thread.id, tokens: count),
          'sessionId': thread.id,
          'turnId': turn.id,
          'attemptId': turn.current.id,
        }),
      );
    }
    await tester.pumpWidget(
      TestPage(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Exchange(
              branch.turns.single,
              false,
              null,
              thread: branch,
              ledger: ledger,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('150 tokens'), findsOneWidget);
    expect(find.textContaining('350 tokens'), findsNothing);
  });

  testWidgets('逐层返回时保留请求明细和原回答的阅读位置', (tester) async {
    final ledger = Ledger(_Storage())
      ..rows = List.generate(25, (i) => RecordRow(_request('${25 - i}')));
    final scroll = ScrollController(initialScrollOffset: 800);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      TestPage(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              const SizedBox(height: 900),
              ReplyUsage(
                actionsBuilder: _actions,
                ledger: ledger,
                turnId: 'turn',
                attemptId: 'attempt',
              ),
              const SizedBox(height: 900),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('3.8k tokens'));
    await tester.pumpAndSettle();
    await _requests(tester);
    final entry = find.text('20 · sample · 成功');
    await tester.scrollUntilVisible(
      entry,
      240,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    final position = tester.getTopLeft(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭请求详情'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(entry), position);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(scroll.offset, 800);
  });

  testWidgets('请求详情单列缓存写入，已知零和缺少记录不混用', (tester) async {
    for (final write in [null, 0]) {
      final row = RecordRow({
        ..._request('1'),
        'cache': 60,
        'write': write,
      }, pricing: const UsagePricing(manual: [8, 40, .4, 10]));
      await tester.pumpWidget(TestPage(home: RequestPage(row)));
      await tester.scrollUntilVisible(
        find.text('总金额'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('缓存写入金额'),
        write == null ? findsNothing : findsOneWidget,
      );
      expect(
        find.text(r'0 Tokens × $10 ÷ 1,000,000 Tokens'),
        write == null ? findsNothing : findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('查看计算过程')), findsNothing);
    }
  });

  testWidgets('统计只列总成本，分组保留合计输入，单次请求拆分写入费用', (tester) async {
    final ledger = Ledger(_Storage());
    final row = RecordRow({
      ..._request('1'),
      'cache': 60,
      'write': 10,
    }, pricing: const UsagePricing(manual: [8, 40, 0.4, 10]));
    expect(row.cost, isNotNull);
    ledger.rows.add(row);
    for (final screen in [Stats(ledger), RequestPage(row)]) {
      await tester.pumpWidget(TestPage(home: screen));
      await tester.pumpAndSettle();
      if (screen is Stats) {
        expect(find.text('总成本'), findsOneWidget);
        expect(find.text('新增输入金额'), findsNothing);
        expect(find.text('总金额'), findsNothing);
        expect(find.textContaining('峰值'), findsNothing);
        await tester.tap(find.text('供应商').last);
        await tester.pumpAndSettle();
      }
      if (screen is RequestPage) {
        await tester.scrollUntilVisible(
          find.text('总金额'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }
      final labels = [
        '新增输入金额',
        '缓存命中金额',
        if (screen is RequestPage) '缓存写入金额',
        '输出金额',
        '总金额',
      ];
      final positions = labels
          .map((label) => tester.getTopLeft(find.text(label)).dy)
          .toList();
      expect(positions, orderedEquals(positions.toList()..sort()));
      for (final amount in [
        if (screen is RequestPage) ...[
          r'$0.000240',
          r'$0.000100',
        ] else
          r'$0.000340',
        r'$0.000024',
        r'$0.002000',
        r'$0.002364',
      ]) {
        final inOverview = screen is Stats && amount == r'$0.002364';
        expect(find.textContaining(amount), findsNWidgets(inOverview ? 2 : 1));
      }
      if (screen is RequestPage) {
        expect(find.text(r'30 Tokens × $8 ÷ 1,000,000 Tokens'), findsOneWidget);
        expect(
          find.text(r'10 Tokens × $10 ÷ 1,000,000 Tokens'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('usage-popup')), findsNothing);
      }
    }
  });

  for (final size in Viewports.all) {
    testWidgets('回答显示汇总与分项，会话保留最近请求与预算 $size', (tester) async {
      tester.useViewport(size);
      final storage = _Storage();
      final ledger = Ledger(storage);
      final loading = ledger.load();
      tester.useAccessibility(
        scale: size == Viewports.mobile ? 2 : 1,
        disableAnimations: true,
      );
      await tester.pumpWidget(
        TestPage(
          dark: size == Viewports.mobile,

          home: Scaffold(
            body: ListView(
              children: [
                ReplyUsage(
                  actionsBuilder: _actions,
                  ledger: ledger,
                  turnId: 'turn',
                  attemptId: 'attempt',
                ),
                SessionUsage(ledger: ledger, sessionId: 'session'),
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showBudgetSettings(context, ledger),
                    child: const Text('预算'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      storage.reading.complete([
        _request('2', cost: 0),
        _request('1', tokens: 200),
      ]);
      await loading;
      await tester.pumpAndSettle();
      expect(find.text('会话 350 Tokens'), findsOneWidget);
      expect(find.text('350 tokens'), findsOneWidget);
      await tester.tap(find.text('350 tokens'));
      await tester.pumpAndSettle();
      final panelContext = tester.element(find.text('350 Tokens'));
      expect(MediaQuery.disableAnimationsOf(panelContext), isTrue);
      expect(
        MediaQuery.textScalerOf(panelContext).scale(16),
        size == Viewports.mobile ? 32 : 16,
      );
      expect(find.text('最近一次请求'), findsNothing);

      expect(find.text('250 Tokens'), findsOneWidget);
      expect(find.text('新增输入'), findsNothing);
      expect(find.text('请求明细'), findsNothing);
      await _requests(tester);
      final unpriced = find.text('1 · sample · 成功');
      await tester.ensureVisible(unpriced);
      await tester.pumpAndSettle();
      final target = _requestButton(1);
      expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(unpriced);
      await tester.pumpAndSettle();
      expect(find.text('请求详情'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('会话 350 Tokens'));
      await tester.pumpAndSettle();
      expect(find.text('上下文 150 / 1,000 · 15.0%'), findsOneWidget);
      expect(find.textContaining('实报 1 · 计价 0 · 未知 1'), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('150 Tokens ·'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('sample · 成功').first);
      await tester.pumpAndSettle();
      expect(find.text('请求详情'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭请求详情'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('预算'));
      await tester.pumpAndSettle();
      addTearDown(tester.view.resetViewInsets);
      tester.view.viewInsets = FakeViewPadding(
        bottom: size.width > 500 ? 220 : 300,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(LumaField).first, '-1');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(storage.saved, isNull);
      await tester.enterText(find.byType(LumaField).first, '0.2');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(storage.saved, {'turn': .2, 'session': null});
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Statistics updates after async read and reports invalid entries',
    (tester) async {
      final storage = _Storage();
      final ledger = Ledger(storage);
      final loading = ledger.load();
      await tester.pumpWidget(TestPage(home: Stats(ledger)));
      storage.reading.complete([
        _request('1'),
        {'id': 'oops'},
      ]);
      await loading;
      await tester.pumpAndSettle();
      expect(find.textContaining('跳过 1 条'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('sample'), 120);
      expect(find.text('sample'), findsOneWidget);
    },
  );
}
