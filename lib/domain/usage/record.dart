import '../../data.dart';
import '../../pricing.dart';
import 'breakdown.dart';
import 'native_usage.dart';

bool validRates(Object? rates) =>
    rates is List &&
    rates.length >= 3 &&
    rates.length <= 4 &&
    rates.every((value) => value is num && value.isFinite && value >= 0);

class RateSnapshot {
  final List<double>? rates;
  final String source;
  const RateSnapshot._(this.rates, this.source);
  factory RateSnapshot.forGateway(Gateway gateway) {
    final manual = gateway.rates[gateway.model];
    final rates = manual ?? Prices.instance.find(gateway.model);
    if (rates == null || !validRates(rates)) {
      return const RateSnapshot._(null, '未匹配');
    }
    return RateSnapshot._(
      List<double>.unmodifiable(rates),
      manual == null ? Prices.instance.origin : '手动',
    );
  }
}

class RecordRow {
  static final _requestId = RegExp(r'^[0-9]+$');
  final Json data;
  RecordRow(this.data);
  RecordRow.measured(this.data, ReferenceCharges charges)
    : _reference = charges {
    // The meter already captured and validated an immutable rate snapshot.
    if (cost == null && state != '进行中' && input != null && output != null) {
      _applyEstimate(charges);
    }
  }

  // A ledger entry is a request snapshot. Backfill is the only change to
  // its price inputs, and replaces the cached result with the new snapshot.
  ReferenceCharges? _reference;
  ReferenceCharges get reference => _reference ??= _charges(data['rates']);
  String get provider => data['provider'];
  String get name => data['name'] ?? provider;
  String get id => data['id'];
  String? get sessionId => data['sessionId'];
  String? get turnId => data['turnId'];
  String? get attemptId => data['attemptId'];
  bool get _assumedFresh =>
      cache == null &&
      data['inferredHit'] == null &&
      (data['cacheNote'] != null ||
          (input == 0 && data['fresh'] == 0 && cost != null && !billed));
  ReferenceCharges _charges(List? rates) => ReferenceCharges(
    inputTokens: input,
    outputTokens: output,
    cached: cache ?? data['inferredHit'],
    written: data['write'] ?? 0,
    // Legacy estimates also stored the assumed miss count in "fresh".
    // Never turn it back into a measured zero hit.
    uncached: _assumedFresh ? null : data['fresh'],
    conflict: data['cacheConflict'] == true,
    rates: validRates(rates)
        ? (rates is List<num> ? rates : rates!.cast<num>())
        : null,
  );

  CostBreakdown get breakdown =>
      CostBreakdown.request(charges: reference, total: cost, billed: billed);
  bool get cacheConsistent => reference.valid;

  // The ledger groups writes with fresh input. Split only for the formula
  // view, using the same native calculation and this request's rates.
  ({double? fresh, double? write}) get inputAmounts {
    final c = reference;
    if (data['write'] == null || !c.valid || !validRates(data['rates'])) {
      return (fresh: c.input, write: null);
    }
    double? part(int fresh, int written) => ReferenceCharges(
      inputTokens: fresh + written,
      outputTokens: 0,
      cached: 0,
      written: written,
      uncached: fresh,
      conflict: false,
      rates: (data['rates'] as List).cast<num>(),
    ).input;
    return (
      fresh: c.fresh == null ? null : part(c.fresh!, 0),
      write: part(0, c.written),
    );
  }

  bool get billed => data['billed'] == true;
  int? get window => data['contextWindow'];
  int? get duration => data['ms'];
  int? get firstToken => data['first'];
  int? get generationMs {
    final start = firstToken, end = duration;
    return start != null && end != null && end > start ? end - start : null;
  }

  double? get speed {
    final saved = (data['speed'] as num?)?.toDouble();
    if (saved != null) return saved;
    final ms = generationMs, tokens = output;
    return ms != null && tokens != null ? tokens * 1000.0 / ms : null;
  }

  // A malformed optional field must never crash statistics or backfill later.
  static RecordRow? restore(Object? raw) {
    if (raw is! Json) return null;
    for (final key in const ['id', 'model', 'provider', 'state']) {
      if (raw[key] is! String || (raw[key] as String).isEmpty) return null;
    }
    final time = raw['time'];
    if (time is! int ||
        time < 0 ||
        time > 8640000000000000 ||
        !_requestId.hasMatch(raw['id'])) {
      return null;
    }
    for (final key in const [
      'app',
      'name',
      'host',
      'returned',
      'protocol',
      'effort',
      'rateSource',
      'cacheNote',
      'responseId',
      'requestId',
      'sessionId',
      'turnId',
      'attemptId',
    ]) {
      if (raw[key] != null && raw[key] is! String) return null;
    }
    for (final key in const ['test', 'billed', 'cacheConflict']) {
      if (raw[key] != null && raw[key] is! bool) return null;
    }
    for (final key in const [
      'status',
      'in',
      'out',
      'cache',
      'total',
      'write',
      'fresh',
      'inferredHit',
      'ms',
      'first',
      'contextWindow',
    ]) {
      final value = raw[key];
      if (value != null && (value is! int || value < 0)) return null;
    }
    for (final key in const ['cost', 'ratio', 'speed']) {
      final value = raw[key];
      if (value != null && (value is! num || !value.isFinite || value < 0)) {
        return null;
      }
    }
    if (raw['rates'] != null && !validRates(raw['rates'])) return null;
    return RecordRow({...raw, if (raw['state'] == '进行中') 'state': '已中断'});
  }

