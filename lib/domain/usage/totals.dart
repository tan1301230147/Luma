import '../provider/gateway.dart' show tokensPerK, tokensPerM;
import 'breakdown.dart';
import 'record.dart';

/// A reply can span tool calls and continuations. Only count output from
/// requests with a measured generation interval, excluding first-token waits.
double? replySpeed(List<RecordRow> rows) {
  if (rows.length == 1) return rows.single.speed;
  double tokens = 0, elapsed = 0;
  for (final row in rows) {
    final ms = row.generationMs, output = row.output;
    if (ms == null || output == null) continue;
    tokens += output;
    elapsed += ms;
  }
  return elapsed > 0 ? tokens * 1000 / elapsed : null;
}

class Totals {
  // Original USD stays independent of the display currency and budget.
  final breakdown = CostBreakdown();
  final cny = CostBreakdown();
  final unconverted = CostBreakdown();
  bool get hasCny => cny.count > 0;
  bool get mixed => hasCny && unconverted.count > 0;
  String payment(String Function(double) dollars) {
    final values = [
      if (cny.total case final value?) yuan(value),
      if (unconverted.total case final value?) dollars(value),
    ];
    return values.isEmpty ? '—' : values.join(' · ');
  }

  int count = 0,
      known = 0,
      elapsed = 0,
      measuredTimes = 0,
      reported = 0,
      measuredInputs = 0,
      measuredOutputs = 0,
      priced = 0,
      tokens = 0,
      hits = 0,
      eligible = 0,
      output = 0,
      input = 0;
  double get amount => breakdown.total ?? 0;
  bool _consistent = true;
  bool get hasDistribution =>
      tokens > 0 && _consistent && tokens == input + output;
  Totals(Iterable<RecordRow> records) {
    for (final r in records) {
      count++;
      final charges = r.breakdown;
      breakdown.add(charges);
      if (r.cnyPerUsd case final rate?) {
        cny.add(charges, multiplier: rate);
      } else {
        unconverted.add(charges);
      }
      if (r.duration != null) {
        elapsed += r.duration!;
        measuredTimes++;
      }
      if (r.total case final total?) {
        known++;
        tokens += total;
      }
      if (r.input != null || r.output != null || r.total != null) {
        _consistent &=
            r.input != null &&
            r.output != null &&
            r.total == r.input! + r.output!;
      }
      if (r.input != null) measuredInputs++;
      if (r.output != null) measuredOutputs++;
      input += r.input ?? 0;
      output += r.output ?? 0;
      if (r.cost != null) {
        priced++;
        if (r.billed) reported++;
      }
      if (r.input != null && r.cache != null && r.cacheConsistent) {
        eligible += r.input!;
        hits += r.cache!;
      }
    }
  }
  String get ratio =>
      eligible == 0 ? '—' : '${(hits * 100 / eligible).toStringAsFixed(1)}%';
  String get cost => payment(money);
  String get costSummary => priced == 0 ? '' : cost;
  String get tokensSummary => known == 0 ? '' : compact(tokens);
  String get inputSummary => measuredInputs == 0 ? '' : digits(input);
  String get outputSummary => measuredOutputs == 0 ? '' : digits(output);
  int? get duration => measuredTimes == count ? elapsed : null;
}

// Trim only padding. Tiny charges must stay distinguishable from zero.
String _decimal(double value, int places) {
  if (value > 0 && value < 1e-10) return value.toString();
  final text = value.toStringAsFixed(12);
  if (text.contains('e')) return text;
  final minLength = text.indexOf('.') + 1 + places;
  var end = text.length;
  while (end > minLength && text.codeUnitAt(end - 1) == 48) {
    end--;
  }
  return text.substring(0, end);
}

String yuan(double value) => '¥${_decimal(value, 2)}';
String dollars(double value, {int places = 4}) =>
    '\$${_decimal(value, places)}';
String money(double n) => dollars(
  n,
  places: n == 0 || n >= 1
      ? 2
      : n < .01
      ? 6
      : 4,
);

String digits(int? n) => n == null
    ? '—'
    : n.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      );
