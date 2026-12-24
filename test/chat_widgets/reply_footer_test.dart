import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/widgets/exchange.dart';
import 'package:luma_agent/meter.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_page.dart';
import '../support/fixtures.dart' show Memory;
import '../support/viewports.dart';

void main() {
  setUpMobileViewport();
  late Turn turn;
  late Ledger ledger;
  RecordRow row(String id, {int? output, int? first, int? ms, double? speed}) =>
      RecordRow({
        'id': id,
        'time': 123456,
        'provider': '自定义',
        'model': 'm',
        'turnId': turn.id,
        'attemptId': turn.current.id,
        'state': '成功',
        'total': 622,
        'out': output,
        'in': 622 - (output ?? 0),
        'first': first,
        'ms': ms,
        'speed': speed,
        'cost': .003171,
        'billed': true,
      });

  setUp(() {
    turn = Turn('提问', 'm')
      ..answer = '这是回答。'
      ..finish();
    ledger = Ledger(Memory());
    addTearDown(ledger.dispose);
  });

  Widget screen() => TestPage(
    home: Scaffold(
      body: ListView(
        children: [
          Exchange(turn, false, () {}, ledger: ledger, onBookmark: () {}),
        ],
      ),
    ),
  );

  for (final size in Viewports.all) {
    testWidgets('人民币回答仅在展开后显示原始扣费 $size', (w) async {
      w.useViewport(size);
      ledger.rows = [
        row('1', output: 170)
          ..data.addAll({
            'cnyExchangeRate': 7.2,
            'paymentMultiplier': 0.11,
            'cost': 0.04004,
            'rates': [1, 2, 0.5],
          }),
      ];
      await w.pumpWidget(screen());
      await w.tap(find.text('¥0.03171168'));
      await w.pumpAndSettle();
      expect(find.text('实际支付'), findsOneWidget);
      expect(find.textContaining(r'$'), findsNothing);
      final expand = find.text('展开计价与耗时明细');
      await w.ensureVisible(expand);
      await w.tap(expand);
      await w.pumpAndSettle();
      expect(
        find.textContaining(r'原始扣费 $0.04004 × 7.2 × 0.11 = ¥0.03171168'),
        findsOneWidget,
      );
    });
  }

  testWidgets('桌面回答操作水平与纵向紧凑，金额和速度打开同一用量面板', (w) async {
    w.useViewport(Viewports.desktop);
    ledger.rows = [row('1', output: 170, first: 200, ms: 1200, speed: 170)];
    await w.pumpWidget(screen());
    final copy = find.byTooltip('复制回复');
    final more = find.byTooltip('更多操作');
    final tokens = find.text('622 tokens');
    final money = find.text(r'$0.00317');
    expect(w.getCenter(more).dx - w.getCenter(copy).dx, lessThanOrEqualTo(120));
    expect(
      w.getCenter(tokens).dy - w.getCenter(copy).dy,
      inInclusiveRange(24, 30),
    );
    final speed = find.text('170.0 tok/s');
    expect(
      w.getCenter(find.text('1.2 s')).dx,
      greaterThan(w.getCenter(money).dx),
    );
    expect(w.getCenter(speed).dy, closeTo(w.getCenter(money).dy, 1));
    await w.tap(money);
    await w.pumpAndSettle();
    expect(find.text('本次回答用量'), findsOneWidget);
    expect(find.text('0.2 s'), findsOneWidget);
    expect(find.byKey(const ValueKey('usage-popup')), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(speed);
    await w.pumpAndSettle();
    expect(find.text('请求明细'), findsOneWidget);
    expect(find.text('452 Tokens'), findsOneWidget);
    expect(find.text('170 Tokens'), findsOneWidget);
    expect(find.text('新增输入'), findsNothing);
    await w.tap(find.text('展开计价与耗时明细'));
    await w.pumpAndSettle();
    expect(find.text('缓存命中'), findsOneWidget);
    expect(find.text('新增输入'), findsOneWidget);
    expect(find.text('首字后用时 1.0 s'), findsOneWidget);
    await w.ensureVisible(find.text('收起计价与耗时明细'));
    await w.tap(find.text('收起计价与耗时明细'));
    await w.pumpAndSettle();
    expect(find.text('新增输入'), findsNothing);
    expect(find.text('170 Tokens'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('回答栏按示例依次显示用量、金额、用时与速度，各标签独立打开同一明细', (w) async {
    w.useViewport(Viewports.desktop);
    ledger.rows = [
      RecordRow({
        ...row('1', output: 7500, ms: 176600, speed: 42.9).data,
        'total': 23104,
        'in': 15604,
        'cost': .3884,
      }),
    ];
    await w.pumpWidget(screen());
    final labels = ['23.1k tokens', r'$0.3884', '176.6 s', '42.9 tok/s'];
    final points = labels.map((text) => w.getCenter(find.text(text))).toList();
    for (var i = 1; i < points.length; i++) {
      expect(points[i].dx, greaterThan(points[i - 1].dx));
      expect(points[i].dy, closeTo(points.first.dy, 1));
    }
    for (final label in labels) {
      final button = find.widgetWithText(TextButton, label);
      expect(button, findsOneWidget);
      expect(
        w.getSize(button).width,
        closeTo(w.getSize(find.text(label)).width + 16, 1),
      );
      await w.tap(button);
      await w.pumpAndSettle();
      expect(find.text('本次回答用量'), findsOneWidget);
      expect(find.text('23,104 Tokens'), findsOneWidget);
      expect(find.text('176.6 s'), findsNWidgets(2));
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('用时累计所有请求，生成速度仅合并可计时的输出阶段', (w) async {
    ledger.rows = [
      row('1', output: 30, first: 120, ms: 1120, speed: 30),
      row('2', output: 400, ms: 25000),
      row('3', output: 180, first: 5000, ms: 8000, speed: 60),
    ];
    await w.pumpWidget(screen());
    expect(find.text('34.1 s'), findsOneWidget);
    expect(find.text('52.5 tok/s'), findsOneWidget);
    expect(find.text('1.9k tokens'), findsOneWidget);
    await w.tap(find.text('1.9k tokens'));
    await w.pumpAndSettle();
    expect(find.text('1,866 Tokens'), findsOneWidget);
    expect(find.text('34.1 s'), findsNWidgets(2));
    expect(find.text('52.5 Tokens/s'), findsOneWidget);
    await w.tap(find.text('请求明细'));
    await w.pumpAndSettle();
    expect(find.text('输出 30.0 Tokens/s'), findsOneWidget);
    expect(find.text('输出 — Tokens/s'), findsOneWidget);
    expect(find.text('用时 25.0 s'), findsOneWidget);
    expect(find.text('输出 60.0 Tokens/s'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('缺失速度和零值分开显示，兼容仅有历史速度或时间字段的记录', (w) async {
    for (final (entry, duration, expected) in [
      (row('1', output: 30, first: 200, ms: 200), '0.2 s', '— tok/s'),
      (row('2', output: 0, first: 200, ms: 450), '0.5 s', '0.0 tok/s'),
      (row('3', output: 170, speed: 19.8), '— s', '19.8 tok/s'),
      (row('4', output: 170, first: 120, ms: 2120), '2.1 s', '85.0 tok/s'),
      (row('5', ms: 0), '0.0 s', '— tok/s'),
      (row('6', ms: 25), '<0.1 s', '— tok/s'),
    ]) {
      ledger = Ledger(Memory())..rows = [entry];
      addTearDown(ledger.dispose);
      await w.pumpWidget(screen());
      expect(find.text(duration), findsOneWidget);
      expect(find.text(expected), findsOneWidget);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('缺少其中一笔计时不能把部分耗时当成总用时', (w) async {
    ledger.rows = [
      row('1', output: 50, first: 200, ms: 1200),
      row('2', output: 12),
    ];
    await w.pumpWidget(screen());
    expect(find.text('— s'), findsOneWidget);
    expect(find.text('50.0 tok/s'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('桌面窗口内的窄聊天栏按实际宽度分两行', (w) async {
    ledger.rows = [row('1', output: 170, first: 200, ms: 1200)];
    w.useViewport(Viewports.desktop);
    await w.pumpWidget(Center(child: SizedBox(width: 310, child: screen())));
    expect(
      w.getCenter(find.text('622 tokens')).dy,
      lessThan(w.getCenter(find.text('1.2 s')).dy),
    );
    expect(
      w.getCenter(find.text('170.0 tok/s')).dy,
      w.getCenter(find.text('1.2 s')).dy,
    );
    expect(w.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('触屏端保留标签热区，空间不足时成对换行', (w) async {
    w.useAccessibility(scale: 1.3);
    ledger.rows = [row('1', output: 170, first: 200, ms: 1200, speed: 170)];
    await w.pumpWidget(screen());
    expect(
      w.getSize(find.byTooltip('复制回复')).shortestSide,
      greaterThanOrEqualTo(44),
    );
    expect(
      w.getSize(find.widgetWithText(TextButton, '622 tokens')).height,
      greaterThanOrEqualTo(48),
    );
    expect(find.text('1.2 s'), findsOneWidget);
    expect(find.text('170.0 tok/s'), findsOneWidget);
    expect(
      w.getCenter(find.text('1.2 s')).dy,
      w.getCenter(find.text('170.0 tok/s')).dy,
    );
    expect(
      w.getCenter(find.text('622 tokens')).dy,
      lessThan(w.getCenter(find.text('1.2 s')).dy),
    );
    expect(w.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
