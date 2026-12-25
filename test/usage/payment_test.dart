import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

void main() {
  Gateway restored(Gateway g) => parseConfig(Book([g]).toJson()).active;
  RecordRow request(Gateway g, double amount) =>
      (Meter(g, false)..raw({'cost_usd': amount})).finish('成功');
  test('汇率 1 和折扣 0.11 直接作用于完整美元金额', () {
    const g = Gateway(
      cnyEnabled: true,
      cnyExchangeRate: 1,
      paymentMultiplier: 0.11,
    );
    expect(Totals([request(g, 0.000634)]).cost, '¥0.00006974');
    expect(Totals([request(g, 0.0006342)]).cost, '¥0.000069762');
  });
  test('截图中的美元金额先按汇率换算，再乘支付倍率', () {
    final g = restored(
      Gateway.from({
        ...const Gateway().toJson(),
        'cnyEnabled': true,
        'cnyExchangeRate': 7.2,
        'paymentMultiplier': 0.11,
      }),
    );
    final row = RecordRow.restore(
      request(g, 0.0006329).data,
      pricing: UsagePricing.forGateway(g),
    )!;
    expect(Totals([row]).cost, '¥0.0005012568');
  });
  test('当前供应商分别配置换算，美元预算金额不变', () {
    const enabled = Gateway(
      cnyEnabled: true,
      cnyExchangeRate: 7.2,
      paymentMultiplier: 0.11,
    );
    final off = restored(
      Gateway.from({...enabled.toJson(), 'cnyEnabled': false}),
    );
    expect(off.paymentMultiplier, 0.11);
    expect(off.cnyEnabled, isFalse);
    expect(const Gateway().cnyEnabled, isFalse);
    final old = RecordRow.restore(
      request(restored(enabled), 1).data,
      pricing: UsagePricing.forGateway(enabled),
    )!;
    final next = request(
      const Gateway(
        cnyEnabled: true,
        cnyExchangeRate: 7.0,
        paymentMultiplier: 0.15,
      ),
      2,
    );
    final raw = request(off, 3);
    expect(raw.cnyPerUsd, isNull);
    expect(Totals([old, next]).cost, '¥2.892');
    final mixed = Totals([old, next, raw]);
    expect(mixed.cost, r'¥2.892 · $3.00');
    expect(mixed.amount, 6);
    final table = usageTable([old, raw]).split('\r\n');
    expect(table[1], endsWith('\t7.2\t0.11\t0.792\t0.792'));
    expect(table[2], endsWith('\t\t'));
    expect(Totals([request(enabled, 0)]).cost, '¥0.00');
  });
  test('兼容旧配置中的每美元成本，不在日志中保存换算系数', () {
    final old = parseConfig({
      'items': [
        {...const Gateway().toJson(), 'cnyEnabled': true, 'cnyPerUsd': 0.11},
      ],
    }).active;
    expect(request(old, 1).paymentCny, 0.11);
    expect(request(old, 1).data, isNot(contains('cnyPerUsd')));
  });
  test('开启时拒绝空值、非数字、零和负数', () {
    for (final value in [null, '1', 0, -1, double.infinity, double.nan]) {
      for (final key in ['cnyExchangeRate', 'paymentMultiplier']) {
        expect(
          () => parseConfig({
            'items': [
              {
                ...const Gateway().toJson(),
                'cnyEnabled': true,
                'cnyExchangeRate': 7.2,
                'paymentMultiplier': 0.11,
                key: value,
              },
            ],
          }),
          throwsFormatException,
        );
      }
    }
  });
}