  String get model => data['model'];
  String get state => data['state'];
  int? get input => data['in'];
  int? get output => data['out'];
  int? _subset(String key, int? total) {
    final n = data[key];
    return n is int && n >= 0 && total != null && n <= total ? n : null;
  }

  int? get toolInput => _subset('toolInput', input);
  int? get instructionInput => _subset('instructionInput', input);

  // Report a partition only if all three buckets reconcile with measured
  // input and hits. Cached writes are already included in measuredFresh.
  late final ({int instructions, int tools, int other})? freshParts =
      _partition();
  ({int instructions, int tools, int other})? _partition() {
    final total = input, hits = cache, fresh = measuredFresh;
    final i = instructionInput, t = toolInput;
    final ic = _subset('instructionCache', i), tc = _subset('toolCache', t);
    if (total == null ||
        hits == null ||
        fresh == null ||
        i == null ||
        t == null ||
        ic == null ||
        tc == null ||
        hits > total ||
        fresh != total - hits ||
        i > total - t ||
        ic > hits - tc) {
      return null;
    }
    final remaining = fresh - (i - ic) - (t - tc);
    if (remaining < 0) return null;
    return (instructions: i - ic, tools: t - tc, other: remaining);
  }

  int? get reasoningTokens => _subset('reasoningTokens', output);
  int? get cache => data['cache'];
  int? get measuredFresh =>
      _assumedFresh || !cacheConsistent ? null : data['fresh'];

  // A complete legacy pair is enough to recover the total. Use the same
  // checked sum as the meter and keep the original ledger fields intact.
  int? get total => data['total'] ?? _derivedTotal;
  late final int? _derivedTotal = _sumTokens();
  int? _sumTokens() {
    if (input == null || output == null) return null;
    final value = mergeUsage(
      null,
      raw: true,
      input: input,
      output: output,
      total: null,
      cache: null,
      fresh: null,
      written: null,
    ).total;
    return value < 0 ? null : value;
  }

  double? _positive(String key) {
    final value = data[key];
    return value is num && value.isFinite && value > 0
        ? value.toDouble()
        : null;
  }

  double? get cnyExchangeRate => _positive('cnyExchangeRate');
  double? get paymentMultiplier => _positive('paymentMultiplier');
  double? get cnyPerUsd {
    final rate = cnyExchangeRate, multiplier = paymentMultiplier;
    if (rate == null || multiplier == null) return _positive('cnyPerUsd');
    return rate * multiplier;
  }

  double? get paymentCny {
    final rate = cnyPerUsd, amount = cost;
    return rate == null || amount == null ? null : rate * amount;
  }

  double? get cost => (data['cost'] as num?)?.toDouble();
  DateTime get time => DateTime.fromMillisecondsSinceEpoch(data['time']);
  // Keep the gateway's raw counters unchanged even when cache data is absent.
  bool estimate({Book? book, bool historical = false}) {
    if (cost != null ||
        data['billed'] == true ||
        input == null ||
        output == null ||
        input! < 0 ||
        output! < 0 ||
        state == '进行中') {
      return false;
    }
    List? rates = data['rates'];
    String? source = data['rateSource'];
    if (rates == null) {
      final matches = book?.items.where(
        (g) =>
            g.provider == provider &&
            g.name == name &&
            Uri.tryParse(g.url)?.authority == data['host'] &&
            g.rates.containsKey(model),
      );
      if (matches != null && matches.length == 1) {
        rates = matches.first.rates[model];
        source = '手动';
      } else {
        rates = Prices.instance.find(model);
        source = Prices.instance.origin;
      }
    }
    if (rates == null || !validRates(rates)) return false;
    final charges = data['rates'] == null ? _charges(rates) : reference;
    if (!_applyEstimate(charges)) return false;
    data.addAll({
      'rates': List<num>.unmodifiable(rates),
      'rateSource': historical ? '历史补估 · ${source ?? "原单价"}' : source,
    });
    return true;
  }

  bool _applyEstimate(ReferenceCharges charges) {
    final amount = charges.estimate;
    if (amount == null) return false;
    _reference = charges;
    data['cost'] = amount;
    data['fresh'] = charges.fresh;
    if (cache == null) {
      final hit = charges.hit;
      if (input! > 0 || hit == null) {
        data['cacheNote'] = hit == null ? '未返回命中量，按未命中估算' : '按新增输入反推命中量';
      }
      if (hit != null) data['inferredHit'] = hit;
    }
    return true;
  }

  String get costNote {
    if (state == '进行中') return '正在等待用量';
    if (data['cacheConflict'] == true) return '缓存数据冲突，无法估算输入分项';
    if (cost != null) return data['cacheNote'] ?? '';
    if (input == null || output == null) return '缺少输入或输出用量';
    if (data['rates'] == null) return '未匹配模型单价';
    return '用量数据不完整或冲突';
  }
}
