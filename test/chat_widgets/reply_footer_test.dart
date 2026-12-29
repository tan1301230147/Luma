import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/luma_icons.dart';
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
          Exchange(
            turn,
            false,
            () {},
            ledger: ledger,
            onBranch: () {},
            onShare: () {},
          ),
        ],
      ),
    ),
  );

  testWidgets('多笔费用按原汇率和倍率分组，保留未换算美元', (w) async {
    ledger.rows = [
      row('1')
        ..pricing = const UsagePricing(exchangeRate: 7, multiplier: .5)
        ..data['cost'] = .01,
      row('2')
        ..pricing = const UsagePricing(exchangeRate: 7, multiplier: .5)
        ..data['cost'] = .02,
      row('3')
        ..pricing = const UsagePricing(exchangeRate: 6, multiplier: .2)
        ..data['cost'] = .03,
      row('4')..data['cost'] = .04,
    ];
    await w.pumpWidget(screen());
    await w.tap(find.text(r'¥0.141 · $0.0400'));
    await w.pumpAndSettle();
    expect(find.text(r'$0.0300 × 7 × 0.5 = ¥0.105'), findsOneWidget);
    expect(find.textContaining(r'$0.0300 × 6 × 0.2 = ¥0.036'), findsOneWidget);
    expect(find.text('未换算'), findsOneWidget);
    expect(find.text(r'$0.0400'), findsOneWidget);
  });

  for (final size in Viewports.all) {
    testWidgets('费用直接列出原始扣费、单价与换算 $size', (w) async {
      w.useViewport(size);
      ledger.rows = [
        row('1', output: 170)
          ..pricing = const UsagePricing(
            manual: [1, 2, 0.5],
            exchangeRate: 7.2,
            multiplier: 0.11,
          )
          ..data['cost'] = 0.04004,
      ];
      await w.pumpWidget(screen());
      await w.tap(find.text('¥0.03171168'));
      await w.pumpAndSettle();
      for (final label in ['新增输入', '输出', '汇率', '折扣倍率']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('请求明细'), findsNothing);
      expect(find.text('首字等待'), findsNothing);
      expect(
        find.textContaining(r'原始扣费 $0.04004 × 7.2 × 0.11 = ¥0.03171168'),
        findsOneWidget,
      );
    });
  }

  testWidgets('手机回复时间后显示耗时，人民币标签直接展示金额', (w) async {
    ledger.rows = [
      row('1', output: 170, ms: 2700, speed: 714.3)
        ..pricing = const UsagePricing(
          manual: [.78, 2.66, 0],
          exchangeRate: 1,
          multiplier: 1,
        )
        ..data.addAll({'total': 588, 'in': 418, 'billed': false, 'cost': null}),
    ];
    await w.pumpWidget(screen());
    final stamp = find
        .text(
          (turn.current.finishedAt ?? turn.current.time)
              .toLocal()
              .toString()
              .substring(11, 16),
        )
        .last;
    final duration = find.text('2.7 s');
    expect(w.getCenter(duration).dy, closeTo(w.getCenter(stamp).dy, 1));
    final dot = find.text(' · ');
    expect(w.getTopLeft(dot).dx, closeTo(w.getTopRight(stamp).dx, 1));
    expect(w.getTopLeft(duration).dx, closeTo(w.getTopRight(dot).dx, 1));
    expect(w.widget<Text>(duration).style, w.widget<Text>(stamp).style);
    expect(w.widget<Text>(duration).style!.fontSize, 12);
    expect(find.widgetWithText(TextButton, '2.7 s'), findsNothing);
    expect(
      w.getSize(find.widgetWithText(InkWell, '2.7 s')).shortestSide,
      greaterThanOrEqualTo(48),
    );
    expect(find.textContaining('≈'), findsNothing);
    expect(find.text('¥0.00077824'), findsOneWidget);
    expect(find.text('714.3 tok/s'), findsOneWidget);
    expect(
      w.getCenter(find.text('588 tokens')).dy,
      greaterThan(w.getCenter(duration).dy),
    );
    expect(w.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('桌面回答操作水平与纵向紧凑，金额和速度打开各自面板', (w) async {
    w.useViewport(Viewports.desktop);
    ledger.rows = [row('1', output: 170, first: 200, ms: 1200, speed: 170)];
    await w.pumpWidget(screen());
    final copy = find.byTooltip('复制回复');
    final more = find.byTooltip('更多操作');
    final tokens = find.text('622 tokens');
    final money = find.text(r'$0.003171');
    final copyIcon = find.descendant(
      of: copy,
      matching: find.byIcon(LumaIcons.copy),
    );
    expect(w.widget<Icon>(copyIcon).size, 18);
    expect(w.getCenter(more).dx - w.getCenter(copy).dx, closeTo(120, 1));
    final controls = [
      '复制回复',
      '分享',
      '沉浸阅读',
      '更多操作',
    ].map((label) => w.getCenter(find.byTooltip(label))).toList();
    for (var i = 1; i < controls.length; i++) {
      expect(controls[i].dy, closeTo(controls.first.dy, 1));
      expect(controls[i].dx - controls[i - 1].dx, closeTo(40, 1));
    }
    expect(
      w.getCenter(tokens).dy - w.getCenter(copy).dy,
      inInclusiveRange(34, 39),
    );
    final speed = find.text('170.0 tok/s');
    expect(
      w.getCenter(find.text('1.2 s')).dy,
      closeTo(w.getCenter(more).dy, 1),
    );
    expect(w.getCenter(speed).dy, closeTo(w.getCenter(money).dy, 1));
    expect(
      find.descendant(
        of: find.byTooltip('沉浸阅读'),
        matching: find.byIcon(LumaIcons.fullscreen),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: more, matching: find.byIcon(LumaIcons.moreVertical)),
      findsOneWidget,
    );
    await w.tap(money);
    await w.pumpAndSettle();
    expect(find.text('缓存写入'), findsNothing);
    expect(find.text('首字等待'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(speed);
    await w.pumpAndSettle();
    expect(find.text('首字后用时'), findsOneWidget);
    expect(find.text('1.0 s'), findsOneWidget);
    expect(find.text('新增输入'), findsNothing);
    expect(find.text('请求明细'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(tokens);
    await w.pumpAndSettle();
    expect(find.text('缓存命中'), findsNothing);
    expect(find.text('452 Tokens'), findsOneWidget);
    expect(find.text('首字等待'), findsNothing);
    expect(find.textContaining(r'$'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(more);
    await w.pumpAndSettle();
    for (final label in ['重新生成', '从此处分支', '请求明细']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('回答栏按示例在操作栏显示用时，下方依次显示用量、金额与速度，各标签独立打开对应明细', (w) async {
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
    final labels = ['23.1k tokens', r'$0.3884', '42.9 tok/s'];
    final points = labels.map((text) => w.getCenter(find.text(text))).toList();
    for (var i = 1; i < points.length; i++) {
      expect(points[i].dx, greaterThan(points[i - 1].dx));
      expect(points[i].dy, closeTo(points.first.dy, 1));
    }
    expect(w.getCenter(find.text('176.6 s')).dy, lessThan(points.first.dy));
    for (final label in ['176.6 s', ...labels]) {
      final isDuration = label == '176.6 s';
      final button = find.widgetWithText(
        isDuration ? InkWell : TextButton,
        label,
      );
      expect(button, findsOneWidget);
      expect(
        w.getSize(button).width,
        closeTo(w.getSize(find.text(label)).width + (isDuration ? 0 : 10), 1),
      );
      await w.tap(button);
      await w.pumpAndSettle();
      expect(find.text('请求明细'), findsNothing);
      expect(
        find.text(
          label == labels.first
              ? '23,104 Tokens'
              : label == labels[1]
              ? '实报合计（美元）'
              : '总用时',
        ),
        findsOneWidget,
      );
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
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(find.text('52.5 tok/s'));
    await w.pumpAndSettle();
    expect(find.text('52.5 Tokens/s'), findsOneWidget);
    expect(find.textContaining('210 Tokens ÷ 4.0 s'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tap(find.byTooltip('更多操作'));
    await w.pumpAndSettle();
    await w.tap(find.text('请求明细'));
    await w.pumpAndSettle();
    expect(find.text('输出 30.0 Tokens/s'), findsOneWidget);
    expect(find.text('输出 — Tokens/s'), findsNothing);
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
      expect(
        find.text(duration),
        duration.startsWith('—') ? findsNothing : findsOneWidget,
      );
      expect(
        find.text(expected),
        expected.startsWith('—') ? findsNothing : findsOneWidget,
      );
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('缺少其中一笔计时不能把部分耗时当成总用时', (w) async {
    ledger.rows = [
      row('1', output: 50, first: 200, ms: 1200),
      row('2', output: 12),
    ];
    await w.pumpWidget(screen());
    expect(find.text('— s'), findsNothing);
    expect(find.text('50.0 tok/s'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('桌面窄聊天栏用时随操作栏，速度按剩余空间换行', (w) async {
    ledger.rows = [row('1', output: 170, first: 200, ms: 1200)];
    w.useViewport(Viewports.desktop);
    await w.pumpWidget(Center(child: SizedBox(width: 310, child: screen())));
    expect(
      w.getCenter(find.text('622 tokens')).dy,
      greaterThan(w.getCenter(find.text('1.2 s')).dy),
    );
    expect(
      w.getCenter(find.text('170.0 tok/s')).dy,
      greaterThan(w.getCenter(find.text('622 tokens')).dy),
    );
    expect(w.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('触屏端保留标签热区，大字号时速度可独立换行', (w) async {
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
      w.getCenter(find.text('170.0 tok/s')).dy,
      greaterThan(w.getCenter(find.text('622 tokens')).dy),
    );
    expect(
      w.getCenter(find.text('622 tokens')).dy,
      greaterThan(w.getCenter(find.text('1.2 s')).dy),
    );
    expect(w.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
