import 'dart:convert';
import 'dart:math' as math;

import 'vault.dart';

part 'capabilities.dart';
part 'model_options.dart';
part 'config.dart';

String cleanUrl(String input) => input
    .trim()
    .replaceFirst(RegExp(r'/(chat/completions|responses|messages)/?$'), '')
    .replaceFirst(RegExp(r'/+$'), '');
String? checkUrl(String? input) {
  final u = Uri.tryParse(cleanUrl(input ?? ''));
  if (u == null ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      u.host.contains(' ') ||
      !['http', 'https'].contains(u.scheme)) {
    return '请输入完整供应商地址，请勿附带参数或密钥';
  }
  if (u.scheme == 'http' &&
      !['127.0.0.1', 'localhost', '::1'].contains(u.host)) {
    return '请使用 HTTPS，HTTP 仅供本机回环地址调试';
  }
  return null;
}

const defaultModel = 'gpt-6.3-astra';
const services = {
  'OpenAI': 'https://api.openai.com/v1',
  'Anthropic': 'https://api.anthropic.com/v1',
  'Gemini': 'https://generativelanguage.googleapis.com/v1beta',
  '自定义': '',
};
// First setup still requires a key at previously offered public endpoints.
const legacyServiceUrls = {
  'https://api.deepseek.com',
  'https://openrouter.ai/api/v1',
  'https://api.moonshot.cn/v1',
  'https://dashscope.aliyuncs.com/compatible-mode/v1',
  'https://api.siliconflow.cn/v1',
};

const defaultPrompt = '你是 Luma 中的个人助手。用用户指定的语言和格式回答。';
const protocolNames = {
  'chat': 'Chat Completions',
  'responses': 'Responses',
  'anthropic': 'Claude Messages',
  'gemini': 'Gemini API',
};

String defaultProtocol(String provider) => switch (provider) {
  'Anthropic' => 'anthropic',
  'Gemini' => 'gemini',
  'OpenAI' => 'responses',
  _ => 'chat',
};

class Gateway {
  /// New entries must not inherit a deleted provider's assistant bindings,
  /// even if every visible setting happens to be identical.
  factory Gateway.fresh() {
    final rng = math.Random.secure();
    final id = base64Url.encode(List.generate(18, (_) => rng.nextInt(256)));
    return Gateway(id: 'provider-$id');
  }

  final String? _id;
  final String? _protocol;
  final bool _responses;
  // Legacy records have no ID. Persist the derived value on the next save.
  // Never derive an identifier from a credential or user prompt.
  String get id {
    if (_id != null) return _id;
    int hash = 0xcbf29ce484222325;
    for (final byte in '$provider\u0000$url\u0000$label'.codeUnits) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    return 'provider-${hash.toUnsigned(63).toRadixString(16)}';
  }

  final Map<String, ModelOptions> modelOptions;
  final List<String> favorites, recent;
  final Map<String, int> favoriteRanks;
  final Map<String, String> reasoning;
  final Map<String, List<String>> levels;
  final List<String>? _apiTools;
  final bool? _tools;
  final bool _probe;
  final bool needsToolMigration;
  final String? preferred;
  String get defaultId => preferred ?? model;
  String get instructions => prompt.trim().isEmpty ? defaultPrompt : prompt;
  ModelProfile profile(String id) =>
      ModelProfile(provider, id, responses, protocol);
  ModelProfile get active => profile(model);
  List<String> choices(String id) =>
      profile(id).allowed(levels[id], reasoning[id]);
  String initial(String id) => profile(id).initial(choices(id), reasoning[id]);
  String get effort => initial(model);
  Gateway tune(String value) => !choices(model).contains(value)
      ? this
      : Gateway.from({
          ...toJson(),
          'reasoning': {...reasoning, model: value},
        });
  final String provider, label;
  final List<String>? _models;
  List<String> get models =>
      _models ??
      (model == defaultModel ? const [defaultModel, 'gpt-6.2-sol'] : [model]);
  final Map<String, List<double>> rates;
  String get name => label.isEmpty ? provider : label;
  List<String> get ids => models.isEmpty ? [model] : models;
  Gateway choose(String next) => Gateway.from({...toJson(), 'model': next});

  final String url, model, key, prompt;
  bool get tools => localTools;
  bool get responses => protocol == 'responses';
  final bool cnyEnabled;
  final double? cnyExchangeRate, paymentMultiplier;
  final int streamIdleTimeoutSeconds, requestMaxRetries, streamMaxRetries;
  const Gateway({
    this.cnyEnabled = false,
    this.cnyExchangeRate,
    this.paymentMultiplier,
    this.streamIdleTimeoutSeconds = 300,
    this.requestMaxRetries = 5,
    this.streamMaxRetries = 5,

    String? id,
    String? protocol,
    this.modelOptions = const {},
    this.favorites = const [],
    this.favoriteRanks = const {},
    this.recent = const [],
    this.url = 'https://api.openai.com/v1',
    this.model = defaultModel,
    this.provider = 'OpenAI',
    this.label = '',
    List<String>? models,
    this.rates = const {},
    this.reasoning = const {},
    this.levels = const {},
    this.preferred,
    List<String>? apiTools,
    bool probe = false,
    this.needsToolMigration = false,
    this.key = '',
    this.prompt = '',
    bool responses = true,
    bool? tools,
  }) : _models = models,
       _apiTools = apiTools,
       _tools = tools,
       _probe = probe,
       _id = id,
       _protocol = protocol,
       _responses = responses;

