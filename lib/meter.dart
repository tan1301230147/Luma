import 'data.dart';
import 'pricing.dart';

class RecordRow {
  final Json data;
  RecordRow(this.data);
  String get provider => data['provider'];
  String get name => data['name'];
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
    if (rates == null ||
        rates.length < 3 ||
        rates.any((n) => n is! num || !n.isFinite || n < 0)) {
      return false;
    }
    final write = (data['write'] as int?) ?? 0;
    final reported = data['fresh'] as int?;
    final hit = cache ?? (reported == null ? 0 : input! - reported - write);
    final fresh = input! - hit - write;
    if (hit < 0 || write < 0 || fresh < 0) return false;
    final amount =
        (fresh * rates[0] +
            output! * rates[1] +
            hit * rates[2] +
            write * rates[rates.length > 3 ? 3 : 0]) /
        1000000;
    if (!amount.isFinite) return false;
    data.addAll({
      'rates': rates,
      'cost': amount,
      'fresh': fresh,
      'rateSource': historical ? '历史补估 · ${source ?? "原单价"}' : source,
      if (cache == null && input! > 0)
        'cacheNote': reported == null ? '未返回命中量，按未命中估算' : '按新增输入反推命中量',
      if (cache == null && reported != null) 'inferredHit': hit,
    });
    return true;
  }

  String get costNote {
    if (cost != null) return data['cacheNote'] ?? '';
    if (input == null || output == null) return '缺少输入或输出用量';
    if (data['rates'] == null) return '未匹配模型单价';
    return '用量数据不完整或冲突';
  }
}

class Meter {
  final Gateway g;
  final bool test;
  final DateTime started = DateTime.now();
  final clock = Stopwatch()..start();
  int? first, status, written, fresh;
  String? responseId, requestId, returnedModel;

  int? input, output, cache, total;
  Meter(this.g, this.test);
  bool observed = false;
  double? billed;
  int? count(dynamic n) => n is int && n >= 0 ? n : null;
  void raw(Map u) {
    final i = count(u['prompt_tokens'] ?? u['input_tokens']);
    final o = count(u['completion_tokens'] ?? u['output_tokens']);
    if (i == null && o == null && u['total_tokens'] == null) return;
    final details = u['prompt_tokens_details'] ?? u['input_tokens_details'];
    final hit = count(
      details?['cached_tokens'] ??
          u['prompt_cache_hit_tokens'] ??
          u['cache_read_input_tokens'],
    );
    final write = count(
      details?['cache_write_tokens'] ??
          details?['cache_creation_tokens'] ??
          u['cache_creation_input_tokens'] ??
          u['cache_write_tokens'],
    );
    input = i;
    output = o;
    cache = hit;
    written = write;
    fresh = count(u['prompt_cache_miss_tokens']);
    total = count(u['total_tokens']) ?? (i == null || o == null ? null : i + o);
    final price =
        u['cost_usd'] ?? (g.provider == 'OpenRouter' ? u['cost'] : null);
    if (price is num && price.isFinite && price >= 0) billed = price.toDouble();
    observed = true;
  }

  void usage(Map u) {
    if (observed) return;
    input = u['inputTokens'] ?? input;
    output = u['outputTokens'] ?? output;
    total =
        u['totalTokens'] ??
        (input != null && output != null ? input! + output! : total);
    cache = u['inputTokenDetails']?['cacheReadTokens'] ?? cache;
    written =
        u['inputTokenDetails']?['cacheWriteTokens'] ??
        u['raw']?['cache_creation_input_tokens'] ??
        written;
    fresh = u['inputTokenDetails']?['noCacheTokens'] ?? fresh;
  }

  RecordRow finish(String state) {
    clock.stop();
    final r = g.rates[g.model] ?? Prices.instance.find(g.model);
    return RecordRow({
      'app': 'Luma',
      'id': started.microsecondsSinceEpoch.toString(),
      'status': status,
      'requestId': requestId,
      'responseId': responseId,
      'returned': returnedModel,
      'host': Uri.parse(g.url).authority,
      'protocol': g.responses ? 'Responses' : 'Chat Completions',
      'effort': test && g.persistent ? null : efforts[g.effort],
      'rateSource': g.rates[g.model] != null
          ? '手动'
          : r == null
          ? '未匹配'
          : Prices.instance.origin,
      'rates': r,
      'write': written,
      'fresh':
          fresh ??
          (input == null || cache == null
              ? null
              : (input! - cache! - (written ?? 0)).clamp(0, input!)),
      'speed':
          first != null && clock.elapsedMilliseconds > first! && output != null
          ? output! * 1000 / (clock.elapsedMilliseconds - first!)
          : null,
      'ratio': input != null && input! > 0 && cache != null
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
    })..estimate();
  }
}

class Ledger {
  final Vault vault;
  List<RecordRow> rows = [];
  Ledger(this.vault);
  Future<void> load() async {
    rows = (await vault.loadRows()).map((j) {
      if (j['state'] == '进行中') j['state'] = '已中断';
      return RecordRow(j);
    }).toList();
  }

  // Compute the visible totals now, serialize file writes off the page's
  // navigation path. Clearing must never be followed by an older queued write.
  Future<void> _pending = Future.value();
  Future<int> fillMissing(Book book) {
    final changed = rows
        .where((r) => r.estimate(book: book, historical: true))
        .toList();
    final saved = _pending.then((_) async {
      var failed = 0;
      for (final r in changed) {
        try {
          await vault.putRow(r.data);
        } catch (_) {
          failed++;
        }
      }
      return failed;
    });
    _pending = saved.then<void>((_) {});
    return saved;
  }

  Future<void> add(RecordRow r) async {
    rows.removeWhere((old) => old.data['id'] == r.data['id']);
    rows.insert(0, r);
    await vault.putRow(r.data);
  }

  Future<void> clear() async {
    await _pending;
    await vault.clearRows();
    rows = [];
  }
}

class Totals {
  int count = 0,
      known = 0,
      priced = 0,
      tokens = 0,
      hits = 0,
      eligible = 0,
      output = 0,
      input = 0;
  double amount = 0;
  Totals(Iterable<RecordRow> records) {
    for (final r in records) {
      count++;
      if (r.total != null) {
        known++;
        tokens += r.total!;
      }
      input += r.input ?? 0;
      output += r.output ?? 0;
      if (r.cost != null) {
        priced++;
        amount += r.cost!;
      }
      if (r.input != null && r.cache != null) {
        eligible += r.input!;
        hits += r.cache!;
      }
    }
  }
  String get ratio =>
      eligible == 0 ? '—' : '${(hits * 100 / eligible).toStringAsFixed(1)}%';
  String get cost => priced == 0 ? '—' : money(amount);
}

String money(double n) => n == 0
    ? '\$0.00'
    : n < 0.000001
    ? '<\$0.000001'
    : '\$${n.toStringAsFixed(n < .01
          ? 6
          : n < 1
          ? 4
          : 2)}';
String digits(int? n) => n == null
    ? '—'
    : n.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      );
String compact(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(2)}M'
    : n >= 10000
    ? '${(n / 1000).toStringAsFixed(1)}K'
    : digits(n);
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
    'cost': '美元成本',
    'billed': '供应商提供成本',
    'rateSource': '费率来源',
    'cacheNote': '缓存估算说明',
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

  return [
    columns.values.join('\t'),
    for (final row in rows)
      columns.keys
          .map(
            (key) => cell(
              key == 'time' ? row.time.toIso8601String() : row.data[key],
            ),
          )
          .join('\t'),
  ].join('\r\n');
}
