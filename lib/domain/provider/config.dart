part of 'gateway.dart';

/// Validate the whole document before replacing any provider. Diagnostics carry
/// a path, never a field value, URL, prompt or credential.
Book parseConfig(dynamic raw) {
  if (raw is! Json || raw['items'] is! List || (raw['items'] as List).isEmpty) {
    throw const FormatException('items 需要至少一个供应商');
  }
  final items = <Gateway>[];
  final ids = <String>{};
  for (final entry in raw['items']) {
    final path = 'items[${items.length}]';
    if (entry is! Json) throw FormatException('$path 应为对象');
    final g = _readGateway(entry, path);
    if (entry.containsKey('id') && !ids.add(g.id)) {
      throw FormatException('$path.id 供应商 ID 重复');
    }
    items.add(g);
  }
  final index = raw['index'] ?? 0;
  if (index is! int || index < 0 || index >= items.length) {
    throw const FormatException('index 供应商下标越界');
  }
  return Book(items, index);
}

Gateway _readGateway(Json item, String path) {
  Never fail(String field, String message) =>
      throw FormatException('$path.$field $message');
  for (final key in [
    'id',
    'provider',
    'label',
    'url',
    'model',
    'key',
    'prompt',
    'preferred',
  ]) {
    if (item.containsKey(key) && item[key] is! String) fail(key, '应为字符串');
  }
  for (final key in ['responses', 'tools']) {
    if (item.containsKey(key) && item[key] is! bool) fail(key, '应为布尔值');
  }
  if (item['id']?.trim().isEmpty == true) fail('id', '不能为空');
  if (item.containsKey('protocol') &&
      !protocolNames.containsKey(item['protocol'])) {
    fail('protocol', '不支持的接口协议');
  }
  final urlError = checkUrl(item['url']);
  if (urlError != null) fail('url', urlError);
  final model = item['model'];
  if (model is! String || model.trim().isEmpty) fail('model', '模型 ID 不能为空');
  for (final field in ['models', 'apiTools', 'favorites', 'recent']) {
    if (!item.containsKey(field)) continue;
    _validateList(item[field], '$path.$field');
  }
  final ids = Set<String>.from(item['models'] ?? [model]);
  if (!ids.contains(model)) fail('model', '需要在模型列表中');
  if (!ids.contains(item['preferred'] ?? model)) fail('preferred', '需要在模型列表中');
  for (final field in ['favorites', 'recent']) {
    if (!(item[field] as List? ?? []).every(ids.contains)) {
      fail(field, '包含未配置的模型');
    }
  }
  for (final key in ['levels', 'reasoning', 'rates', 'modelOptions']) {
    if (!item.containsKey(key)) continue;
    if (item[key] is! Map) fail(key, '应为对象');
    for (final e in (item[key] as Map).entries) {
      if (!ids.contains(e.key)) fail(key, '包含未配置的模型');
      final field = '$key.${e.key}';
      final v = e.value;
      switch (key) {
        case 'levels':
          _validateList(v, '$path.$field');
        case 'reasoning':
          if (v is! String || v != 'default' && !efforts.containsKey(v)) {
            fail(field, '推理档位无效');
          }
        case 'rates':
          if (v is! List ||
              v.length < 3 ||
              v.length > 4 ||
              v.any((n) => n is! num || n < 0 || !n.isFinite)) {
            fail(field, '需要 3 或 4 个非负有限单价');
          }
        case 'modelOptions':
          if (v is! Json) fail(field, '应为对象');
          _validateOptions(v, '$path.$field');
      }
    }
  }
  final g = Gateway.from({
    'preferred': model,
    'responses': false,
    'key': '',
    'prompt': '',
    'tools': true,
    ...item,
    'url': cleanUrl(item['url']),
  });
  if (!g.apiTools.every(toolLabels.containsKey)) fail('apiTools', '包含未知工具');
  for (final e in g.levels.entries) {
    final profile = g.profile(e.key);
    if (e.value.isEmpty || !e.value.every(profile.supported.contains)) {
      fail('levels.${e.key}', '请提供模型支持的推理档位');
    }
    if (g.reasoning.containsKey(e.key) &&
        !e.value.contains(g.reasoning[e.key])) {
      fail('reasoning.${e.key}', '默认档位需要包含在可用档位中');
    }
  }
  for (final e in g.modelOptions.entries) {
    final field = 'modelOptions.${e.key}';
    final profile = g.profile(e.key);
    final options = e.value;
    final supported = options.availableTools ?? profile.availableTools;
    if (!supported.every(profile.availableTools.contains)) {
      fail('$field.availableTools', '当前协议不支持此工具');
    }
    if (!(options.enabledTools ?? []).every(supported.contains)) {
      fail('$field.enabledTools', '默认工具需要包含在可用工具中');
    }
    final error = options.budget(profile).error;
    if (error != null) fail('$field.${error.$1}', error.$2);
  }
  return g;
}

void _validateList(dynamic value, String path) {
  if (value is! List) throw FormatException('$path 应为列表');
  final seen = <String>{};
  for (final (index, item) in value.indexed) {
    if (item is! String || item.trim().isEmpty || !seen.add(item)) {
      throw FormatException('$path[$index] 需要非空且不重复的字符串');
    }
  }
}

void _validateOptions(Json data, String path) {
  for (final field in [
    'contextWindow',
    'inputBudget',
    'outputBudget',
    'maxContext',
    'maxInput',
    'maxOutput',
  ]) {
    if (!data.containsKey(field)) continue;
    final v = data[field];
    if (v is! int || v < 1 || v > 2147483647) {
      throw FormatException('$path.$field 需要 1 到 2147483647 之间的整数');
    }
  }
  for (final field in ['supportsImages', 'supportsFiles']) {
    if (data.containsKey(field) && data[field] is! bool) {
      throw FormatException('$path.$field 应为布尔值');
    }
  }
  for (final field in ['availableTools', 'enabledTools']) {
    if (data.containsKey(field)) _validateList(data[field], '$path.$field');
  }
}