String compact(int n) {
  if (n < tokensPerK) return digits(n);
  final tenths = (n / (tokensPerK ~/ 10)).round();
  final millions = tenths >= 10 * tokensPerK;
  final value = millions
      ? (n / (tokensPerM ~/ 100)).round() / 100
      : tenths / 10;
  final number = value.toString().replaceFirst(RegExp(r'\.0$'), '');
  return '$number${millions ? 'M' : 'K'}';
}

String usageTable(List<RecordRow> rows) {
  const columns = {
    'time': '本机时间',
    'app': '应用',
    'provider': '供应商',
    'name': '供应商名称',
    'host': '主机',
    'model': '模型',
    'returned': '返回模型',
    'protocol': '协议',
    'effort': '推理强度',
    'test': '连接测试',
    'titleGeneration': '标题生成',
    'inputAmount': '新增输入金额（含写入，按单价计算 USD）',
    'cacheAmount': '缓存命中金额（按单价计算 USD）',
    'outputAmount': '输出金额（按单价计算 USD）',
    'cost': '总金额（USD）',
    'billed': '供应商提供成本',
    'rateSource': '费率来源',
    'cacheNote': '缓存计价说明',
    'cacheConflict': '缓存计数冲突',
    'rates': '百万单价 输入/输出/读/写',
    'in': '总输入',
    'fresh': '新增输入',
    'out': '输出',
    'cache': '缓存命中',
    'write': '缓存写入',
    'total': '总Tokens',
    'ratio': '命中率',
    'speed': '速度 Tokens/s',
    'first': '首字 ms',
    'ms': '总耗时 ms',
    'status': 'HTTP 状态码',
    'state': '请求状态',
    'requestId': '请求 ID',
    'responseId': '响应 ID',
    'id': '本机流水号',
    'sessionId': '会话 ID',
    'turnId': '轮次 ID',
    'attemptId': '回答版本 ID',
    'contextWindow': '上下文窗口',
    'toolInput': '输入中的工具定义',
    'reasoningTokens': '输出中的推理',
    'instructionFresh': '供应商指令新增输入',
    'toolFresh': '工具定义新增输入',
    'otherFresh': '其他新增输入',
    'cnyExchangeRate': '美元兑人民币汇率',
    'paymentMultiplier': '折扣倍率',
    'cnyPerUsd': '每美元额度成本（元）',
    'paymentCny': '换算金额（CNY）',
  };
  String cell(Object? v) {
    if (v == null) return '';
    if (v is List) return v.join('/');
    final s = v.toString().replaceAll(RegExp(r'[\r\n\t]+'), ' ');
    if (v is String && RegExp(r'^\s*[=+@-]|^\d{15,}$').hasMatch(s)) {
      return "'$s";
    }
    return s;
  }

  String line(RecordRow row) {
    final b = row.breakdown;
    return columns.keys
        .map(
          (key) => cell(switch (key) {
            'titleGeneration' => row.isTitle ? true : null,
            'time' => row.time.toIso8601String(),
            'inputAmount' => b.input,
            'cacheAmount' => b.cache,
            'outputAmount' => b.output,
            'cost' => b.total,
            'rateSource' => row.rateSource,
            'cacheNote' => row.cacheNote,
            'rates' => row.rates,
            'cnyExchangeRate' => row.cnyExchangeRate,
            'paymentMultiplier' => row.paymentMultiplier,
            'cnyPerUsd' => row.cnyPerUsd,
            'paymentCny' => row.paymentCny,
            'total' => row.total,
            'speed' => row.speed,
            'fresh' => row.measuredFresh,
            'toolInput' => row.toolInput,
            'reasoningTokens' => row.reasoningTokens,
            'instructionFresh' => row.freshParts?.instructions,
            'toolFresh' => row.freshParts?.tools,
            'otherFresh' => row.freshParts?.other,
            _ => row.data[key],
          }),
        )
        .join('\t');
  }

  return [
    columns.values.join('\t'),
    for (final row in rows) line(row),
  ].join('\r\n');
}
