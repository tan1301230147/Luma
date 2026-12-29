part of 'gateway.dart';

// Accepted only for reading old v2 files. These names are never sent or saved.
const _retiredTools = {
  'web_fetch',
  'code_interpreter',
  'file_search',
  'image_generation',
  'shell',
  'maps',
  'datetime',
  'fusion',
  'advisor',
  'image_search',
  'web_search_image',
  'video_read',
  'mcp',
  'programmatic_tool_calling',
  'computer',
  'apply_patch',
  'calculate',
};

List<String> _legacySelection(
  ModelProfile profile,
  Json? data,
  List? apiTools,
  bool? tools,
) {
  final enabled =
      data?['enabledTools'] as List? ?? apiTools ?? const ['web_search'];
  final available = data?['availableTools'] as List?;
  // Legacy cloud lists did not control local functions. If the file already
  // includes new function choices, do not re-enable any omitted ones.
  final explicit = enabled.any(_functionTools.contains);
  return [
    for (final name in profile.availableTools)
      if (_functionTools.contains(name)
          ? tools != false &&
                ((!explicit && !_interactiveTools.contains(name)) ||
                    enabled.contains(name))
          : enabled.contains(name) && (available?.contains(name) ?? true))
        name,
  ];
}

void validateToolNames(List names, String path) {
  if (names.any(
    (v) => !toolLabels.containsKey(v) && !_retiredTools.contains(v),
  )) {
    throw FormatException('$path 包含未知工具');
  }
}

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
    final g = _readGateway(_trimIds(entry, path), path);
    if (entry.containsKey('id') && !ids.add(g.id)) {
      throw FormatException('$path.id 供应商 ID 重复');
    }
    items.add(g);
  }
  final index = raw['index'] ?? 0;
  if (index is! int || index < 0 || index >= items.length) {
    throw const FormatException('index 供应商下标越界');
  }
  final title = _titleBinding(raw['functionModels']);
  final book = Book(items, index, title);
  if (title != book.titleGeneration) {
    throw const FormatException('functionModels.titleGeneration 引用的供应商或模型不存在');
  }
  return book;
}

// Normalize references together. Reject collisions before a map overwrite
// could silently drop a price or re-enable a disabled tool.
Json _trimIds(Json raw, String path) {
  final item = {...raw};
  for (final name in ['model', 'preferred']) {
    if (raw[name] is String) item[name] = raw[name].trim();
  }
  for (final name in ['models', 'favorites', 'recent']) {
    if (raw[name] is List) {
      item[name] = [
        for (final id in raw[name])
          if (id is String) id.trim() else id,
      ];
    }
  }
  for (final name in [
    'rates',
    'reasoning',
    'levels',
    'modelOptions',
    'favoriteRanks',
  ]) {
    final values = raw[name];
    if (values is! Map) continue;
    final entries = <String, dynamic>{};
    for (final e in values.entries) {
      if (e.key is! String || entries.containsKey(e.key.trim())) {
        throw FormatException('$path.$name 需要不重复的模型 ID');
      }
      entries[e.key.trim()] = e.value;
    }
    item[name] = entries;
  }
  return item;
}

Gateway _readGateway(Json item, String path) {
  if (item.containsKey('cnyEnabled') && item['cnyEnabled'] is! bool) {
    throw FormatException('$path.cnyEnabled 应为布尔值');
  }
  final legacy = item.containsKey('cnyPerUsd');
  if (legacy &&
      (item.containsKey('cnyExchangeRate') ||
          item.containsKey('paymentMultiplier'))) {
    throw FormatException('$path.cnyPerUsd 不能与汇率或折扣倍率同时配置');
  }
  for (final key
      in legacy
          ? const ['cnyPerUsd']
          : const ['cnyExchangeRate', 'paymentMultiplier']) {
    final value = item[key];
    if ((item['cnyEnabled'] == true || item.containsKey(key)) &&
        (value is! num || !value.isFinite || value <= 0)) {
      throw FormatException('$path.$key 应为大于 0 的数字');
    }
  }
  for (final (key, min, max) in const [
    ('streamIdleTimeoutSeconds', 30, 1800),
    ('requestMaxRetries', 0, 10),
    ('streamMaxRetries', 0, 10),
  ]) {
    final value = item[key];
    if (item.containsKey(key) &&
        (value is! int || value < min || value > max)) {
      throw FormatException('$path.$key 应为 $min～$max 的整数');
    }
  }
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
  if (item.containsKey('favoriteRanks')) {
    final ranks = item['favoriteRanks'];
    if (ranks is! Map) fail('favoriteRanks', '应为对象');
    final favorites = Set<String>.from(item['favorites'] ?? const []);
    for (final e in ranks.entries) {
      if (!favorites.contains(e.key) || e.value is! int || e.value < 0) {
        fail('favoriteRanks', '需要已收藏模型的非负整数顺序');
      }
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
    ...item,
    'url': cleanUrl(item['url']),
  });
  if (item.containsKey('apiTools')) {
    validateToolNames(item['apiTools'], '$path.apiTools');
  }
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
    if (!(options.enabledTools ?? []).every(profile.availableTools.contains)) {
      fail('$field.enabledTools', '当前协议不支持此工具');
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
  for (final field in ['availableTools', 'enabledTools', 'fileSearchStores']) {
    if (!data.containsKey(field)) continue;
    _validateList(data[field], '$path.$field');
    if (field != 'fileSearchStores') {
      validateToolNames(data[field], '$path.$field');
    }
  }
  final available = data['availableTools'] as List?;
  final enabled = data['enabledTools'] as List?;
  if (available != null &&
      enabled != null &&
      !enabled.every(available.contains)) {
    throw FormatException('$path.enabledTools 需要包含在可用工具中');
  }
}
