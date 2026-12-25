import '../../data.dart';
import 'breakdown.dart';
import 'native_usage.dart';
import 'record.dart';

class Meter {
  final Gateway g;
  final bool test;
  final DateTime started = DateTime.now();
  final clock = Stopwatch()..start();
  int? first, status;
  String? responseId, requestId, returnedModel;

  NativeUsage? _usage;
  int? _toolInput, _reasoning, _instructionInput, _instructionCache, _toolCache;
  int? get input => count(_usage?.input);
  int? get output => count(_usage?.output);
  int? get cache => count(_usage?.cache);
  int? get written => count(_usage?.written);
  int? get fresh => count(_usage?.fresh);
  int? get total => count(_usage?.total);
  bool get observed => _usage?.observed == 1;

  final AskPurpose? askPurpose;
  final String? sessionId, turnId, attemptId;
  final String id = _nextId();
  static int _last = 0;
  static String _nextId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _last = now > _last ? now : _last + 1;
    return _last.toString();
  }

  Meter(
    this.g,
    this.test, {
    this.sessionId,
    this.turnId,
    this.attemptId,
    this.askPurpose,
  });
  double? billed;
  int? count(dynamic n) => n is int && n >= 0 ? n : null;
  bool _cacheConflict = false;
  int? cacheCount(Object? value) {
    final parsed = count(value);
    if (value != null && parsed == null) _cacheConflict = true;
    return parsed;
  }

  // Multiple aliases are alternative reports of the same cumulative count.
  // A negative value or disagreement is not evidence of a zero hit.
  int? _cacheCounter(List<Object?> values) {
    int? result;
    for (final value in values) {
      if (value == null) continue;
      final current = cacheCount(value);
      if (result != null && current != result) {
        _cacheConflict = true;
      }
      result ??= current;
    }
    return result;
  }

  void raw(Map u) {
    // Attribution is a subset of the cumulative counters, never a charge.
    if (u['attribution'] case {'request_fields': final Map fields}) {
      if (fields['tools'] case final Map tools) {
        _toolInput = count(tools['input_tokens']);
        _toolCache = count(tools['cached_tokens']);
      }
      if (fields['instructions'] case final Map instructions) {
        _instructionInput = count(instructions['input_tokens']);
        _instructionCache = count(instructions['cached_tokens']);
      }
    }
    if (u['output_tokens_details'] case {'reasoning_tokens': final n}) {
      _reasoning = count(n);
    }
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
    _usage = mergeUsage(
      _usage,
      raw: true,
      input: i,
      output: o,
      cache: hit,
      written: write,
      fresh: miss,
      total: sum,
    );
  }

  void usage(Map u) {
    if (observed) return;
    final details = u['inputTokenDetails'];
    int? hit, write, miss;
    if (details is Map) {
      hit = _cacheCounter([details['cacheReadTokens']]);
      write = _cacheCounter([details['cacheWriteTokens']]);
      miss = _cacheCounter([details['noCacheTokens']]);
    }
    final raw = u['raw'];
    if (write == null && written == null && raw is Map) {
      write = _cacheCounter([raw['cache_creation_input_tokens']]);
    }
    _usage = mergeUsage(
      _usage,
      raw: false,
      input: count(u['inputTokens']),
      output: count(u['outputTokens']),
      cache: hit,
      written: write,
      fresh: miss,
      total: count(u['totalTokens']),
    );
  }

  // Opaque IDs and model names are untrusted provider text. Never log
  // an arbitrary header value, attachment, URL, signature or reflected key.
  static final _identifier = RegExp(
    r'^[\p{L}\p{N}_][\p{L}\p{N}_./:@+-]{0,255}$',
    unicode: true,
  );
  static final _sensitive = RegExp(
    r'(?:authorization|cookie|api[-_]?key|signature|secret|password|token|credential|bearer|basic):|(?:^|[./:@+-])sk-[\w-]{6,}|://',
    caseSensitive: false,
  );
  String? _safeId(String? value) {
    if (value == null ||
        !_identifier.hasMatch(value) ||
        _sensitive.hasMatch(value) ||
        (g.key.isNotEmpty && value.contains(g.key))) {
      return null;
    }
    return value;
  }

  RecordRow finish(String state) {
    clock.stop();
    final charges = ReferenceCharges(
      inputTokens: input,
      outputTokens: output,
      cached: cache,
      written: written ?? 0,
      uncached: fresh,
      conflict: _cacheConflict,
      rates: null,
    );
    final valid = charges.valid;
    return RecordRow({
      'app': 'Luma',
      'id': id,
      if (sessionId != null) 'sessionId': sessionId,
      if (turnId != null) 'turnId': turnId,
      if (attemptId != null) 'attemptId': attemptId,
      'contextWindow': g.contextWindow,
      'status': status,
      'requestId': _safeId(requestId),
      'responseId': _safeId(responseId),
      'returned': _safeId(returnedModel),
      'host': Uri.parse(g.url).authority,
      'protocol': switch (g.protocol) {
        'anthropic' => 'Anthropic Messages',
        'gemini' => 'Gemini',
        'responses' => 'Responses',
        _ => 'Chat Completions',
      },
      'effort': test && g.persistent ? null : efforts[g.effort],
      'providerId': g.id,
      'write': written,
      if (!valid) 'cacheConflict': true,
      'fresh': fresh ?? (cache == null ? null : charges.fresh),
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
      if (askPurpose case final purpose?) ...{
        'mode': 'ask',
        'purpose': purpose.wire,
      },
      'state': state,
      'first': first,
      'ms': clock.elapsedMilliseconds,
      'in': input,
      'out': output,
      if (_toolInput != null && _toolInput! <= (input ?? -1))
        'toolInput': _toolInput,
      if (_instructionInput != null && _instructionInput! <= (input ?? -1))
        'instructionInput': _instructionInput,
      if (valid &&
          _toolCache != null &&
          _toolCache! <= (cache ?? -1) &&
          _toolCache! <= (_toolInput ?? -1))
        'toolCache': _toolCache,
      if (valid &&
          _instructionCache != null &&
          _instructionCache! <= (cache ?? -1) &&
          _instructionCache! <= (_instructionInput ?? -1))
        'instructionCache': _instructionCache,
      if (_reasoning != null && _reasoning! <= (output ?? -1))
        'reasoningTokens': _reasoning,
      'cache': cache,
      'total': total,
      if (billed != null) 'cost': billed,
      'billed': billed != null,
    }, pricing: UsagePricing.forGateway(g));
  }
}
