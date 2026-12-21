import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/domain/usage/trend.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/period.dart';
import 'package:luma_agent/stats.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

import '../widget_test.dart' show Memory;

RecordRow request(DateTime time, Map<String, dynamic> values) => RecordRow({
  'time': time.millisecondsSinceEpoch,
  'provider': 'A',
  'model': 'sample',
  'state': '成功',
  'status': 200,
  ...values,
});

Future<void> tap(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> showStats(WidgetTester tester, List<RecordRow> rows) async {
  await tester.pumpWidget(
    MaterialApp(theme: design(), home: Stats(Ledger(Memory())..rows = rows)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('时段分组标注用量不全，点时段标签能取消柱形筛选', (tester) async {
    final today = DateUtils.dateOnly(DateTime.now());
    await showStats(tester, [
      request(today, {'total': 22}),
      request(today, {}),
    ]);
    await tap(tester, find.byKey(ValueKey(today)));
    for (final label in ['供应商', '模型']) {
      await tap(tester, find.text(label).last);
      expect(find.textContaining('22（部分） Tokens'), findsOneWidget);
    }
    await tap(tester, find.byTooltip('取消时段筛选'));
    expect(find.byTooltip('上一时段'), findsNothing);
  });
  test('滚动 24 小时使用本地整点，首尾同一钟点分别计入各自日期', () {
    final end = DateTime(2026, 12, 18, 14, 27, 10);
    final start = DateTime(2026, 12, 17, 14, 27, 10);
    final scale = PeriodScale(const Period(-1), end.toUtc(), DateTime(2025));
    expect(scale.start, start);
    expect(scale.end, end);
    expect(scale.length, 25);
    final trend = UsageTrend(scale, [
      for (final time in [
        start.subtract(const Duration(milliseconds: 1)),
        start,
        DateTime(2026, 12, 17, 15),
        DateTime(2026, 12, 18, 13, 59, 59, 999),
        DateTime(2026, 12, 18, 14),
        end,
        end.add(const Duration(milliseconds: 1)),
      ])
        request(time, {}),
    ]);
    expect(trend.totals.count, 5);
    expect(trend.at(0).count, 1);
    expect(trend.at(1).count, 1);
    expect(trend.at(23).count, 1);
    expect(trend.at(24).count, 2);
    expect(scale.at(24), DateTime(2026, 12, 18, 14));
  });

  test('跨年按本地日期区分，补全溢出或输入不完整仍保留缺失', () {
    final start = DateTime(2025, 12, 31, 23, 59);
    final end = DateTime(2026);
    final scale = PeriodScale(
      Period(-2, start, end, false),
      DateTime(2027),
      start,
    );
    final trend = UsageTrend(scale, [
      request(start, {'in': 0x7fffffffffffffff, 'out': 1}),
      request(start, {'out': 3}),
      request(end, {'in': 2, 'out': 3, 'total': 0}),
    ]);
    expect(scale.length, 2);
    expect(trend.at(0).known, 0);
    expect(trend.at(1).known, 1);
    expect(trend.at(1).tokens, 0);
  });
  testWidgets('四项指标与柱图共享筛选，实报总量优先，缓存按有效输入加权', (tester) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final fallback = request(day, {'in': 300, 'out': 10, 'cache': 0});
    await showStats(tester, [
      request(day, {
        'in': 100,
        'out': 5,
        'cache': 60,
        'total': 110,
        'cost': .25,
        'billed': true,
      }),
      fallback,
      request(day, {
        'in': 40,
        'cache': 30,
        'cacheConflict': true,
        'provider': 'B',
        'model': 'second',
      }),
    ]);
    expect(find.text('420（部分）'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('总成本')).dy,
      tester.getTopLeft(find.text('缓存命中率')).dy,
    );
    expect(fallback.data['total'], isNull);
    expect(find.text('15.0%'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text(r'$0.2500（部分）'), findsOneWidget);
    await tap(tester, find.byKey(ValueKey(day)));
    expect(find.textContaining(r'总成本 $0.2500（部分）'), findsOneWidget);
    for (final (label, value) in [
      ('总请求数', '3'),
      ('真实消耗 Tokens', '420（部分）'),
      ('缓存命中率', '15.0%'),
    ]) {
      await tap(tester, find.text(label));
      expect(find.textContaining('$label $value'), findsOneWidget);
    }
    await tap(tester, find.byKey(const ValueKey('trigger-供应商')));
    await tap(tester, find.text('A'));
    expect(find.text('420'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.byTooltip('上一时段'), findsNothing);
    await tap(tester, find.byKey(ValueKey(day)));
    expect(find.textContaining('缓存命中率 15.0%'), findsOneWidget);
    expect(find.text('查看记录'), findsNothing);
    await tap(tester, find.text('sample').last);
    expect(find.text('请求详情'), findsOneWidget);
  });

  testWidgets('点柱子联动请求、供应商和模型，切换指标保留时段，再点同一柱恢复', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1050);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    await showStats(tester, [
      request(today, {'model': 'alpha', 'provider': 'Cloud A', 'total': 22}),
      request(yesterday, {'model': 'beta', 'provider': 'Cloud B', 'total': 11}),
    ]);
    await tap(tester, find.byKey(const ValueKey('trigger-日期')));
    await tap(tester, find.text('近 7 天'));
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    await tap(tester, find.byKey(ValueKey(today)));
    expect(find.text('beta'), findsNothing);
    expect(find.text('alpha'), findsOneWidget);
    await tap(tester, find.text('真实消耗 Tokens'));
    expect(find.text('33'), findsOneWidget);
    expect(find.text('真实消耗 Tokens 22'), findsOneWidget);
    expect(find.text('beta'), findsNothing);
    await tap(tester, find.text('供应商').last);
    expect(find.text('Cloud A'), findsOneWidget);
    expect(find.text('Cloud B'), findsNothing);
    await tap(tester, find.byTooltip('上一时段'));
    expect(find.text('Cloud A'), findsNothing);
    expect(find.text('Cloud B'), findsOneWidget);
    await tap(tester, find.text('模型').last);
    expect(find.text('alpha'), findsNothing);
    expect(find.text('beta'), findsOneWidget);
    await tap(tester, find.byTooltip('上一时段'));
    expect(find.text('暂无匹配记录'), findsOneWidget);
    expect(find.text('33'), findsOneWidget);
    await tap(tester, find.byTooltip('下一时段'));
    await tap(tester, find.byKey(ValueKey(yesterday)));
    expect(find.byTooltip('上一时段'), findsNothing);
    await tap(tester, find.text('请求日志'));
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
  });

  testWidgets('大字窄屏叠加模型、状态和状态码，记录刷新仍显示所选时段的新值', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final ledger = Ledger(Memory())
      ..rows = [
        request(day, {'id': '1', 'state': '失败', 'status': 429, 'total': 19}),
        request(day, {
          'id': '2',
          'state': '失败',
          'status': 429,
          'model': 'other',
          'total': 29,
        }),
        request(day, {'id': '3', 'state': '失败', 'status': 500, 'total': 39}),
        request(day, {'id': '4', 'state': '已停止', 'status': 429, 'total': 49}),
      ];
    await tester.pumpWidget(
      MaterialApp(
        theme: design(dark: true),
        home: MediaQuery(
          data: const MediaQueryData(
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: Stats(ledger),
        ),
      ),
    );
    final model = find.byKey(const ValueKey('trigger-模型'));
    final status = find.byKey(const ValueKey('trigger-状态与状态码'));
    await tap(tester, model);
    await tap(tester, find.text('sample').last);
    await tap(tester, status);
    await tap(tester, find.text('失败'));
    await tap(tester, status);
    await tap(tester, find.text('状态码'));
    await tap(tester, find.text('429'));
    expect(find.text('失败 · HTTP 429'), findsOneWidget);
    expect(
      tester.getTopLeft(model).dy,
      greaterThan(tester.getTopLeft(status).dy),
    );
    expect(find.text('19'), findsOneWidget);
    await tap(tester, find.text('真实消耗 Tokens'));
    await tap(tester, find.byKey(ValueKey(day)));
    expect(find.text('真实消耗 Tokens 19').hitTestable(), findsOneWidget);
    ledger.rows.first = request(day, {
      'id': '1',
      'state': '失败',
      'status': 429,
      'total': 71,
    });
    await ledger.load();
    await tester.pumpAndSettle();
    expect(find.text('真实消耗 Tokens 71'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义当天仍按天，确认原样草稿也切换到自定义', (tester) async {
    await showStats(tester, []);
    await tap(tester, find.byKey(const ValueKey('trigger-日期')));
    await tap(tester, find.text('自定义时间'));
    await tap(tester, find.text('确定'));
    expect(find.text('自定义'), findsOneWidget);
    expect(find.text('按天'), findsOneWidget);
    expect(find.text('暂无请求'), findsOneWidget);
  });

  testWidgets('长范围保留每天，柱图分清已知零与缺失，窄屏指标排成两行', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 812);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final first = DateTime(now.year, now.month, now.day - 35);
    await showStats(tester, [
      request(today, {
        'total': 0,
        'cost': 0,
        'billed': true,
        'in': 100,
        'cache': 0,
      }),
      request(yesterday, {'in': 100}),
      request(first, {'total': 42}),
    ]);
    double top(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(top('总成本'), top('总请求数'));
    expect(top('真实消耗 Tokens'), greaterThan(top('总请求数')));
    expect(top('真实消耗 Tokens'), top('缓存命中率'));
    await tap(tester, find.byKey(const ValueKey('trigger-日期')));
    await tap(tester, find.text('全部'));
    await tap(tester, find.byKey(ValueKey(today)));
    expect(find.textContaining(r'总成本 $0.0000'), findsOneWidget);
    await tap(tester, find.text('缓存命中率'));
    expect(find.textContaining('缓存命中率 0.0%'), findsOneWidget);
    await tap(tester, find.byKey(ValueKey(yesterday)));
    expect(find.textContaining('缓存命中率 —'), findsOneWidget);
    await tap(tester, find.text('真实消耗 Tokens'));
    expect(find.textContaining('真实消耗 Tokens —'), findsOneWidget);
    await tap(tester, find.byKey(ValueKey(today)));
    expect(find.textContaining('真实消耗 Tokens 0'), findsOneWidget);
    await tap(tester, find.byTooltip('上一时段'));
    expect(find.text('真实消耗 Tokens —'), findsOneWidget);
    await tap(tester, find.byTooltip('下一时段'));
    expect(find.text('真实消耗 Tokens 0'), findsOneWidget);
    await tap(tester, find.byTooltip('更早的日期'));
    expect(find.byTooltip('上一时段'), findsNothing);
    expect(find.text('sample'), findsNWidgets(3));
    await tap(tester, find.byKey(ValueKey(first)));
    expect(find.textContaining('真实消耗 Tokens 42'), findsOneWidget);
  });
}
