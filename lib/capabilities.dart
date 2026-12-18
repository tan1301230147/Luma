part of 'data.dart';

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
  'web_fetch': '读取网页',
  'code_interpreter': '代码解释器',
};

const presetModels = {
  'OpenAI': [defaultModel, 'gpt-6.2-sol'],
  'DeepSeek': ['deepseek-flash', 'deepseek-v4-pro'],
  'OpenRouter': ['openai/gpt-6.3-astra'],
  'Kimi': ['kimi-k3.1-pro'],
  '通义千问': ['qwen3.6-plus'],
  '硅基流动': ['Qwen/Qwen3-8B'],
};

bool offersResponses(String provider) =>
    !const ['Kimi', '硅基流动'].contains(provider);

/// Describes the wire format the selected provider can use for this model.
class ModelProfile {
  final String provider, model;
  final bool responses;
  const ModelProfile(this.provider, this.model, this.responses);
  String get id => model.toLowerCase().split('/').last;
  bool get astra => id == defaultModel || id.startsWith('$defaultModel-');
  bool get requiredThinking =>
      astra ||
      id.startsWith('gpt-6.2-sol') ||
      id.startsWith('gpt-6.2-astra') ||
      id.startsWith('gpt-6-astra') ||
      id.startsWith('gpt-6.1-sol') ||
      id.startsWith('kimi-k3');
  bool get openAI => provider == 'OpenAI' || provider == '自定义';
  bool get canPersist => astra && responses && openAI;
  bool get searchOnly =>
      id.contains('search-preview') || id.startsWith('gpt-5-search-api');

  List<String> get supported {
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

  List<String> get availableTools {
    switch (provider) {
      case 'OpenRouter':
        return const ['web_search', 'web_fetch'];
      case '通义千问':
        return ['web_search', if (responses) 'web_fetch'];
      case 'DeepSeek':
        if (id == 'deepseek-flash') return const ['web_search', 'web_fetch'];
        if (responses && id == 'deepseek-v4-pro') return const ['web_search'];
        return const [];
      case 'Kimi':
        return responses ? const [] : const ['web_search'];
      case '硅基流动':
        return const [];
      default:
        if (responses) return const ['web_search', 'code_interpreter'];
        return searchOnly ? const ['web_search'] : const [];
    }
  }
}

extension RequestOptions on Gateway {
  bool get persistent => effort == 'persistent';
  bool uses(String name) =>
      apiTools.contains(name) && active.availableTools.contains(name);
  bool get kimiSearch => provider == 'Kimi' && uses('web_search');
  bool get localTools =>
      tools &&
      !(provider == 'DeepSeek' &&
          active.id == 'deepseek-flash' &&
          (uses('web_search') || uses('web_fetch'))) &&
      !active.searchOnly;

  /// Applied once to both AIMux and direct SSE payloads. Preserve SDK functions.
  void applyOptions(Json body, {required bool test}) {
    final level = effort;
    if (responses) body['store'] = false;
    if (persistent && !test) {
      body['reasoning'] = {
        'experimental': {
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
        body['reasoning'] = {'effort': level};
      } else if (provider == 'DeepSeek') {
        body['thinking'] = {'type': level == 'none' ? 'disabled' : 'enabled'};
        if (level != 'none') body['reasoning_effort'] = level;
      } else {
        body['reasoning_effort'] = level;
      }
    }
    if (test) {
      body.remove('tools');
      return;
    }
    final hosted = <Json>[];
    if (persistent) hosted.add({'type': 'clock'});
    if (uses('web_search') && !kimiSearch) {
      if (provider == '通义千问' && !responses) {
        body['enable_search'] = true;
      } else if (!responses && active.searchOnly && active.openAI) {
        body['web_search_options'] = <String, dynamic>{};
      } else {
        hosted.add({
          'type': switch (provider) {
            'OpenRouter' => 'openrouter:web_search',
            'DeepSeek' when active.id == 'deepseek-flash' =>
              'deepseek_web_search',
            _ => 'web_search',
          },
        });
      }
    }
    if (uses('web_fetch')) {
      hosted.add({
        'type': switch (provider) {
          'OpenRouter' => 'openrouter:web_fetch',
          'DeepSeek' => 'deepseek_read_url',
          _ => 'web_extractor',
        },
      });
    }
    if (uses('code_interpreter')) {
      hosted.add({
        'type': 'code_interpreter',
        'container': {'type': 'auto'},
      });
    }
    if (hosted.isNotEmpty) {
      body['tools'] = [...?body['tools'] as List?, ...hosted];
    }
  }
}
