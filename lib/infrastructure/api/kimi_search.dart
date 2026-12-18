import 'dart:convert';
import 'dart:io';

import '../../data.dart';
import '../../services/agent/problem.dart';
import 'http_request.dart';

/// Kimi exposes search as an independent tool endpoint. Model calls continue
/// to use the same AIMux protocol for each step.
class KimiSearch {
  final Gateway gateway;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 18);
  KimiSearch(this.gateway);

  void close() => _client.close(force: true);

  Future<List> search(String query) async {
    final req = await post(_client, gateway, '/tools/search_pro');
    req.headers.set('Accept', 'application/json');
    req.add(
      utf8.encode(
        jsonEncode({'text_query': query, 'limit': 5, 'timeout_seconds': 30}),
      ),
    );
    final res = await req.close();
    if (res.statusCode != 200) {
      throw const Problem('联网搜索失败，请检查 Kimi 搜索权限或关闭联网搜索');
    }
    final result = jsonDecode(await utf8.decoder.bind(res).join());
    if (result is! Map || result['search_results'] is! List) {
      throw const Problem('搜索接口未返回有效结果');
    }
    return result['search_results'];
  }
}
