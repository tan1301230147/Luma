part of 'gateway.dart';

const efforts = {
  'none': '关闭',
  'enabled': '开启',
  'minimal': '极低',
  'low': '低',
  'medium': '中',
  'high': '高',
  'xhigh': '极高',
  'max': '最高',
  'persistent': '持续',
};

const toolLabels = {
  'web_search': '联网搜索',
  'tool_search': '工具搜索',
  'function': '函数调用',
  'skill_python': 'Python 沙箱',
  'local_time': '获取本地时间',
  'ask_user': '询问用户',
  'show_result': '展示结果卡片',
};

const _interactiveTools = ['ask_user', 'show_result'];
const _functionTools = [
  'function',
  'skill_python',
  'local_time',
  ..._interactiveTools,
];

const presetModels = {
  'OpenAI': [defaultModel, 'gpt-6.2-sol'],
  'Anthropic': ['claude-sonnet-5-5', 'claude-opus-5-5', 'claude-haiku-5-5'],
  'Gemini': ['gemini-4-carbon', 'gemini-4-neon'],
};

bool offersResponses(String provider) =>
    !const ['Kimi', '硅基流动', 'Gemini', 'Anthropic'].contains(provider);

/// Describes the wire format the selected provider can use for this model.
class ModelProfile {
  final String provider, model;
  final bool responses;
  final String? _protocol;
  const ModelProfile(
    this.provider,
    this.model,
    this.responses, [
    this._protocol,
  ]);
  bool get anthropic =>
      _protocol == 'anthropic' ||
      (_protocol == null && provider == 'Anthropic');
  bool get gemini =>
      _protocol == 'gemini' || (_protocol == null && provider == 'Gemini');
  String get id => model.toLowerCase().split('/').last;
  bool get astra => id == defaultModel || id.startsWith('$defaultModel-');
  bool get requiredThinking =>
      astra ||
      id.startsWith('gpt-6.2-sol') ||
      id.startsWith('gpt-6.2-astra') ||
      id.startsWith('gpt-6-astra') ||
      id.startsWith('gpt-6.1-sol') ||
      id.startsWith('kimi-k3');
  bool get openAI =>
      !anthropic && !gemini && (provider == 'OpenAI' || provider == '自定义');
  bool get canPersist => astra && responses && openAI;
  bool get searchOnly =>
      id.contains('search-preview') || id.startsWith('gpt-5-search-api');

  List<String> get supported {
    if (gemini && RegExp(r'^gemini-[012](?:[.-]|$)').hasMatch(id)) {
      return const [];
    }
    if (anthropic &&
        !RegExp(
          r'^claude-(?:(?:opus|fable|sonnet|haiku)-5(?:-|$)|opus-4-[5-9]|sonnet-4-[6-9])',
        ).hasMatch(id)) {
      return const [];
    }
    if (anthropic || gemini) return const ['low', 'medium', 'high'];
    if (id.startsWith('kimi-k3')) return const ['low', 'high', 'max'];
    if (requiredThinking) {
      return [
        'low',
        'medium',
        'high',
        'xhigh',
        if (provider != 'OpenRouter') 'max',
        if (canPersist) 'persistent',
      ];
    }
    if (provider == 'DeepSeek') return const ['none', 'low', 'high', 'max'];
    if (provider == 'Kimi' || provider == '通义千问' || provider == '硅基流动') {
      return const ['none', 'enabled'];
    }
    if (searchOnly) return const [];
    return [
      'none',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      if (provider != 'OpenRouter') 'max',
    ];
  }

  // Leave unknown models alone until the user explicitly enables reasoning.
  bool get known =>
      anthropic && id.startsWith('claude-') ||
      gemini && id.startsWith('gemini-4-') ||
      requiredThinking ||
      provider == 'DeepSeek' ||
      provider == 'Kimi' && id.startsWith('kimi-k2.') ||
      (provider == '通义千问' || provider == '硅基流动') &&
          id.startsWith('qwen3') &&
          !id.contains('thinking') &&
          !id.contains('instruct') ||
      !searchOnly && (id.startsWith('gpt-5') || id.startsWith('gpt-6'));

  List<String> allowed(List<String>? configured, String? saved) {
    final all = supported;
    if (configured != null) return all.where(configured.contains).toList();
    return known || all.contains(saved) ? all : const [];
  }

  String initial(List<String> levels, String? saved) {
    if (levels.contains(saved)) return saved!;
    for (final level in ['medium', 'high', 'enabled']) {
      if (levels.contains(level)) return level;
    }
    return levels.firstOrNull ?? '';
  }

  bool get supportsWebSearch {
    if (gemini || anthropic) return true;
    return switch (provider) {
      'OpenRouter' || '通义千问' => true,
      'DeepSeek' =>
        id == 'deepseek-flash' || responses && id == 'deepseek-v4-pro',
      'Kimi' => !responses,
      '硅基流动' => false,
      _ => responses || searchOnly,
    };
  }

  List<String> get availableTools => [
    if (supportsWebSearch) 'web_search',
    if (openAI && responses && astra) 'tool_search',
    if (!searchOnly) ..._functionTools,
  ];

