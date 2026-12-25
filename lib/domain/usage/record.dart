import '../../data.dart';
import '../../pricing.dart';
import 'breakdown.dart';
import 'native_usage.dart';

bool validRates(Object? rates) =>
    rates is List &&
    rates.length >= 3 &&
    rates.length <= 4 &&
    rates.every((value) => value is num && value.isFinite && value >= 0);

/// Active price and currency settings. This is deliberately separate
/// from the request event, which only stores observations.
class UsagePricing {
  final List<num>? manual;
  final double? exchangeRate, multiplier;
  const UsagePricing({this.manual, this.exchangeRate, this.multiplier});

  factory UsagePricing.forGateway(Gateway gateway, [String? model]) =>
      UsagePricing(
        manual: gateway.rates[model ?? gateway.model],
        exchangeRate: gateway.cnyEnabled ? gateway.cnyExchangeRate : null,
        multiplier: gateway.cnyEnabled ? gateway.paymentMultiplier : null,
      );

  List<num>? ratesFor(String model) {
    final selected = manual ?? Prices.instance.find(model);
    return validRates(selected) ? selected : null;
  }
}

enum AskPurpose {
  documentTitle('document_title');

  const AskPurpose(this.wire);
  final String wire;
}

class RecordRow {
  static final _requestId = RegExp(r'^[0-9]+$');
  final Json data;
  UsagePricing pricing;
  RecordRow(this.data, {this.pricing = const UsagePricing()});

  bool get isTitle =>
      data['purpose'] == AskPurpose.documentTitle.wire ||
      data['titleGeneration'] == true;
  bool get isAsk => data['mode'] == 'ask' || isTitle;

  List<num>? get rates => pricing.ratesFor(data['model'] ?? '');
  String get rateSource => rates == null
      ? '未匹配'
      : pricing.manual == null
      ? Prices.instance.origin
      : '手动';

  // Recalculate from the active catalogue. Request measurements remain in
  // the event and are never mutated by viewing or repricing history.
  ReferenceCharges? _reference;
  (num, num, num, num?)? _rates;
  ReferenceCharges get reference {
    final current = rates;
    final key = current == null
        ? null
        : (
            current[0],
            current[1],
            current[2],
            current.length == 4 ? current[3] : null,
          );
    if (_reference == null || _rates != key) {
      _reference = ReferenceCharges(
        inputTokens: input,
        outputTokens: output,
        cached: cache,
        written: data['write'] ?? 0,
        uncached: data['fresh'],
        conflict: data['cacheConflict'] == true,
        rates: current,
      );
      _rates = key;
    }
    return _reference!;
  }

  String get provider => data['provider'];
  String get name => data['name'] ?? provider;
  String get id => data['id'];
  String? get sessionId => data['sessionId'];
  String? get turnId => data['turnId'];
  String? get attemptId => data['attemptId'];
  CostBreakdown get breakdown =>
      CostBreakdown.request(charges: reference, total: cost, billed: billed);
  bool get cacheConsistent => reference.valid;

  // The ledger groups writes with fresh input. Split only for the formula
  // view, using the same native calculation and this request's rates.
  ({double? fresh, double? write}) get inputAmounts {
    final c = reference;
    final current = rates;
    if (data['write'] == null || !c.valid || current == null) {
      return (fresh: c.input, write: null);
    }
    double? part(int fresh, int written) => ReferenceCharges(
      inputTokens: fresh + written,
      outputTokens: 0,
      cached: 0,
      written: written,
      uncached: fresh,
      conflict: false,
      rates: current,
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

  // A malformed optional field must never crash statistics or budget checks.
  static RecordRow? restore(
    Object? raw, {
    UsagePricing pricing = const UsagePricing(),
  }) {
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
      'providerId',
      'responseId',
      'requestId',
      'sessionId',
      'turnId',
      'attemptId',
      'mode',
      'purpose',
    ]) {
      if (raw[key] != null && raw[key] is! String) return null;
    }
    for (final key in const [
      'test',
      'titleGeneration',
      'billed',
      'cacheConflict',
    ]) {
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
    if (raw['rates'] != null ||
        raw['rateSource'] != null ||
        raw['cacheNote'] != null ||
        raw['inferredHit'] != null ||
        (raw['billed'] == false && raw['cost'] != null)) {
      return null;
    }
    return RecordRow({
      ...raw,
      if (raw['state'] == '进行中') 'state': '已中断',
    }, pricing: pricing);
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
  int? get measuredFresh => !cacheConsistent
      ? null
      : data['fresh'] ?? (cache == null ? null : reference.fresh);

  // A complete input/output pair is enough to recover the total. Use the same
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

  double? _positive(double? value) =>
      value != null && value.isFinite && value > 0 ? value : null;
  double? get cnyExchangeRate => _positive(pricing.exchangeRate);
  double? get paymentMultiplier => _positive(pricing.multiplier);
  double? get cnyPerUsd {
    final rate = cnyExchangeRate, multiplier = paymentMultiplier;
    return rate == null || multiplier == null
        ? null
        : _positive(rate * multiplier);
  }

  double? get paymentCny {
    final rate = cnyPerUsd, amount = cost;
    return rate == null || amount == null ? null : rate * amount;
  }

  double? get cost {
    if (data['cost'] case final num value) return value.toDouble();
    if (billed || input == null || output == null || data['state'] == '进行中') {
      return null;
    }
    return reference.estimate;
  }

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(data['time']);

  String? get cacheNote {
    if (cache != null || reference.estimate == null) return null;
    return reference.hit == null ? '未返回命中量，按未命中计' : '按新增输入反推命中量';
  }

  String get costNote {
    if (state == '进行中') return '正在等待用量';
    if (data['cacheConflict'] == true) return '缓存数据冲突，无法计算输入分项';
    if (cost != null) return cacheNote ?? '';
    if (input == null || output == null) return '缺少输入或输出用量';
    if (rates == null) return '未匹配模型单价';
    return '用量数据不完整或冲突';
  }
}
