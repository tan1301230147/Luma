part of 'gateway.dart';

const tokensPerK = 1000;
const tokensPerM = tokensPerK * tokensPerK;

/// User overrides are optional so changes of model and protocol can still
/// pick compatible defaults. Catalog limits and user budgets are distinct.
class ModelOptions {
  static const defaultWindow = 256 * tokensPerK;
  static const defaultOutput = 64 * tokensPerK;
  final int? contextWindow, outputBudget;
  final int? maxInput, maxOutput, maxContext;
  final bool? supportsImages, supportsFiles;
  final List<String>? enabledTools;

  const ModelOptions({
    this.contextWindow,
    this.outputBudget,
    this.maxInput,
    this.maxOutput,
    this.maxContext,
    this.supportsImages,
    this.supportsFiles,
    this.enabledTools,
  });

  factory ModelOptions.from(Json json) => ModelOptions(
    contextWindow: json['contextWindow'],
    outputBudget: json['outputBudget'],
    maxInput: json['maxInput'],
    maxOutput: json['maxOutput'],
    maxContext: json['maxContext'],
    supportsImages: json['supportsImages'],
    supportsFiles: json['supportsFiles'],
    enabledTools: (json['enabledTools'] as List?)?.cast<String>().toList(),
  );

  Json toJson() => {
    if (contextWindow != null) 'contextWindow': contextWindow,
    if (outputBudget != null) 'outputBudget': outputBudget,
    if (maxInput != null) 'maxInput': maxInput,
    if (maxOutput != null) 'maxOutput': maxOutput,
    if (maxContext != null) 'maxContext': maxContext,
    if (supportsImages != null) 'supportsImages': supportsImages,
    if (supportsFiles != null) 'supportsFiles': supportsFiles,
    if (enabledTools != null) 'enabledTools': enabledTools,
  };

  ModelOptions edit(Json values) => ModelOptions.from({...toJson(), ...values});

  int? _smaller(int? a, int? b) => a == null
      ? b
      : b == null
      ? a
      : math.min(a, b);

  TokenBudget budget(ModelProfile profile) {
    final known = profile.limits;
    final cap = _smaller(maxContext, known?.window);
    final inputCap = _smaller(maxInput, known?.input);
    final outputCap = _smaller(maxOutput, known?.output);
    final window =
        contextWindow ?? math.min(defaultWindow, cap ?? defaultWindow);
    final out =
        outputBudget ??
        math.min(
          math.min(defaultOutput, outputCap ?? defaultOutput),
          math.max(1, window ~/ 2),
        );
    // Only older turns are fitted to the remaining context.
    final input = math.min(window - out, inputCap ?? window);
    return TokenBudget(window, input, out, cap, inputCap, outputCap);
  }
}

String tokenK(int tokens) =>
    (tokens / tokensPerK).toString().replaceFirst(RegExp(r'\.0$'), '');

/// One token is 0.001K. Round the fourth decimal without floating-point drift.
int? parseTokenK(String text) {
  final match = RegExp(r'^(\d+)(?:\.(\d{1,10}))?$').firstMatch(text.trim());
  if (match == null) return null;
  final whole = int.tryParse(match[1]!);
  const max = 2147483647;
  if (whole == null || whole > max ~/ tokensPerK) return null;
  final fraction = (match[2] ?? '').padRight(4, '0');
  final value = whole * tokensPerK + int.parse(fraction.substring(0, 3));
  if (value > max || (value == max && int.parse(fraction.substring(3)) > 0)) {
    return null;
  }
  final rounded = value + (int.parse(fraction[3]) >= 5 ? 1 : 0);
  return rounded > 0 ? rounded : null;
}

class TokenBudget {
  final int window, input, output;
  final int? maxWindow, maxInput, maxOutput;
  const TokenBudget(
    this.window,
    this.input,
    this.output,
    this.maxWindow,
    this.maxInput,
    this.maxOutput,
  );

  (String, String)? get error {
    if (window < 2 || window > 2147483647) {
      return ('contextWindow', '上下文窗口应为 2 到 2147483647 之间的整数');
    }
    if (maxWindow != null && window > maxWindow!) {
      return ('contextWindow', '上下文窗口不能超过 ${tokenK(maxWindow!)}K');
    }
    if (output < 1 || output >= window) {
      return ('outputBudget', '输出上限应大于 0 且小于上下文窗口');
    }
    if (maxOutput != null && output > maxOutput!) {
      return ('outputBudget', '该模型输出上限为 ${tokenK(maxOutput!)}K');
    }
    return null;
  }
}

typedef ModelTokenLimits = ({int window, int? input, int output});

