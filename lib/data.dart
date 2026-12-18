import 'package:flutter/services.dart';

typedef Json = Map<String, dynamic>;

abstract class Vault {
  static const channel = MethodChannel('luma/files');
  Future<List> loadRows();
  Future<void> putRow(Json row) => throw UnimplementedError();
  Future<void> clearRows() => throw UnimplementedError();
  Future<dynamic> read(String name);
  Future<void> save(String name, Object data);
}

Book parseConfig(dynamic raw) {
  if (raw is! Json || raw['items'] is! List) throw const FormatException();
  final items = <Gateway>[];
  for (final item in raw['items']) {
    if (item is! Json) throw const FormatException();
    final model = item['model'] as String;
    final g = Gateway.from({
      ...const Gateway().toJson(),
      'models': [model],
      ...item,
    });
    if (checkUrl(g.url) != null ||
        g.model.trim().isEmpty ||
        !g.ids.contains(g.model) ||
        g.ids.any((s) => s.trim().isEmpty) ||
        g.ids.toSet().length != g.ids.length ||
        g.reasoning.values.any((v) => !efforts.containsKey(v)) ||
        g.rates.values.any(
          (r) =>
              r.length < 3 ||
              r.length > 4 ||
              r.any((n) => n < 0 || !n.isFinite),
        )) {
      throw const FormatException();
    }
    items.add(g);
  }
  final index = raw['index'] ?? 0;
  if (index is! int || index < 0 || index >= items.length) {
    throw const FormatException();
  }
  return Book(items, index);
}

String cleanUrl(String input) => input
    .trim()
    .replaceFirst(RegExp(r'/(chat/completions|responses)/?$'), '')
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
    return '请输入完整网关地址，请勿附带参数或密钥';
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
  'DeepSeek': 'https://api.deepseek.com/v1',
  'OpenRouter': 'https://openrouter.ai/api/v1',
  'Kimi': 'https://api.moonshot.cn/v1',
  '通义千问': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
  '硅基流动': 'https://api.siliconflow.cn/v1',
  '自定义': '',
};

const efforts = {
  'default': '默认',
  'none': '关闭',
  'minimal': '极低',
  'low': '低',
  'medium': '中',
  'high': '高',
  'xhigh': '超高',
};

class Gateway {
  final Map<String, String> reasoning;
  String get effort => reasoning[model] ?? 'default';
  Gateway tune(String value) => Gateway.from({
    ...toJson(),
    'reasoning': {...reasoning, model: value},
  });

  final String provider, label;
  final List<String> models;
  final Map<String, List<double>> rates;
  String get name => label.isEmpty ? provider : label;
  List<String> get ids => models.isEmpty ? [model] : models;
  Gateway choose(String next) => Gateway.from({...toJson(), 'model': next});

  final String url, model, key, prompt;
  final bool responses, tools;
  const Gateway({
    this.url = 'https://api.openai.com/v1',
    this.model = defaultModel,
    this.provider = 'OpenAI',
    this.label = '',
    this.models = const [defaultModel, 'gpt-6.2-sol'],
    this.rates = const {},
    this.reasoning = const {},
    this.key = '',
    this.prompt = '',
    this.responses = false,
    this.tools = true,
  });
  bool get ready =>
      (url != services["OpenAI"] || key.isNotEmpty) &&
      model.isNotEmpty &&
      checkUrl(url) == null;
  Json toJson() => {
    'provider': provider,
    'label': label,
    'models': ids,
    'rates': rates,
    'reasoning': reasoning,
    'url': url,
    'model': model,
    'key': key,
    'prompt': prompt,
    'responses': responses,
    'tools': tools,
  };
  factory Gateway.from(Json j) => Gateway(
    provider:
        j['provider'] ?? (j['url'] == services['OpenAI'] ? 'OpenAI' : '自定义'),
    label: j['label'] ?? '',
    models: List<String>.from(j['models'] ?? [j['model']]),
    reasoning: Map<String, String>.from(j['reasoning'] ?? {}),
    rates: (j['rates'] as Map? ?? {}).map(
      (k, v) => MapEntry(
        k as String,
        (v as List).map((x) => (x as num).toDouble()).toList(),
      ),
    ),
    url: j['url'],
    model: j['model'],
    key: j['key'],
    prompt: j['prompt'],
    responses: j['responses'],
    tools: j['tools'],
  );
}

class Book {
  final List<Gateway> items;
  final int index;
  Book(this.items, [this.index = 0]);
  Gateway get active => items[index];
  factory Book.read(Json? raw) {
    if (raw == null) return Book([const Gateway()]);
    if (raw['items'] == null) return Book([Gateway.from(raw)]);
    return Book(
      (raw['items'] as List).map((v) => Gateway.from(v)).toList(),
      raw['index'],
    );
  }
  Json toJson() => {
    'items': items.map((v) => v.toJson()).toList(),
    'index': index,
  };
  Book put(int i, Gateway g) {
    final copy = [...items];
    if (i == copy.length) {
      copy.add(g);
    } else {
      copy[i] = g;
    }
    return Book(copy, i);
  }

  Book remove(int i) => Book(
    [...items]..removeAt(i),
    index == i
        ? 0
        : index > i
        ? index - 1
        : index,
  );
}

class Turn {
  final String question, model;
  String answer = '', note = '', error = '';
  Turn(this.question, this.model);
  Json toJson() => {
    'q': question,
    'a': answer,
    'model': model,
    'note': note,
    'error': error,
  };
  factory Turn.from(Json j) => Turn(j['q'], j['model'])
    ..answer = j['a']
    ..note = j['note']
    ..error = j['error'];
}

class Thread {
  final String url;
  final List<Turn> turns = [];
  DateTime time = DateTime.now();
  Thread(this.url);
  String get title => turns.first.question.replaceAll(RegExp(r'\s+'), ' ');
  Json toJson() => {
    'url': url,
    'time': time.toIso8601String(),
    'turns': turns.map((t) => t.toJson()).toList(),
  };
  factory Thread.from(Json j) => Thread(j['url'])
    ..time = DateTime.parse(j['time'])
    ..turns.addAll((j['turns'] as List).map((t) => Turn.from(t)));
  List<Json> context() {
    final prior = turns
        .take(turns.length - 1)
        .where((t) => t.answer.isNotEmpty && t.error.isEmpty)
        .toList();
    return [
      for (final t in prior.skip(
        prior.length > 16 ? prior.length - 16 : 0,
      )) ...[
        {'role': 'user', 'content': t.question},
        {'role': 'assistant', 'content': t.answer},
      ],
      {'role': 'user', 'content': turns.last.question},
    ];
  }
}
