import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

Meter _meter() => Meter(const Gateway(), false);

void main() {
  test('相同输入总量按每次实报命中计数，分项相加冲突不覆盖总命中', () {
    for (final (hit, attributed, fresh) in [(0, 0, 4193), (3773, 4096, 420)]) {
      final meter = _meter()
        ..raw({
          'input_tokens': 4193,
          'output_tokens': 714,
          'input_tokens_details': {
            'cached_tokens': hit,
            'cache_write_tokens': 0,
          },
          'attribution': {
            'request_fields': {
              'instructions': {
                'input_tokens': 4083,
                'cached_tokens': attributed,
              },
              'tools': {'input_tokens': 0, 'cached_tokens': 0},
            },
          },
        })
        ..usage({
          'inputTokens': 4193,
          'inputTokenDetails': {'cacheReadTokens': 0},
        });
      final row = RecordRow.restore(meter.finish('成功').data)!;
      expect((row.cache, row.measuredFresh, row.total), (hit, fresh, 4907));
      if (attributed > hit) expect(row.freshParts, isNull);
    }
  });
  test('指令与工具归因只展示可对账的新增部分，冲突时不改变账单', () {
    final row =
        (_meter()..raw({
              'input_tokens': 8821,
              'output_tokens': 260,
              'input_tokens_details': {
                'cached_tokens': 3712,
                'cache_write_tokens': 0,
              },
              'attribution': {
                'request_fields': {
                  'tools': {'input_tokens': 4624, 'cached_tokens': 3712},
                  'instructions': {'input_tokens': 4083, 'cached_tokens': 0},
                },
              },
            }))
            .finish('成功');
    expect(row.freshParts, (instructions: 4083, tools: 912, other: 114));
    for (final patch in [
      {'instructionCache': null},
      {'toolCache': -1},
      {'toolCache': 3713},
      {'instructionInput': 5000},
      {'cacheConflict': true},
      {'instructionCache': 1},
      {'toolCache': 3000},
    ]) {
      final restored = RecordRow.restore({...row.data, ...patch})!;
      expect(restored.freshParts, isNull);
      expect(restored.total, 9081);
    }
  });
  test('归因计数超出总量或缺失时仍保留原账，实报零不丢失', () {
    for (final value in [null, -1, 21, '10', 0]) {
      final meter = _meter()
        ..raw({
          'input_tokens': 20,
          'output_tokens': 10,
          'cost_usd': 0,
          'output_tokens_details': {'reasoning_tokens': value},
          'attribution': {
            'request_fields': {
              'tools': {'input_tokens': value},
            },
          },
        });
      final row = meter.finish('成功');
      expect(row.data['toolInput'], value == 0 ? 0 : null);
      expect(row.data['reasoningTokens'], value == 0 ? 0 : null);
      expect((row.total, row.cost, row.billed), (30, 0, true));
    }
  });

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
