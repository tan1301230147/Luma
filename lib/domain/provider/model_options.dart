part of 'gateway.dart';

/// User overrides are optional so changes of model and protocol can still
/// pick compatible defaults. Catalog limits and user budgets are distinct.
class ModelOptions {
  static const defaultInput = 256 * 1024;
  static const defaultOutput = 32 * 1024;
  final int? contextWindow, inputBudget, outputBudget;
  final int? maxInput, maxOutput, maxContext;
  final bool? supportsImages, supportsFiles;
  final List<String>? availableTools, enabledTools;

  const ModelOptions({
    this.contextWindow,
    this.inputBudget,
    this.outputBudget,
    this.maxInput,
    this.maxOutput,
    this.maxContext,
    this.supportsImages,
    this.supportsFiles,
    this.availableTools,
    this.enabledTools,
  });

  factory ModelOptions.from(Json json) => ModelOptions(
    contextWindow: json['contextWindow'],
    inputBudget: json['inputBudget'],
    outputBudget: json['outputBudget'],
    maxInput: json['maxInput'],
    maxOutput: json['maxOutput'],
    maxContext: json['maxContext'],
    supportsImages: json['supportsImages'],
    supportsFiles: json['supportsFiles'],
    availableTools: (json['availableTools'] as List?)?.cast<String>().toList(),
    enabledTools: (json['enabledTools'] as List?)?.cast<String>().toList(),
  );

  Json toJson() => {
    if (contextWindow != null) 'contextWindow': contextWindow,
    if (inputBudget != null) 'inputBudget': inputBudget,
    if (outputBudget != null) 'outputBudget': outputBudget,
    if (maxInput != null) 'maxInput': maxInput,
    if (maxOutput != null) 'maxOutput': maxOutput,
    if (maxContext != null) 'maxContext': maxContext,
    if (supportsImages != null) 'supportsImages': supportsImages,
    if (supportsFiles != null) 'supportsFiles': supportsFiles,
    if (availableTools != null) 'availableTools': availableTools,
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
        contextWindow ??
        cap ??
        (inputBudget ?? defaultInput) + (outputBudget ?? defaultOutput);
    final out =
        outputBudget ??
        math.min(
          math.min(defaultOutput, outputCap ?? defaultOutput),
          inputBudget == null
              ? math.max(1, window ~/ 2)
              : window - inputBudget!,
        );
    final input =
        inputBudget ??
        math.min(
          math.min(defaultInput, inputCap ?? defaultInput),
          window - out,
        );
    return TokenBudget(window, input, out, cap, inputCap, outputCap);
  }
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
      return ('contextWindow', '上下文窗口不能超过 $maxWindow');
    }
    if (input < 1 || input >= window) {
      return ('inputBudget', '请为输入和输出各预留至少 1 个 Token');
    }
    if (output < 1 || output > window - input) {
      return ('outputBudget', '输入和输出之和不能超过上下文窗口 $window');
    }
    if (maxInput != null && input > maxInput!) {
      return ('inputBudget', '该模型输入上限为 $maxInput');
    }
    if (maxOutput != null && output > maxOutput!) {
      return ('outputBudget', '该模型输出上限为 $maxOutput');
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
  int get inputBudget => budget.input;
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
  List<String> get availableTools => active.availableTools
      .where((t) => options.availableTools?.contains(t) ?? true)
      .toList();
  List<String> get enabledTools => availableTools
      .where((options.enabledTools ?? apiTools).contains)
      .toList();

  Gateway withOptions(ModelOptions value) => Gateway.from({
    ...toJson(),
    'modelOptions': {
      for (final e in modelOptions.entries) e.key: e.value.toJson(),
      model: value.toJson(),
    },
  });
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
    return Gateway.from({...toJson(), 'favorites': copy});
  }
}