extension ModelLimits on ModelProfile {
  ModelTokenLimits? get limits {
    final name = id.replaceFirst(RegExp(r'-\d{4}-\d\d-\d\d$'), '');
    return switch (name) {
      'deepseek-flash' ||
      'deepseek-v4-pro' => (window: 1048576, input: null, output: 393216),
      'qwen3.6-plus' => (window: 1000000, input: 983616, output: 65536),
      'claude-sonnet-5-5' ||
      'claude-opus-5-5' ||
      'claude-haiku-5-5' ||
      'claude-sonnet-4-6' ||
      'claude-opus-4-6' => (window: 1000000, input: null, output: 128000),
      'claude-sonnet-4-5' ||
      'claude-haiku-4-5' ||
      'claude-opus-4-5' => (window: 200000, input: null, output: 64000),
      'gemini-4-carbon' ||
      'gemini-4-neon' => (window: 1048576, input: null, output: 65536),
      defaultModel ||
      'gpt-6.2-sol' ||
      'gpt-6.2-astra' => (window: 1050000, input: 922000, output: 128000),
      'gpt-6.1-sol' ||
      'gpt-5.4' => (window: 1050000, input: null, output: 128000),
      'gpt-5' => (window: 400000, input: null, output: 128000),
      'gpt-4.1' => (window: 1047576, input: null, output: 32768),
      'gpt-4o' || 'gpt-4o-mini' => (window: 128000, input: null, output: 16384),
      _ => null,
    };
  }
}

extension ActiveModel on Gateway {
  ModelOptions optionsFor(String id) =>
      modelOptions[id] ?? const ModelOptions();
  ModelOptions get options => optionsFor(model);
  TokenBudget get budget => options.budget(active);
  int get contextWindow => budget.window;
  int get outputBudget => budget.output;
  bool get supportsImages =>
      options.supportsImages ??
      (active.limits != null && !active.id.startsWith('deepseek-v4-pro'));
  bool get supportsFiles =>
      options.supportsFiles ??
      ((active.openAI && active.id.startsWith('gpt-') ||
              active.anthropic && active.id.startsWith('claude-') ||
              active.gemini && active.id.startsWith('gemini-')) &&
          active.limits != null);
  List<String> get availableTools => active.availableTools;

  /// Raw choices are retained while the protocol temporarily suspends them.
  List<String> get selectedTools {
    if (_apiTools != null || _tools != null) {
      return _legacySelection(active, options.toJson(), _apiTools, _tools);
    }
    final selected = options.enabledTools;
    return selected == null
        ? availableTools
        : availableTools.where(selected.contains).toList();
  }

  List<String> get enabledTools {
    final selected = selectedTools;
    final functions =
        selected.contains('function') &&
        !(provider == 'DeepSeek' &&
            active.id == 'deepseek-flash' &&
            selected.contains('web_search'));
    return [
      if (selected.contains('web_search') && (provider != 'Kimi' || functions))
        'web_search',
      if (functions) ...selected.where((name) => name != 'web_search'),
    ];
  }

  Gateway withOptions(ModelOptions value, {bool probe = false}) {
    final data = toJson();
    final previous = data['modelOptions'][model]?['enabledTools'];
    data['modelOptions'][model] = {
      'enabledTools': ?previous,
      ...value.toJson(),
    };
    return Gateway.from(data, probe: probe);
  }

  Gateway withTools(List<String> values) => withOptions(
    options.edit({
      'enabledTools': availableTools.where(values.contains).toList(),
    }),
  );
  Gateway withPrompt(String value) =>
      Gateway.from({...toJson(), 'prompt': value});

  Gateway remember(String id) => Gateway.from({
    ...toJson(),
    'model': id,
    'recent': {id, ...recent}.take(8).toList(),
  });
  Gateway toggleFavorite(String id) {
    final copy = [...favorites];
    if (!copy.remove(id) && ids.contains(id)) copy.add(id);
    return Gateway.from({
      ...toJson(),
      'favorites': copy,
      'favoriteRanks': {...favoriteRanks}..remove(id),
    });
  }
}

typedef PickerModel = (int, String);

extension ModelOrder on Book {
  List<PickerModel> get orderedFavorites {
    final rows = <PickerModel>[
      for (final (i, g) in items.indexed)
        for (final id in g.favorites) (i, id),
    ];
    final fallback = {for (final (i, row) in rows.indexed) row: i};
    int? rank(PickerModel row) => items[row.$1].favoriteRanks[row.$2];
    rows.sort((a, b) {
      final x = rank(a), y = rank(b);
      if (x == y) return fallback[a]!.compareTo(fallback[b]!);
      if (x == null) return 1;
      if (y == null) return -1;
      return x.compareTo(y);
    });
    return rows;
  }

  Book withFavorites(List<PickerModel> rows) {
    final groups = List.generate(items.length, (_) => <String, int>{});
    for (final (rank, (i, id)) in rows.indexed) {
      groups[i][id] = rank;
    }
    return Book(
      [
        for (final (i, g) in items.indexed)
          if (groups[i].isEmpty && g.favorites.isEmpty)
            g
          else
            Gateway.from({
              ...g.toJson(),
              'favorites': groups[i].keys.toList(),
              'favoriteRanks': groups[i],
            }),
      ],
      index,
      titleGeneration,
    );
  }

  Book withModelOrder(int i, List<String> ids) {
    final next = [...items];
    next[i] = Gateway.from({...items[i].toJson(), 'models': ids});
    return Book(next, index, titleGeneration);
  }
}
