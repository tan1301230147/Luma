import '../../data.dart';
import '../../pricing.dart';
import 'breakdown.dart';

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
  final Json data;
  RecordRow(this.data);
  String get provider => data['provider'];
  String get name => data['name'] ?? provider;
  String get id => data['id'];
  String? get sessionId => data['sessionId'];
  String? get turnId => data['turnId'];
  String? get attemptId => data['attemptId'];
  ReferenceCharges _charges(List? rates) => ReferenceCharges(
    inputTokens: input,
    outputTokens: output,
    cached: cache ?? data['inferredHit'],
    written: data['write'] ?? 0,
    // Legacy estimates also stored the assumed miss count in "fresh".
    // Never turn it back into a measured zero hit.
    uncached:
        cache == null &&
            data['cacheNote'] != null &&
            data['inferredHit'] == null
        ? null
        : data['fresh'],
    conflict: data['cacheConflict'] == true,
    rates: validRates(rates) ? rates!.cast<num>() : null,
  );

  CostBreakdown get breakdown => CostBreakdown.request(
    charges: _charges(data['rates']),
    total: cost,
    billed: billed,
  );
  bool get cacheConsistent =>
      data['cacheConflict'] != true &&
      validCacheCounts(input, cache, data['write'], data['fresh']);
  bool get billed => data['billed'] == true;
  int? get window => data['contextWindow'];
  int? get duration => data['ms'];
  int? get firstToken => data['first'];
  double? get speed => (data['speed'] as num?)?.toDouble();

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
        !RegExp(r'^[0-9]+$').hasMatch(raw['id'])) {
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
  int? get cache => data['cache'];
  int? get total => data['total'];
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
    final charges = _charges(rates);
    final amount = charges.estimate;
    if (amount == null) return false;
    final hit = charges.hit;
    data.addAll({
      'rates': List<num>.unmodifiable(rates),
      'cost': amount,
      'fresh': charges.fresh,
      'rateSource': historical ? '历史补估 · ${source ?? "原单价"}' : source,
      if (cache == null && input! > 0)
        'cacheNote': hit == null ? '未返回命中量，按未命中估算' : '按新增输入反推命中量',
      if (cache == null && hit != null) 'inferredHit': hit,
    });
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
