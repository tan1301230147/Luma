import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'gateway.dart';
import 'vault.dart';

/// An address is fixed for the whole operation. Pagination tokens are only
/// ever sent as escaped query values to that same endpoint.
class ModelCatalog {
  HttpClient? _client;
  void close() => _client?.close(force: true);

  Future<Map<String, ModelOptions>> fetch(Gateway g) async {
    if (checkUrl(g.url) != null) throw const FormatException('地址无效');
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      return await _read(client, g).timeout(const Duration(seconds: 30));
    } finally {
      close();
    }
  }

  Future<Map<String, ModelOptions>> _read(HttpClient client, Gateway g) async {
    final base = Uri.parse('${cleanUrl(g.url)}/models');
    final result = <String, ModelOptions>{};
    final seen = <String>{};
    final anthropic = g.protocol == 'anthropic';
    final gemini = g.protocol == 'gemini';
    String? cursor;
    var total = 0;
    do {
      final query = <String, String>{
        if (anthropic) 'limit': '100',
        if (gemini) 'pageSize': '100',
        gemini ? 'pageToken' : 'after_id': ?cursor,
      };
      final req = await client.getUrl(
        query.isEmpty ? base : base.replace(queryParameters: query),
      );
      req.followRedirects = false;
      if (anthropic) req.headers.set('anthropic-version', '2023-06-01');
      if (g.key.isNotEmpty) {
        if (anthropic || gemini) {
          req.headers.set(anthropic ? 'x-api-key' : 'x-goog-api-key', g.key);
        } else {
          req.headers.set('authorization', 'Bearer ${g.key}');
        }
      }
      final response = await req.close();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        total += chunk.length;
        if (total > 8 * 1024 * 1024) throw const FormatException('模型列表过大');
        bytes.add(chunk);
      }
      final json = jsonDecode(utf8.decode(bytes.takeBytes()));
      final items = json is Json ? json[gemini ? 'models' : 'data'] : json;
      if (items is! List) throw const FormatException('模型列表格式无效');
      for (final item in items) {
        if (item is! Json) continue;
        final name = item[gemini ? 'name' : 'id'];
        if (name is! String ||
            name.trim().isEmpty ||
            name.length > 512 ||
            name.contains(RegExp(r'[\x00-\x1f]'))) {
          continue;
        }
        final methods = item['supportedGenerationMethods'];
        if (gemini &&
            methods is List &&
            !methods.contains('generateContent') &&
            !methods.contains('streamGenerateContent')) {
          continue;
        }
        final id = gemini
            ? name.trim().replaceFirst(RegExp(r'^models/'), '')
            : name.trim();
        if (id.isEmpty || result.containsKey(id)) continue;
        final options = _metadata(item, g.profile(id));
        result[id] = options;
      }
      if (json is! Json) break;
      final next = gemini
          ? json['nextPageToken']
          : anthropic && json['has_more'] == true
          ? json['last_id']
          : null;
      if (next == null || next == '') break;
      if (next is! String || !seen.add(next) || seen.length >= 50) {
        throw const FormatException('模型列表分页无效');
      }
      cursor = next;
    } while (true);
    if (result.isEmpty) throw const FormatException('未找到可用模型');
    return result;
  }

  ModelOptions _metadata(Json item, ModelProfile profile) {
    int? limit(dynamic value) =>
        value is int && value >= 2 && value <= 2147483647 ? value : null;
    final input = limit(item['inputTokenLimit'] ?? item['max_input_tokens']);
    final context =
        limit(item['context_length'] ?? item['context_window']) ?? input;
    final provider = item['top_provider'];
    final output = limit(
      item['outputTokenLimit'] ??
          item['max_tokens'] ??
          item['max_output_tokens'] ??
          (provider is Map ? provider['max_completion_tokens'] : null),
    );
    final architecture = item['architecture'];
    final modalities = architecture is Map
        ? architecture['input_modalities']
        : item['input_modalities'];
    return ModelOptions(
      maxContext: context,
      maxInput: input,
      maxOutput: output,
      supportsImages: modalities is List
          ? modalities.contains('image')
          : (profile.anthropic || profile.gemini)
          ? true
          : null,
      supportsFiles: modalities is List
          ? modalities.contains('file') || modalities.contains('pdf')
          : (profile.anthropic || profile.gemini)
          ? true
          : null,
    );
  }
}

/// Append selected new IDs only. Never rewrite settings or prices of
/// models already present in the draft.
int appendModels(
  List<String> ids,
  Map<String, ModelOptions> options,
  Map<String, ModelOptions> selected,
) {
  final seen = ids.toSet();
  final before = ids.length;
  for (final e in selected.entries) {
    if (seen.add(e.key)) {
      ids.add(e.key);
      if (e.value.toJson().isNotEmpty) {
        options.putIfAbsent(e.key, () => e.value);
      }
    }
  }
  return ids.length - before;
}
