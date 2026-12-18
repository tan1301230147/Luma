import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';

typedef Catalog = Map<String, List<double>>;

class Prices {
  static const raw =
      'https://raw.githubusercontent.com/farion1231/cc-switch/main/src-tauri/src/database/schema.rs';
  static const defaultPrefix = 'https://gh-proxy.com/';
  String prefix = defaultPrefix;
  String get mirror => '$prefix$raw';
  static String? normalize(String value) {
    final v = Uri.tryParse(value.trim());
    if (v == null ||
        v.scheme != 'https' ||
        v.host.isEmpty ||
        v.userInfo.isNotEmpty ||
        v.hasQuery ||
        v.hasFragment ||
        v.host.contains(' ')) {
      return null;
    }
    return '${v.toString().replaceFirst(RegExp(r'/+$'), '')}/';
  }

  static const api =
      'https://api.github.com/repos/farion1231/cc-switch/contents/src-tauri/src/database/schema.rs?ref=main';
  static final Prices instance = Prices();
  Catalog values = {};
  String origin = '内置 · CC Switch';
  DateTime? updated;
  List<double>? find(String id) {
    final key = id.trim().toLowerCase();
    return values[key] ?? values[key.split('/').last];
  }

  static Catalog parse(String src) {
    final start = RegExp(r'let\s+pricing_data\s*=\s*\[').firstMatch(src);
    if (start == null) throw const FormatException('缺少价格表');
    final end = src.indexOf('];', start.end);
    if (end < 0) throw const FormatException('价格表不完整');
    final body = src
        .substring(start.end, end)
        .replaceAll(RegExp(r'^\s*//.*', multiLine: true), '');
    final result = <String, List<double>>{};
    final pattern = RegExp(
      r'\(\s*"([^"]+)"\s*,\s*"[^"]*"(?:\s*,\s*"[^"]*"){4}\s*,?\s*\)',
    );
    final remainder = body.replaceAllMapped(pattern, (m) {
      final items = RegExp(
        r'"([^"]*)"',
      ).allMatches(m[0]!).map((e) => e[1]!).toList();
      final id = items.first.toLowerCase();
      if (id.length > 180 || result.containsKey(id)) {
        throw const FormatException('重复或无效的模型');
      }
      final prices = items.skip(2).map(double.parse).toList();
      if (prices.any((v) => !v.isFinite || v < 0 || v > 1000000)) {
        throw const FormatException('价格异常');
      }
      result[id] = prices;
      return '';
    });
    if (remainder.replaceAll(RegExp(r'[\s,]'), '').isNotEmpty ||
        result.length < 200 ||
        !result.containsKey('gpt-6.3-astra') ||
        !result.containsKey('gpt-6.2-sol')) {
      throw const FormatException('价格表结构已变化');
    }
    return result;
  }

  static Catalog decode(Map data) => data.map(
    (k, v) => MapEntry(
      (k as String).toLowerCase(),
      (v as List).map((e) => (e as num).toDouble()).toList(),
    ),
  );
  Future<void> load(Future<dynamic> Function(String) read) async {
    if (values.isEmpty) {
      values = decode(
        jsonDecode(await rootBundle.loadString('assets/prices.json')),
      );
    }
    try {
      prefix =
          normalize((await read('priceSource') as String?) ?? defaultPrefix) ??
          defaultPrefix;
      final cached = await read('prices');
      if (cached != null) {
        final table = decode(cached['values']);
        final stamp = DateTime.parse(cached['time']);
        final source = cached['origin'];
        if (source is String &&
            source.trim().isNotEmpty &&
            table.length >= 200 &&
            table.values.every(
              (r) => r.length == 4 && r.every((v) => v.isFinite && v >= 0),
            )) {
          values = table;
          origin = source;
          updated = stamp;
        }
      }
    } catch (_) {
      /* Damaged cache falls back to the bundled catalogue. */
    }
  }

  Future<Catalog> fetch(String address) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(Uri.parse(address));
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 9));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final bytes = BytesBuilder(copy: false);
      await for (final part in res.timeout(const Duration(seconds: 8))) {
        bytes.add(part);
        if (bytes.length > 2500000) throw const FormatException('文件过大');
      }
      var src = utf8.decode(bytes.takeBytes());
      if (address == api) {
        src = utf8.decode(
          base64.decode(
            (jsonDecode(src)['content'] as String).replaceAll(
              RegExp(r'\s'),
              '',
            ),
          ),
        );
      }
      return parse(src);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> sync(Future<void> Function(String, Object) save) async {
    for (final url in [mirror, raw, api]) {
      Catalog table;
      try {
        table = await fetch(url).timeout(const Duration(seconds: 14));
      } catch (_) {
        continue;
      }
      if (table.length < values.length * .9) continue;
      final time = DateTime.now();
      final label = url == mirror ? 'CC Switch · 加速源' : 'CC Switch · GitHub';
      await save('prices', {
        'values': table,
        'time': time.toIso8601String(),
        'origin': label,
      });
      values = table;
      origin = label;
      updated = time;
      return;
    }
    throw const FormatException('无法取得有效价格表');
  }
}
