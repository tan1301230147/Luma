import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

void main() {
  const gateway = Gateway(
    rates: {
      defaultModel: [8, 40, 0.4, 10],
    },
  );

  test('A reported zero cost wins over nonzero model rates', () {
    final meter = Meter(gateway, false)
      ..raw({'input_tokens': 94, 'output_tokens': 157, 'cost_usd': 0});
    final row = meter.finish('成功');
    expect(row.cost, 0);
    expect(row.data['billed'], isTrue);
    expect(Totals([row]).priced, 1);
  });

  test('Conflicting cache counts leave the request unpriced', () {
    final meter = Meter(gateway, false)
      ..raw({
        'input_tokens': 10,
        'output_tokens': 2,
        'input_tokens_details': {'cached_tokens': 8, 'cache_write_tokens': 3},
      });
    final row = meter.finish('成功');
    expect(row.cost, isNull);
    expect(Totals([row]).priced, 0);
  });
}
