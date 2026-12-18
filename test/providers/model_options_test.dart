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
  test('Provider presets distinguish image support from context capacity', () {
    const flash = Gateway(
      provider: 'DeepSeek',
      model: 'deepseek-flash',
      responses: false,
    );
    expect(flash.contextWindow, 1048576);
    expect(flash.supportsImages, isTrue);
    final pro = flash.choose('deepseek-v4-pro');
    expect(pro.contextWindow, 1048576);
    expect(pro.supportsImages, isFalse);
    expect(const Gateway(model: 'qwen3.6-plus').contextWindow, 1000000);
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

  test('Defaults respect smaller provider and known input/output limits', () {
    const ordinary = Gateway();
    expect(ordinary.inputBudget, 262144);
    expect(ordinary.outputBudget, 32768);
    final restricted = ordinary.choose('gpt-4o');
    expect(restricted.contextWindow, 128000);
    expect(restricted.inputBudget, 111616);
    expect(restricted.outputBudget, 16384);
    expect(() => configured({'inputBudget': 922001}), throwsFormatException);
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
      1,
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
    expect(saved.uses('code_interpreter'), isTrue);
    expect(saved.choose('gpt-6.2-sol').uses('web_search'), isTrue);
    expect(saved.choose('gpt-6.2-sol').uses('code_interpreter'), isFalse);
  });

  test('Invalid model configuration rejects the entire import', () {
    for (final entry in <Json>[
      {'contextWindow': 0},
      {'inputBudget': -1},
      {'outputBudget': 1.5},
      {'inputBudget': 200, 'outputBudget': 20, 'contextWindow': 210},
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
