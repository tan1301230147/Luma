import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';

Gateway configured(Json options) => parseConfig({
  'items': [
    {
      ...const Gateway().toJson(),
      'modelOptions': {defaultModel: options},
    },
  ],
}).active;

void main() {
  test(
    'New provider identities are independent of template and legacy IDs',
    () {
      final first = Gateway.fresh();
      final other = Gateway.fresh();
      expect(first.id, isNot(other.id));
      expect(first.id, isNot(const Gateway().id));
      final legacy = const Gateway().toJson()..remove('id');
      final old = parseConfig({
        'items': [legacy, first.toJson(), other.toJson()],
      });
      final persisted = parseConfig(jsonDecode(jsonEncode(old)));
      expect(persisted.items.map((item) => item.id), [
        const Gateway().id,
        first.id,
        other.id,
      ]);
    },
  );
  test(
    'Other option edits and ignored retired names cannot broaden access',
    () {
      const old = Gateway(tools: false, apiTools: []);
      expect(
        old.withOptions(const ModelOptions(supportsFiles: true)).enabledTools,
        isEmpty,
      );
      final off = const Gateway().withTools([]);
      expect(
        off.withOptions(const ModelOptions(contextWindow: 1000)).enabledTools,
        isEmpty,
      );
      expect(
        configured({
          'enabledTools': ['shell'],
        }).enabledTools,
        isEmpty,
      );
    },
  );
  test(
    'Old explicit output remains valid with the earlier implicit window',
    () {
      final saved = parseConfig({
        'items': [
          {
            ...const Gateway().toJson(),
            'tools': true,
            'model': 'deepseek-v4-pro',
            'models': ['deepseek-v4-pro'],
            'preferred': 'deepseek-v4-pro',
            'modelOptions': {
              'deepseek-v4-pro': {'outputBudget': 300000},
            },
          },
        ],
      }).active;
      expect(saved.contextWindow, 372000);
      expect(saved.outputBudget, 300000);
    },
  );
  test('Legacy switches protect custom model IDs and sibling edits', () {
    const gateway = Gateway(
      provider: 'OpenRouter',
      model: 'openai/$defaultModel',
      responses: false,
      tools: false,
      apiTools: [],
    );
    expect(Gateway.from(gateway.toJson()).enabledTools, isEmpty);
    expect(
      parseConfig({
        'items': [gateway.toJson()],
      }).active.enabledTools,
      isEmpty,
    );
    final changed = const Gateway(
      tools: false,
      apiTools: [],
    ).withTools(['web_search']).choose('gpt-6.2-sol');
    expect(changed.enabledTools, isEmpty);
  });
  test('Trim model IDs and reject collisions before applying a config', () {
    final model = ' $defaultModel ';
    final raw = <String, dynamic>{
      'url': 'https://example.invalid/v1',
      'model': model,
      'models': [model],
      'favorites': [model],
      'preferred': model,
      'responses': true,
      'modelOptions': {
        model: {'enabledTools': []},
      },
    };
    final book = {
      'items': [raw],
    };
    final g = parseConfig(book).active;
    expect(g.model, defaultModel);
    expect(g.defaultId, defaultModel);
    expect(g.favorites, [defaultModel]);
    expect(g.enabledTools, isEmpty);
    raw['models'] = [model, defaultModel];
    expect(() => parseConfig(book), throwsFormatException);
  });
  test('Fresh models enable supported tools, keeping suspended choices', () {
    const g = Gateway();
    expect(g.enabledTools, [
      'web_search',
      'tool_search',
      'function',
      'skill_python',
      'local_time',
      'ask_user',
      'show_result',
    ]);
    final paused = g.withTools(['web_search', 'tool_search', 'local_time']);
    final saved = parseConfig(jsonDecode(jsonEncode(Book([paused])))).active;
    expect(saved.enabledTools, ['web_search']);
    expect(saved.options.enabledTools, [
      'web_search',
      'tool_search',
      'local_time',
    ]);
    final resumed = saved.withTools([
      ...saved.options.enabledTools!,
      'function',
    ]);
    expect(resumed.uses('skill_python'), isFalse);
    expect(resumed.uses('local_time'), isTrue);
    expect(resumed.uses('tool_search'), isTrue);
    expect(saved.choose('gpt-6.2-sol').uses('skill_python'), isTrue);
  });
  test(
    'Old disabled tools survive conversion without retired capabilities',
    () {
      final old = parseConfig({
        'items': [
          {
            ...const Gateway().toJson(),
            'tools': false,
            'apiTools': ['web_search'],
            'modelOptions': {
              defaultModel: {
                'availableTools': ['file_search', 'web_search', 'tool_search'],
                'enabledTools': ['file_search', 'tool_search'],
                'fileSearchStores': ['vs_private'],
              },
            },
          },
        ],
      });
      final text = jsonEncode(old);
      expect(text, isNot(contains('vs_private')));
      expect(text, isNot(contains('availableTools')));
      expect(text, isNot(contains('"tools":')));
      expect(text, isNot(contains('apiTools')));
      final restored = parseConfig(jsonDecode(text));
      expect(restored.active.enabledTools, isEmpty);
      expect(restored.active.choose('gpt-6.2-sol').enabledTools, [
        'web_search',
      ]);
      expect(jsonEncode(restored), text);
    },
  );
  test('Responses summaries preserve effort and skip connection tests', () {
    const g = Gateway();
    final body = <String, dynamic>{};
    g.applyOptions(body, test: false);
    expect(body['reasoning'], {'effort': 'medium', 'summary': 'detailed'});
    g.applyOptions(body, test: true);
    expect(body['reasoning'], {'effort': 'medium'});
    expect(body['text'], isNull);
  });
  test(
    'Astra searches only declared functions and keeps web search independent',
    () {
      final g = configured({
        'availableTools': ['web_search', 'tool_search'],
        'enabledTools': ['web_search', 'tool_search'],
      });
      const function = {'type': 'function', 'name': 'calculate'};
      final body = <String, dynamic>{
        'tools': [function],
      };
      g.applyOptions(body, test: false);
      expect(
        body['tools'],
        unorderedEquals([
          {...function, 'defer_loading': true},
          {'type': 'web_search', 'search_context_size': 'low'},
          {'type': 'tool_search'},
        ]),
      );
      expect(
        body['include'],
        containsAll([
          'web_search_call.action.sources',
          'reasoning.encrypted_content',
        ]),
      );
      final empty = <String, dynamic>{};
      g.applyOptions(empty, test: false);
      expect(empty['tools'], [
        {'type': 'web_search', 'search_context_size': 'low'},
      ]);
      final off = <String, dynamic>{
        'tools': [function],
      };
      g.withTools([]).applyOptions(off, test: false);
      expect(off, isNot(contains('tools')));
      expect(g.choose('gpt-6.2-sol').enabledTools, [
        'web_search',
        'function',
        'skill_python',
        'local_time',
        'ask_user',
        'show_result',
      ]);
      expect(
        const Gateway(responses: false).active.availableTools,
        isNot(contains('tool_search')),
      );
    },
  );

  test('Retired tools never reappear in requests or saved options', () {
    for (final g in [
      const Gateway(
        provider: '通义千问',
        model: 'qwen3.6-plus',
        apiTools: ['image_search', 'web_search_image', 'code_interpreter'],
      ),
      const Gateway(
        provider: 'OpenRouter',
        responses: false,
        apiTools: ['image_generation', 'shell'],
      ),
      configured({
        'enabledTools': ['file_search', 'image_generation', 'shell'],
        'fileSearchStores': ['vs_sample'],
      }),
    ]) {
      final body = <String, dynamic>{};
      g.applyOptions(body, test: false);
      expect(body, isNot(contains('tools')));
      final saved = jsonEncode(g);
      for (final old in [
        'image_search',
        'web_search_image',
        'code_interpreter',
        'file_search',
        'image_generation',
        'shell',
        'vs_sample',
      ]) {
        expect(saved, isNot(contains(old)));
      }
    }
  });

  test(
    'Summary support follows model and protocol, excluding synthetic probes',
    () {
      for (final model in [defaultModel, 'gpt-5.2-2026-03-18', 'o4-mini']) {
        final base = Gateway(model: model, models: [model]);
        final body = <String, dynamic>{};
        base.applyOptions(body, test: false);
        expect(body['reasoning']['summary'], 'detailed');
      }
      for (final g in [
        const Gateway(responses: false),
        const Gateway(provider: 'OpenRouter'),
        const Gateway(model: 'gpt-6.2-sol'),
        const Gateway().withOptions(const ModelOptions(), probe: true),
        const Gateway(model: 'gpt-5.2', reasoning: {'gpt-5.2': 'none'}),
      ]) {
        final body = <String, dynamic>{};
        g.applyOptions(body, test: false);
        expect(body['reasoning']?['summary'], isNull);
      }
    },
  );

  test('Provider presets distinguish image support from context capacity', () {
    const flash = Gateway(
      provider: 'DeepSeek',
      model: 'deepseek-flash',
      responses: false,
    );
    expect(flash.contextWindow, 256000);
    expect(flash.supportsImages, isTrue);
    final pro = flash.choose('deepseek-v4-pro');
    expect(pro.contextWindow, 256000);
    expect(pro.supportsImages, isFalse);
    expect(const Gateway(model: 'qwen3.6-plus').contextWindow, 256000);
  });

  test(
    'Matching provider URLs retain distinct IDs and favorite and recent lists',
    () {
      const original = Gateway(
        url: 'https://example.invalid/v1',
        key: 'not-in-id',
      );
      final book = Book([original, original]);
      expect(book.items[0].id, isNot(book.items[1].id));
      expect(book.items.first.id, isNot(contains('not-in-id')));
      final selected = book.items[1]
          .toggleFavorite(defaultModel)
          .remember(defaultModel)
          .remember('gpt-6.2-sol')
          .remember(defaultModel);
      final saved = parseConfig(jsonDecode(jsonEncode(book.put(1, selected))));
      expect(saved.active.id, book.items[1].id);
      expect(saved.items.first.favorites, isEmpty);
      expect(saved.items.first.recent, isEmpty);
      expect(saved.active.favorites, [defaultModel]);
      expect(saved.active.recent, [defaultModel, 'gpt-6.2-sol']);
    },
  );

  test('K 按千枚换算，已有预算和供应商上限保留精确的 Token 数', () {
    expect(tokenK(1000), '1');
    expect(tokenK(1024), '1.024');
    expect(tokenK(1), '0.001');
    expect(tokenK(2147483647), '2147483.647');
    final old = configured({'contextWindow': 262144, 'outputBudget': 65536});
    expect(old.contextWindow, 262144);
    expect(old.outputBudget, 65536);
    final capped = configured({'maxContext': 125123, 'maxOutput': 8192});
    expect(capped.contextWindow, 125123);
    expect(capped.outputBudget, 8192);
  });

  test('自定义 K 四舍五入到单个 Token，边界和旧值可以精确往返', () {
    for (final n in [1, 999, 1000, 1500, 65536, 262144, 1048576, 2147483647]) {
      expect(parseTokenK(tokenK(n)), n);
    }
    expect(parseTokenK('8.5'), 8500);
    expect(parseTokenK('1.0015'), 1002);
    expect(parseTokenK('0.0005'), 1);
    for (final value in ['0.0004', '-1', 'NaN', '2147483.6471', '2147484']) {
      expect(parseTokenK(value), isNull);
    }
  });

  test('旧配置只指定输出上限时，窗口缩小不使原先合法的输出失效', () {
    Gateway load(int output, {bool legacy = false}) => parseConfig({
      'items': [
        {
          ...const Gateway().toJson(),
          if (legacy) 'tools': true,
          'model': 'deepseek-v4-pro',
          'models': ['deepseek-v4-pro'],
          'preferred': 'deepseek-v4-pro',
          'modelOptions': {
            'deepseek-v4-pro': {'outputBudget': output},
          },
        },
      ],
    }).active;
    expect(load(260000).contextWindow, 262144);
    expect(load(376000, legacy: true).contextWindow, 380928);
    expect(() => load(380928, legacy: true), throwsFormatException);
  });

  test('Defaults respect smaller provider and known input/output limits', () {
    const ordinary = Gateway();
    expect(ordinary.contextWindow, 256000);
    expect(ordinary.budget.input, 192000);
    expect(ordinary.outputBudget, 64000);
    final restricted = ordinary.choose('gpt-4o');
    expect(restricted.contextWindow, 128000);
    expect(restricted.budget.input, 111616);
    expect(restricted.outputBudget, 16384);
    final legacy = configured({'inputBudget': 12, 'contextWindow': 400000});
    expect(legacy.budget.input, 400000 - 64000);
    expect(legacy.options.toJson(), isNot(contains('inputBudget')));
    expect(
      () => configured({'maxOutput': 512, 'outputBudget': 513}),
      throwsFormatException,
    );
    expect(
      () => configured({'maxContext': 100, 'contextWindow': 101}),
      throwsFormatException,
    );
    expect(
      configured({'inputBudget': 999, 'contextWindow': 1000}).outputBudget,
      500,
    );
    expect(
      const Gateway(provider: 'Gemini', model: 'gemini-2.5-flash').effort,
      isEmpty,
    );
    expect(
      const Gateway(provider: 'Anthropic', model: 'claude-haiku-4-5').effort,
      isEmpty,
    );
  });

  test('Native protocols remain distinct across reload and custom URLs', () {
    for (final (provider, protocol) in [
      ('Anthropic', 'anthropic'),
      ('Gemini', 'gemini'),
    ]) {
      final model = protocol == 'gemini'
          ? 'gemini-4-carbon'
          : 'claude-sonnet-5-5';
      final g = Gateway(provider: provider, model: model, models: [model]);
      expect(g.responses, isFalse);
      final saved = parseConfig({
        'items': [
          {...g.toJson(), 'provider': '自定义'},
        ],
      }).active;
      expect(saved.protocol, protocol);
      expect(saved.supportsFiles, isTrue);
      expect(saved.supportsImages, isTrue);
      expect(saved.availableTools, contains('web_search'));
    }
    expect(
      () => parseConfig({
        'items': [
          {...const Gateway().toJson(), 'protocol': 'unknown'},
        ],
      }),
      throwsFormatException,
    );
  });

  test('Model tool defaults never affect siblings after restart', () {
    final g = configured({
      'availableTools': ['code_interpreter'],
      'enabledTools': ['code_interpreter'],
    });
    final saved = Book.read(jsonDecode(jsonEncode(Book([g])))).active;
    expect(saved.uses('web_search'), isFalse);
    expect(saved.uses('code_interpreter'), isFalse);
    expect(saved.choose('gpt-6.2-sol').uses('web_search'), isTrue);
    expect(saved.choose('gpt-6.2-sol').uses('code_interpreter'), isFalse);
  });

  test('Invalid model configuration rejects the entire import', () {
    for (final entry in <Json>[
      {'contextWindow': 0},
      {'outputBudget': -1},
      {'outputBudget': 1.5},
      {'outputBudget': 210, 'contextWindow': 210},
      {
        'availableTools': ['web_fetch', 'web_fetch'],
      },
      {
        'availableTools': ['oops'],
      },
      {
        'availableTools': <String>[],
        'enabledTools': ['web_search'],
      },
      {'supportsFiles': 'true'},
    ]) {
      expect(() => configured(entry), throwsFormatException, reason: '$entry');
    }
  });

  test('Custom output cap is sent for each protocol', () {
    final g = configured({'outputBudget': 1234});
    final body = <String, dynamic>{};
    g.applyOptions(body, test: false);
    expect(body['max_output_tokens'], 1234);
    expect(body['include'], contains('web_search_call.action.sources'));
    final chat = Gateway.from({...g.toJson(), 'responses': false});
    final other = <String, dynamic>{};
    chat.applyOptions(other, test: false);
    expect(other['max_completion_tokens'], 1234);
    expect(other, isNot(contains('max_output_tokens')));
  });
}
