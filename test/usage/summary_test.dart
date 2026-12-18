import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/details.dart';
import 'package:luma_agent/features/usage/usage.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/stats.dart';
import 'package:luma_agent/style.dart';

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

void main() {
  testWidgets('统计、请求详情用同一顺序展示三项估算与总额', (tester) async {
    final ledger = Ledger(_Storage());
    final row = RecordRow({
      ..._request('1'),
      'rates': [8, 40, 0.4, 10],
      'cache': 60,
      'write': 10,
    });
    expect(row.estimate(), isTrue);
    ledger.rows.add(row);
    for (final screen in [Stats(ledger), RequestPage(row)]) {
      await tester.pumpWidget(MaterialApp(theme: design(), home: screen));
      await tester.pumpAndSettle();
      if (screen is RequestPage) {
        await tester.scrollUntilVisible(
          find.text('总金额'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }
      final labels = ['新增输入金额', '缓存命中金额', '输出金额', '总金额'];
      final positions = labels
          .map((label) => tester.getTopLeft(find.text(label)).dy)
          .toList();
      expect(positions, orderedEquals(positions.toList()..sort()));
      for (final amount in [
        r'$0.000340',
        r'$0.000024',
        r'$0.002000',
        r'$0.002364',
      ]) {
        expect(find.textContaining(amount), findsOneWidget);
      }
    }
  });

  for (final size in [
    const Size(320, 680),
    const Size(375, 812),
    const Size(844, 390),
  ]) {
    testWidgets(
      'Usage sheet separates cumulative tokens and latest context $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final storage = _Storage();
        final ledger = Ledger(storage);
        final loading = ledger.load();
        await tester.pumpWidget(
          MaterialApp(
            theme: design(dark: size.width != 375),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  ReplyUsage(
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
        expect(find.text('350 Tokens'), findsOneWidget);
        await tester.tap(find.text('350 Tokens'));
        await tester.pumpAndSettle();
        expect(find.text('上下文 150 / 1,000 · 15.0%'), findsOneWidget);
        expect(find.textContaining('实报 1 · 估算 0 · 未知 1'), findsOneWidget);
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
        await tester.enterText(find.byType(TextFormField).first, '-1');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(storage.saved, isNull);
        await tester.enterText(find.byType(TextFormField).first, '0.2');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(storage.saved, {'turn': .2, 'session': null});
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Statistics updates after async read and reports invalid entries',
    (tester) async {
      final storage = _Storage();
      final ledger = Ledger(storage);
      final loading = ledger.load();
      await tester.pumpWidget(MaterialApp(home: Stats(ledger)));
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
