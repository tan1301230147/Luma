import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

Meter _meter() => Meter(const Gateway(), false);

void main() {
  test('SDK snapshots retain missing counters and respect explicit zero', () {
    final meter = _meter()
      ..usage({
        'inputTokens': 10,
        'totalTokens': 30,
        'inputTokenDetails': {'cacheReadTokens': 4, 'noCacheTokens': 5},
        'raw': {'cache_creation_input_tokens': 1},
      })
      ..usage({'inputTokens': 11});
    expect((meter.input, meter.output, meter.total), (11, null, 30));
    expect((meter.cache, meter.written, meter.fresh), (4, 1, 5));
    meter.usage({
      'outputTokens': 2,
      'totalTokens': 50,
      'inputTokenDetails': {'cacheWriteTokens': 0},
      'raw': {'cache_creation_input_tokens': 7},
    });
    expect((meter.total, meter.written), (50, 0));
    meter.usage({'outputTokens': 3});
    expect((meter.input, meter.output, meter.total), (11, 3, 14));
  });

  test('Only a valid raw counter replaces the entire SDK snapshot', () {
    final meter = _meter()
      ..usage({
        'inputTokens': 10,
        'outputTokens': 2,
        'inputTokenDetails': {
          'cacheReadTokens': 4,
          'cacheWriteTokens': 1,
          'noCacheTokens': 5,
        },
      })
      ..raw({'input_tokens': -1, 'cost_usd': 0});
    expect((meter.observed, meter.billed, meter.total), (false, 0, 12));
    meter
      ..raw({'cached_tokens': 0})
      ..usage({'inputTokens': 99, 'outputTokens': 80});
    expect(meter.observed, isTrue);
    expect((meter.input, meter.output, meter.total), (null, null, null));
    expect((meter.cache, meter.written, meter.fresh), (0, null, null));
  });

  test('Raw totals survive repeated counts until a known value changes', () {
    final meter = _meter()
      ..raw({'total_tokens': 100, 'prompt_tokens': 10})
      ..raw({'completion_tokens': 2})
      ..raw({'input_tokens': 10, 'cached_tokens': 3});
    expect(meter.total, 100);
    meter.raw({'input_tokens': 9});
    expect((meter.total, meter.cache), (11, 3));
    meter.raw({'output_tokens': 4, 'total_tokens': 42});
    expect(meter.total, 42);
  });

  test('Overflow leaves inferred totals unknown without losing counters', () {
    const max = 0x7fffffffffffffff;
    final sdk = _meter()..usage({'inputTokens': max, 'outputTokens': 1});
    final raw = _meter()..raw({'input_tokens': max, 'output_tokens': 1});
    for (final meter in [sdk, raw]) {
      expect((meter.input, meter.output, meter.total), (max, 1, null));
    }
    raw.raw({'output_tokens': 0});
    expect(raw.total, max);
  });
}