  String get protocol =>
      _protocol ??
      switch (provider) {
        'Anthropic' => 'anthropic',
        'Gemini' => 'gemini',
        _ => _responses ? 'responses' : 'chat',
      };
  bool get hasCredentials =>
      key.isNotEmpty ||
      !['OpenAI', 'Gemini', 'Anthropic'].any((name) => services[name] == url);
  bool get ready => hasCredentials && model.isNotEmpty && checkUrl(url) == null;
  Json toJson() => {
    'id': id,
    if (cnyEnabled || cnyExchangeRate != null || paymentMultiplier != null)
      'cnyEnabled': cnyEnabled,
    if (cnyExchangeRate != null) 'cnyExchangeRate': cnyExchangeRate,
    if (paymentMultiplier != null) 'paymentMultiplier': paymentMultiplier,
    'streamIdleTimeoutSeconds': streamIdleTimeoutSeconds,
    'requestMaxRetries': requestMaxRetries,
    'streamMaxRetries': streamMaxRetries,

    if (_protocol != null || protocol == 'anthropic' || protocol == 'gemini')
      'protocol': protocol,
    'modelOptions': _savedOptions,
    'favorites': favorites,
    if (favoriteRanks.isNotEmpty) 'favoriteRanks': favoriteRanks,
    'recent': recent,
    'provider': provider,
    'label': label,
    'models': ids,
    'rates': rates,
    'reasoning': reasoning,
    'levels': levels,
    'preferred': defaultId,
    'url': url,
    'model': model,
    'key': key,
    if (prompt.isNotEmpty) 'prompt': prompt,
    'responses': responses,
  };
  Json get _savedOptions => {
    if (_apiTools != null || _tools != null)
      for (final id in {...ids, model})
        id: {
          ...?modelOptions[id]?.toJson(),
          'enabledTools': _legacySelection(
            profile(id),
            modelOptions[id]?.toJson(),
            _apiTools,
            _tools,
          ),
        }
    else
      for (final e in modelOptions.entries) e.key: e.value.toJson(),
  };

  factory Gateway.from(Json j, {bool probe = false}) {
    final raw = j['modelOptions'] as Map? ?? const {};
    final legacy = j.containsKey('tools') || j.containsKey('apiTools');
    final provider =
        j['provider'] ?? (j['url'] == services['OpenAI'] ? 'OpenAI' : '自定义');
    final models = List<String>.from(j['models'] ?? [j['model']]);
    final options = <String, ModelOptions>{};
    var migrate = legacy;
    for (final id in {
      ...raw.keys.cast<String>(),
      if (legacy) ...[...models, j['model'] as String],
    }) {
      final data = raw[id] as Json? ?? const <String, dynamic>{};
      var value = ModelOptions.from(data);
      final oldTools =
          legacy ||
          data.containsKey('availableTools') ||
          data.containsKey('fileSearchStores');
      final output = value.outputBudget ?? 0;
      // An explicit output may have fit the previous implicit window.
      // Keep previously valid files readable without changing saved counts.
      final fallback = switch (output) {
        < ModelOptions.defaultWindow => null,
        < 262144 when !oldTools => 262144,
        < 372000 when oldTools => 372000,
        < 380928 when oldTools => 380928,
        _ => null,
      };
      final needsWindow = value.contextWindow == null && fallback != null;
      if (oldTools || needsWindow) {
        final profile = ModelProfile(
          provider,
          id,
          j['protocol'] == null
              ? j['responses'] ?? false
              : j['protocol'] == 'responses',
          j['protocol'],
        );
        value = value.edit({
          if (needsWindow)
            'contextWindow': math.min(
              fallback,
              value.budget(profile).maxWindow ?? fallback,
            ),
          if (oldTools)
            'enabledTools': _legacySelection(
              profile,
              data,
              j['apiTools'],
              j['tools'],
            ),
        });
      }
      if (oldTools) {
        migrate = true;
      } else if (value.enabledTools?.any(_retiredTools.contains) ?? false) {
        migrate = true;
        value = value.edit({
          'enabledTools': value.enabledTools!
              .where(toolLabels.containsKey)
              .toList(),
        });
      }
      options[id] = value;
    }
    return Gateway(
      probe: probe,
      needsToolMigration: migrate,
      id: j['id'],
      protocol: j['protocol'],
      modelOptions: options,
      favorites: List<String>.from(j['favorites'] ?? const []),
      favoriteRanks: Map<String, int>.from(j['favoriteRanks'] ?? const {}),
      recent: List<String>.from(j['recent'] ?? const []),
      provider: provider,
      label: j['label'] ?? '',
      models: models,
      reasoning: Map<String, String>.from(j['reasoning'] ?? {}),
      preferred: j['preferred'],
      levels: (j['levels'] as Map? ?? {}).map(
        (k, v) => MapEntry(k as String, List<String>.from(v)),
      ),
      rates: (j['rates'] as Map? ?? {}).map(
        (k, v) => MapEntry(
          k as String,
          (v as List).map((x) => (x as num).toDouble()).toList(),
        ),
      ),
      url: j['url'],
      model: j['model'],
      key: j['key'] ?? '',
      cnyEnabled: j['cnyEnabled'] == true,
      // The previous single field was an all-in cost. Keep its effective value.
      cnyExchangeRate: ((j['cnyExchangeRate'] ?? j['cnyPerUsd']) as num?)
          ?.toDouble(),
      paymentMultiplier:
          (j['paymentMultiplier'] as num?)?.toDouble() ??
          (j['cnyPerUsd'] == null ? null : 1.0),
      streamIdleTimeoutSeconds: j['streamIdleTimeoutSeconds'] ?? 300,
      requestMaxRetries: j['requestMaxRetries'] ?? 5,
      streamMaxRetries: j['streamMaxRetries'] ?? 5,
      prompt: j['prompt'] ?? '',
      responses: j['responses'] ?? false,
    );
  }
}

