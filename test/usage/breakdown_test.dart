import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/api/native/anthropic.dart';
import 'package:luma_agent/infrastructure/api/native/gemini.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';

Gateway _gateway(
  String protocol, {
  List<double> rates = const [10, 20, 2, 15],
}) => Gateway(protocol: protocol, rates: {defaultModel: rates});
StreamState _stream(String protocol) =>
    StreamState(Meter(_gateway(protocol), false), ToolActivity((_) {}), 0);

const _usage = {
  'input_tokens': 1000,
  'output_tokens': 200,
  'input_tokens_details': {'cached_tokens': 800, 'cache_write_tokens': 100},
};

void _check(CostBreakdown b, {double? total = .0081}) {
  expect(b.input, closeTo(.0025, 1e-12));
  expect(b.cache, closeTo(.0016, 1e-12));
  expect(b.output, closeTo(.004, 1e-12));
  expect(b.total, total == null ? isNull : closeTo(total, 1e-12));
  expect(b.hasWrites, isTrue);
}

void main() {
  for (final protocol in ['gemini', 'anthropic']) {
    test('$protocol invalid raw cache is a conflict, not a zero hit', () {
      final state = _stream(protocol);
      if (protocol == 'gemini') {
        observeGeminiEvent({
          'usageMetadata': {
            'promptTokenCount': 10,
            'candidatesTokenCount': 3,
            'cachedContentTokenCount': -1,
          },
        }, state);
      } else {
        observeAnthropicEvent({
          'type': 'message_delta',
          'usage': {
            'input_tokens': 10,
            'output_tokens': 3,
            'cache_read_input_tokens': -1,
          },
        }, state);
      }
      final row = state.meter.finish('成功');
      expect(row.data['cacheConflict'], isTrue);
      expect(row.cost, isNull);
      expect(row.breakdown.output, .000060);
    });
  }

  test('Gemini keeps a reported total only until counts change', () {
    final stream = _stream('gemini');
    void update(Json data) =>
        observeGeminiEvent({'usageMetadata': data}, stream);
    update({
      'promptTokenCount': 10,
      'candidatesTokenCount': 3,
      'totalTokenCount': 19,
    });
    update({'candidatesTokenCount': 3});
    expect(stream.meter.total, 19);
    update({'candidatesTokenCount': 4});
    expect(stream.meter.total, 14);
  });

  test(
    'Cache-only tail frames reduce the full-price input instead of losing the discount',
    () {
      final meter = Meter(_gateway('responses'), false)
        ..raw({'input_tokens': 1000, 'output_tokens': 200})
        ..raw({
          'input_tokens_details': {
            'cached_tokens': 800,
            'cache_write_tokens': 100,
          },
        });
      final row = meter.finish('成功');
      expect(row.cost, closeTo(.0081, 1e-12));
      expect(row.data['fresh'], 100);
      _check(row.breakdown);
    },
  );

  test(
    'Chat, Responses and AIMux agree on one inclusive input and repeated cumulative events',
    () {
      final chat = Meter(_gateway('chat'), false)
        ..raw({
          'prompt_tokens': 1000,
          'prompt_cache_hit_tokens': 800,
          'cache_creation_input_tokens': 100,
        })
        ..raw({'completion_tokens': 100})
        ..raw({'completion_tokens': 200})
        ..usage({'inputTokens': 9000, 'outputTokens': 5000});
      final responses = Meter(_gateway('responses'), false)
        ..raw(_usage)
        ..raw(_usage);
      final sdk = Meter(_gateway('chat'), false)
        ..usage({
          'inputTokens': 1000,
          'outputTokens': 200,
          'inputTokenDetails': {
            'cacheReadTokens': 800,
            'cacheWriteTokens': 100,
            'noCacheTokens': 100,
          },
        });
      for (final meter in [chat, responses, sdk]) {
        final row = meter.finish('成功');
        expect(row.total, 1200);
        expect(row.data['fresh'], 100);
        _check(row.breakdown);
        _check(RecordRow.restore(row.data, pricing: row.pricing)!.breakdown);
        expect(row.breakdown.hasEstimates, isTrue);
        expect(row.breakdown.partial, isFalse);
      }
    },
  );

  test(
    'Anthropic sums separate inputs once and Gemini does not add hits to prompt tokens',
    () {
      final claude = _stream('anthropic');
      observeAnthropicEvent({
        'type': 'message_start',
        'message': {
          'usage': {
            'input_tokens': 100,
            'output_tokens': 2,
            'cache_creation_input_tokens': 100,
            'cache_read_input_tokens': 800,
          },
        },
      }, claude);
      for (var i = 0; i < 2; i++) {
        observeAnthropicEvent({
          'type': 'message_delta',
          'usage': {'output_tokens': 200},
        }, claude);
      }
      final a = claude.meter.finish('成功');
      expect(a.total, 1200);
      _check(a.breakdown);

      final google = _stream('gemini');
      for (var i = 0; i < 2; i++) {
        observeGeminiEvent({
          'usageMetadata': {
            'promptTokenCount': 950,
            'cachedContentTokenCount': 800,
            'toolUsePromptTokenCount': 50,
            'candidatesTokenCount': 180,
            'thoughtsTokenCount': 20,
            'totalTokenCount': 1200,
          },
        }, google);
      }
      final b = google.meter.finish('成功');
      expect(b.total, 1200);
      expect(b.breakdown.input, closeTo(.002, 1e-12));
      expect(b.breakdown.cache, closeTo(.0016, 1e-12));
      expect(b.breakdown.output, closeTo(.004, 1e-12));
      expect(b.cost, closeTo(.0076, 1e-12));
    },
  );

  test(
    'Three rates fall back to ordinary input for writes and missing hits can be inferred',
    () {
      final meter = Meter(_gateway('chat', rates: [10, 20, 2]), false)
        ..raw({
          'prompt_tokens': 1000,
          'completion_tokens': 200,
          'prompt_cache_miss_tokens': 100,
          'cache_creation_input_tokens': 100,
        });
      final row = meter.finish('成功');
      expect(row.cache, isNull);
      expect(row.breakdown.input, closeTo(.002, 1e-12));
      expect(row.breakdown.cache, closeTo(.0016, 1e-12));
      expect(row.cost, closeTo(.0076, 1e-12));
      expect(Totals([row]).ratio, '—');
    },
  );

  test(
    'An explicit free or discounted bill wins without scaling the reference breakdown',
    () {
      for (final price in [0.0, .001]) {
        final meter = Meter(_gateway('responses'), false)
          ..raw({..._usage, 'cost_usd': price});
        final row = meter.finish('成功');
        _check(row.breakdown, total: price);
        _check(Totals([row]).breakdown, total: price);
        expect(row.breakdown.hasReported, isTrue);
        expect(row.breakdown.hasEstimates, isFalse);
      }
    },
  );

  test(
    'Partially priced records count known components separately and do not inflate the total',
    () {
      final full = (Meter(_gateway('chat'), false)..raw(_usage)).finish('成功');
      final partial = (Meter(
        _gateway('chat'),
        false,
      )..raw({'output_tokens': 200})).finish('失败');
      final unknown = (Meter(
        const Gateway(model: 'missing-model'),
        false,
      )..raw({'cost_usd': .01})).finish('成功');
      expect(unknown.breakdown.input, isNull);
      expect(partial.breakdown.total, isNull);
      expect(partial.breakdown.input, isNull);
      final totals = Totals([full, partial, unknown]);
      final b = totals.breakdown;
      expect(b.partial, isTrue);
      expect(b.hasWrites, isTrue);
      expect(b.hasReported, isTrue);
      expect(b.hasEstimates, isTrue);
      expect(
        [b.count, b.inputCount, b.cacheCount, b.outputCount, b.totalCount],
        [3, 1, 1, 2, 2],
      );
      expect(b.input, closeTo(.0025, 1e-12));
      expect(b.cache, closeTo(.0016, 1e-12));
      expect(b.output, closeTo(.008, 1e-12));
      expect(b.total, closeTo(.0181, 1e-12));
      expect(b.total, totals.amount);
      expect(Totals([]).breakdown.total, isNull);
    },
  );

  test(
    'Negative or contradictory cache evidence stays unknown after repricing',
    () {
      for (final usage in [
        {'prompt_cache_hit_tokens': -2},
        {'prompt_cache_hit_tokens': 1200},
        {'prompt_cache_hit_tokens': 800, 'prompt_cache_miss_tokens': 300},
        {
          'prompt_cache_hit_tokens': 800,
          'prompt_tokens_details': {'cached_tokens': 0},
        },
      ]) {
        final meter = Meter(_gateway('chat'), false)
          ..raw({'prompt_tokens': 1000, 'completion_tokens': 200, ...usage});
        final row = meter.finish('成功');
        expect(row.cost, isNull);
        expect(row.breakdown.input, isNull);
        expect(row.breakdown.cache, isNull);
        expect(row.breakdown.output, closeTo(.004, 1e-12));
        final restored = RecordRow.restore(row.data, pricing: row.pricing)!;
        expect(restored.cost, isNull);
        expect(restored.breakdown.output, closeTo(.004, 1e-12));
      }
    },
  );

  test(
    'Missing cache estimate does not fabricate a zero cache observation',
    () {
      final row = (Meter(
        _gateway('chat'),
        false,
      )..raw({'input_tokens': 1000, 'output_tokens': 200})).finish('成功');
      expect(row.cost, closeTo(.014, 1e-12));
      expect(row.cache, isNull);
      expect(row.breakdown.cache, isNull);
      expect(row.costNote, contains('未命中'));
    },
  );

  test(
    'TSV uses the three reference estimates followed by the actual total',
    () {
      final row = (Meter(
        _gateway('responses'),
        false,
      )..raw({..._usage, 'cost_usd': 0})).finish('成功');
      final [headers, values] = usageTable([
        row,
      ]).split('\r\n').map((line) => line.split('\t')).toList();
      final index = headers.indexWhere((v) => v.startsWith('新增输入金额'));
      expect(index, greaterThanOrEqualTo(0));
      expect(headers[index + 1], startsWith('缓存命中金额'));
      expect(headers[index + 2], startsWith('输出金额'));
      expect(headers[index + 3], startsWith('总金额'));
      expect(values.skip(index).take(4).map(double.parse), [
        .0025,
        .0016,
        .004,
        0,
      ]);
    },
  );

  test(
    'Native adapters forward standalone reported free bills even with nonzero estimates',
    () {
      final claude = _stream('anthropic');
      observeAnthropicEvent({
        'type': 'message_delta',
        'usage': {'input_tokens': 200, 'output_tokens': 100},
      }, claude);
      observeAnthropicEvent({
        'type': 'message_delta',
        'usage': {'cost_usd': 0},
      }, claude);
      final gemini = _stream('gemini');
      observeGeminiEvent({
        'usageMetadata': {'promptTokenCount': 200, 'candidatesTokenCount': 100},
      }, gemini);
      observeGeminiEvent({
        'usageMetadata': {'cost_usd': 0},
      }, gemini);
      for (final stream in [claude, gemini]) {
        final b = stream.meter.finish('成功').breakdown;
        expect(b.total, 0);
        expect(b.hasReported, isTrue);
        expect(b.input, closeTo(.002, 1e-12));
        expect(b.output, closeTo(.002, 1e-12));
      }
    },
  );

  test('Invalid SDK cache data does not become an assumed full price', () {
    final meter = Meter(_gateway('responses'), false)
      ..usage({
        'inputTokens': 1000,
        'outputTokens': 200,
        'inputTokenDetails': {'cacheReadTokens': -1},
      });
    expect(meter.finish('成功').cost, isNull);
  });

  test('Contradictory cache counters do not skew observed hit ratios', () {
    final invalid =
        (Meter(_gateway('responses'), false)..raw({
              'input_tokens': 1000,
              'output_tokens': 200,
              'input_tokens_details': {'cached_tokens': 1100},
            }))
            .finish('成功');
    final valid = (Meter(
      _gateway('responses'),
      false,
    )..raw(_usage)).finish('成功');
    expect(invalid.data['fresh'], isNull);
    expect(invalid.data['ratio'], isNull);
    expect(Totals([valid, invalid]).ratio, '80.0%');
  });

  test('A later output counter replaces an obsolete cumulative total', () {
    final meter = Meter(_gateway('chat'), false)
      ..raw({'prompt_tokens': 10, 'completion_tokens': 2, 'total_tokens': 12})
      ..raw({'completion_tokens': 3});
    expect(meter.finish('成功').total, 13);
  });
}