  bool get supportsVerbosity =>
      responses &&
      openAI &&
      RegExp(
        r'^gpt-(?:5(?:\.[1-5])?(?:-mini|-nano)?|6(?:\.[1-3])?-(?:sol|astra|terra))(?:-\d{4}-\d\d-\d\d)?$',
      ).hasMatch(id);

  bool get supportsSummary =>
      responses &&
      openAI &&
      const {
        defaultModel,
        'o4-mini',
        'gpt-5.2',
      }.contains(id.replaceFirst(RegExp(r'-\d{4}-\d\d-\d\d$'), ''));
}

extension RequestOptions on Gateway {
  bool get persistent => effort == 'persistent';
  bool uses(String name) => enabledTools.contains(name);
  bool get replayHosted => uses('tool_search');
  bool get kimiSearch => provider == 'Kimi' && uses('web_search');
  bool get localTools => uses('function');

  /// Applied once to both AIMux and direct SSE payloads. Preserve SDK functions.
  void applyOptions(Json body, {required bool test, bool ask = false}) {
    final level = effort;
    if (responses) {
      body['store'] = false;
      if (ask) body['instructions'] = instructions;
      // A reused SDK body must not carry chat-only options into a probe.
      for (final (field, key) in [
        ('reasoning', 'summary'),
        ('text', 'verbosity'),
      ]) {
        if (body[field] case final Map existing
            when existing.containsKey(key)) {
          final rest = {...existing}..remove(key);
          if (rest.isEmpty) {
            body.remove(field);
          } else {
            body[field] = rest;
          }
        }
      }
    }
    if (persistent && !test) {
      final reasoning = {...?body['reasoning'] as Map?}..remove('effort');
      body['reasoning'] = {
        ...reasoning,
        'experimental': {
          ...?reasoning['experimental'] as Map?,
          'persistent': {'deadline': '24h'},
        },
      };
      body['include'] = {
        ...?body['include'] as List?,
        'reasoning.encrypted_content',
      }.toList();
    } else if (level.isNotEmpty && !persistent) {
      if (level == 'enabled' ||
          (level == 'none' && active.supported.contains('enabled'))) {
        if (provider == 'Kimi') {
          body['thinking'] = {'type': level == 'none' ? 'disabled' : 'enabled'};
        } else {
          body['enable_thinking'] = level != 'none';
        }
      } else if (responses || provider == 'OpenRouter') {
        body['reasoning'] = {...?body['reasoning'] as Map?, 'effort': level};
      } else if (provider == 'DeepSeek') {
        body['thinking'] = {'type': level == 'none' ? 'disabled' : 'enabled'};
        if (level != 'none') body['reasoning_effort'] = level;
      } else {
        body['reasoning_effort'] = level;
      }
    }
    if (!test && !_probe && !ask && active.supportsVerbosity) {
      body['text'] = {...?body['text'] as Map?, 'verbosity': 'high'};
    }
    if (!test && !_probe && !ask && active.supportsSummary && level != 'none') {
      body['reasoning'] = {
        ...?body['reasoning'] as Map?,
        'summary': 'detailed',
      };
    }
    final capKey = responses
        ? 'max_output_tokens'
        : provider == 'OpenAI'
        ? 'max_completion_tokens'
        : 'max_tokens';
    body[capKey] = outputBudget;
    if (test || ask) {
      body.remove('tools');
      return;
    }
    if (!localTools) body.remove('tools');
    final hosted = <Json>[];
    // Only defer functions AIMux already exposed for this step. In particular,
    // the final step and requests without authorized functions need no search.
    final declared = body['tools'] as List?;
    if (uses('tool_search') &&
        declared != null &&
        declared.any((t) => t['type'] == 'function')) {
      body['tools'] = [
        for (final tool in declared)
          if (tool['type'] == 'function')
            {...tool as Map, 'defer_loading': true}
          else
            tool,
      ];
      hosted.add({'type': 'tool_search'});
    }
    if (persistent) hosted.add({'type': 'clock'});
    if (uses('web_search') && !kimiSearch) {
      if (responses && active.openAI) {
        body['include'] = {
          ...?body['include'] as List?,
          'web_search_call.action.sources',
        }.toList();
      }
      if (provider == '通义千问' && !responses) {
        body['enable_search'] = true;
      } else if (!responses && active.searchOnly && active.openAI) {
        body['web_search_options'] = <String, dynamic>{};
      } else {
        hosted.add({
          if (responses && active.openAI) 'search_context_size': 'low',
          'type': switch (provider) {
            'OpenRouter' => 'openrouter:web_search',
            'DeepSeek' when active.id == 'deepseek-flash' =>
              'deepseek_web_search',
            _ => 'web_search',
          },
        });
      }
    }
    if (replayHosted) {
      body['include'] = {
        ...?body['include'] as List?,
        'reasoning.encrypted_content',
      }.toList();
    }
    if (hosted.isNotEmpty) {
      body['tools'] = [...?body['tools'] as List?, ...hosted];
    }
  }
}