typedef ModelBinding = ({String providerId, String model});

ModelBinding? _titleBinding(dynamic raw) {
  if (raw == null) return null;
  if (raw is! Json || raw.keys.any((key) => key != 'titleGeneration')) {
    throw const FormatException('functionModels 需要功能模型对象');
  }
  final value = raw['titleGeneration'];
  if (value == null) return null;
  if (value case {
    'providerId': final String id,
    'model': final String model,
  } when value.length == 2 && id.isNotEmpty && model.isNotEmpty) {
    return (providerId: id, model: model);
  }
  throw const FormatException('functionModels.titleGeneration 需要供应商 ID 和模型');
}

class Book {
  final List<Gateway> items;
  final int index;
  final ModelBinding? titleGeneration;
  Book(List<Gateway> items, [this.index = 0, ModelBinding? title])
    : items = _distinct(items),
      titleGeneration =
          title != null &&
              items.any(
                (g) => g.id == title.providerId && g.ids.contains(title.model),
              )
          ? title
          : null;

  Book withTitleModel(ModelBinding? title) => Book(items, index, title);
  Gateway? get titleGateway {
    final target = titleGeneration;
    if (target == null) return null;
    return items
        .firstWhere((g) => g.id == target.providerId)
        .choose(target.model);
  }

  static List<Gateway> _distinct(List<Gateway> entries) {
    final seen = <String>{};
    return [
      for (final g in entries)
        if (seen.add(g.id))
          g
        else
          Gateway.from({...g.toJson(), 'id': _suffix(g.id, seen)}),
    ];
  }

  static String _suffix(String id, Set<String> seen) {
    int i = 2;
    while (!seen.add('$id-$i')) {
      i++;
    }
    return '$id-$i';
  }

  Gateway get active => items[index];

  /// Startup migration is the sole consumer of an inherited provider prompt.
  /// Keep identity on a no-op so configuration editors can verify commits.
  Book withoutLegacyPrompts() => items.every((g) => g.prompt.isEmpty)
      ? this
      : Book(
          [for (final g in items) g.prompt.isEmpty ? g : g.withPrompt('')],
          index,
          titleGeneration,
        );

  factory Book.read(Json? raw) {
    if (raw == null) return Book([const Gateway()]);
    if (raw['items'] == null) return Book([Gateway.from(raw)]);
    return Book(
      (raw['items'] as List)
          .map((v) => Gateway.from(_trimIds(v, 'items')))
          .toList(),
      raw['index'] ?? 0,
      _titleBinding(raw['functionModels']),
    );
  }
  Json toJson() => {
    'items': items.map((v) => v.toJson()).toList(),
    'index': index,
    if (titleGeneration case final title?)
      'functionModels': {
        'titleGeneration': {
          'providerId': title.providerId,
          'model': title.model,
        },
      },
  };
  Book put(int i, Gateway g) {
    final copy = [...items];
    if (i == copy.length) {
      copy.add(g);
    } else {
      copy[i] = g;
    }
    return Book(copy, i, titleGeneration);
  }

  Book remove(int i) => Book(
    [...items]..removeAt(i),
    index == i
        ? 0
        : index > i
        ? index - 1
        : index,
    titleGeneration,
  );
}
