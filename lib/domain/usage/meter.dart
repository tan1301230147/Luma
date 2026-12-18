import '../../data.dart';
import 'breakdown.dart';
import 'record.dart';

class Meter {
  final Gateway g;
  final bool test;
  final DateTime started = DateTime.now();
  final clock = Stopwatch()..start();
  int? first, status, written, fresh;
  String? responseId, requestId, returnedModel;

  int? input, output, cache, total;
  final String? sessionId, turnId, attemptId;
  final RateSnapshot _price;
  final String id = _nextId();
  static int _last = 0;
  static String _nextId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _last = now > _last ? now : _last + 1;
    return _last.toString();
  }

  Meter(this.g, this.test, {this.sessionId, this.turnId, this.attemptId})
    : _price = RateSnapshot.forGateway(g);
  bool observed = false;
  int? _rawTotal;
  double? billed;
  int? count(dynamic n) => n is int && n >= 0 ? n : null;
  bool _cacheConflict = false;

  // Multiple aliases are alternative reports of the same cumulative count.
  // A negative value or disagreement is not evidence of a zero hit.
  int? _cacheCounter(List<Object?> values) {
    int? result;
    for (final value in values) {
      if (value == null) continue;
      final current = count(value);
      if (current == null || (result != null && current != result)) {
        _cacheConflict = true;
      }
      result ??= current;
    }
    return result;
  }

  void raw(Map u) {
    final price =
        u['cost_usd'] ?? (g.provider == 'OpenRouter' ? u['cost'] : null);
    if (price is num && price.isFinite && price >= 0) billed = price.toDouble();
    final i = count(u['prompt_tokens'] ?? u['input_tokens']);
    final o = count(u['completion_tokens'] ?? u['output_tokens']);
    final sum = count(u['total_tokens']);
    final raw = u['prompt_tokens_details'] ?? u['input_tokens_details'];
    final details = raw is Map ? raw : null;
    final hit = _cacheCounter([
      details?['cached_tokens'],
      details?['cache_read_tokens'],
      u['prompt_cache_hit_tokens'],
      u['cache_read_input_tokens'],
      u['cached_tokens'],
    ]);
    final write = _cacheCounter([
      details?['cache_write_tokens'],
      details?['cache_creation_tokens'],
      u['cache_creation_input_tokens'],
      u['cache_write_tokens'],
    ]);
    final miss = _cacheCounter([u['prompt_cache_miss_tokens']]);
    if (i == null &&
        o == null &&
        sum == null &&
        hit == null &&
        write == null &&
        miss == null) {
      return;
    }
    // Raw usage may arrive over several events. Each counter is cumulative.
    // Drop SDK-derived counters once the first raw snapshot arrives.
    final changed =
        (i != null && input != null && i != input) ||
        (o != null && output != null && o != output);
    input = i ?? (observed ? input : null);
    output = o ?? (observed ? output : null);
    cache = hit ?? (observed ? cache : null);
    written = write ?? (observed ? written : null);
    fresh = miss ?? (observed ? fresh : null);
    _rawTotal = sum ?? (changed ? null : _rawTotal);
    total =
        _rawTotal ??
        (input == null || output == null ? null : input! + output!);
    observed = true;
  }

  void usage(Map u) {
    if (observed) return;
    input = count(u['inputTokens']) ?? input;
    output = count(u['outputTokens']) ?? output;
    total =
        count(u['totalTokens']) ??
        (input != null && output != null ? input! + output! : total);
    final details = u['inputTokenDetails'];
    if (details is Map) {
      cache = _cacheCounter([details['cacheReadTokens']]) ?? cache;
      written = _cacheCounter([details['cacheWriteTokens']]) ?? written;
      fresh = _cacheCounter([details['noCacheTokens']]) ?? fresh;
    }
    final raw = u['raw'];
    if (raw is Map) {
      written ??= _cacheCounter([raw['cache_creation_input_tokens']]);
    }
  }

  RecordRow finish(String state) {
    clock.stop();
    final valid =
        validCacheCounts(input, cache, written, fresh) && !_cacheConflict;
    final row = RecordRow({
      'app': 'Luma',
      'id': id,
      if (sessionId != null) 'sessionId': sessionId,
      if (turnId != null) 'turnId': turnId,
      if (attemptId != null) 'attemptId': attemptId,
      'contextWindow': g.contextWindow,
      'status': status,
      'requestId': requestId,
      'responseId': responseId,
      'returned': returnedModel,
      'host': Uri.parse(g.url).authority,
      'protocol': switch (g.protocol) {
        'anthropic' => 'Anthropic Messages',
        'gemini' => 'Gemini',
        'responses' => 'Responses',
        _ => 'Chat Completions',
      },
      'effort': test && g.persistent ? null : efforts[g.effort],
      'rateSource': _price.source,
      'rates': _price.rates,
      'write': written,
      if (!valid) 'cacheConflict': true,
      'fresh':
          fresh ??
          (!valid || input == null || cache == null
              ? null
              : input! - cache! - (written ?? 0)),
      'speed':
          first != null && clock.elapsedMilliseconds > first! && output != null
          ? output! * 1000 / (clock.elapsedMilliseconds - first!)
          : null,
      'ratio': valid && input != null && input! > 0 && cache != null
          ? cache! / input!
          : null,
      'name': g.name,
      'provider': g.provider,
      'model': g.model,
      'time': started.millisecondsSinceEpoch,
      'test': test,
      'state': state,
      'first': first,
      'ms': clock.elapsedMilliseconds,
      'in': input,
      'out': output,
      'cache': cache,
      'total': total,
      'cost': billed,
      'billed': billed != null,
    });
    if (_price.rates != null) row.estimate();
    return row;
  }
}
