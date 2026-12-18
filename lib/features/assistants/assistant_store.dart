import 'package:flutter/foundation.dart';

import '../../data.dart';

/// Provider credentials and capabilities live in Book, never in a profile.
class AssistantProfile {
  final String id, name, prompt, language, style;
  final String providerId, model, effort;
  final Map<String, bool> toolOverrides;
  final List<String>? skillIds;
  final List<String> mcpServerIds, mcpToolIds;

  const AssistantProfile({
    this.id = 'default',
    this.name = 'Luma',
    this.prompt = '',
    this.language = '',
    this.style = '',
    this.providerId = '',
    this.model = '',
    this.effort = '',
    this.toolOverrides = const {},
    this.skillIds = const [],
    this.mcpServerIds = const [],
    this.mcpToolIds = const [],
  });

  Json toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
    'language': language,
    'style': style,
    'providerId': providerId,
    'model': model,
    'effort': effort,
    'toolOverrides': toolOverrides,
    'skillIds': skillIds,
    'mcpServerIds': mcpServerIds,
    'mcpToolIds': mcpToolIds,
  };

  factory AssistantProfile.fromJson(Json data) {
    List<String> ids(String key) =>
        List<String>.unmodifiable(data[key] ?? const []);
    final profile = AssistantProfile(
      id: data['id'],
      name: data['name'],
      prompt: data['prompt'] ?? '',
      language: data['language'] ?? '',
      style: data['style'] ?? '',
      providerId: data['providerId'] ?? '',
      model: data['model'] ?? '',
      effort: data['effort'] ?? '',
      toolOverrides: Map<String, bool>.unmodifiable(
        data['toolOverrides'] ?? const {},
      ),
      skillIds: data.containsKey('skillIds') && data['skillIds'] == null
          ? null
          : ids('skillIds'),
      mcpServerIds: ids('mcpServerIds'),
      mcpToolIds: ids('mcpToolIds'),
    );
    if (profile.id.isEmpty ||
        profile.name.trim().isEmpty ||
        profile.toolOverrides.keys.any(
          (k) => k != 'local' && !toolLabels.containsKey(k),
        ) ||
        profile.effort.isNotEmpty && !efforts.containsKey(profile.effort)) {
      throw const FormatException('助手配置无效');
    }
    return profile;
  }

  /// Apply only when starting or switching assistants, before per-chat choices.
  Book defaults(Book book) {
    final index = providerId.isEmpty
        ? book.index
        : book.items.indexWhere((g) => g.id == providerId);
    if (index < 0) return book;
    var g = book.items[index];
    if (model.isNotEmpty && !g.ids.contains(model)) return book;
    if (model.isNotEmpty) {
      g = g.choose(model);
    } else if (providerId.isNotEmpty) {
      g = g.choose(g.defaultId);
    }
    if (effort.isNotEmpty) g = g.tune(effort);
    if (index == book.index && identical(g, book.active)) return book;
    return book.put(index, g);
  }

  String instructions(Gateway g) => [
    prompt.trim().isEmpty ? g.instructions : prompt.trim(),
    if (language.trim().isNotEmpty) '回复语言：${language.trim()}',
    if (style.trim().isNotEmpty) '回复风格：${style.trim()}',
  ].join('\n');

  /// Request-only overlay. The model/protocol remains the final tool allowlist.
  Gateway apply(Gateway g) {
    if (prompt.isEmpty &&
        language.isEmpty &&
        style.isEmpty &&
        toolOverrides.isEmpty) {
      return g;
    }
    var request = Gateway.from({
      ...g.toJson(),
      'prompt': instructions(g),
      'tools': toolOverrides['local'] ?? g.tools,
    });
    if (toolOverrides.keys.any(toolLabels.containsKey)) {
      request = request.withTools([
        for (final tool in g.availableTools)
          if (toolOverrides[tool] ?? g.enabledTools.contains(tool)) tool,
      ]);
    }
    return request;
  }
}

class AssistantStore extends ChangeNotifier {
  final Vault vault;
  AssistantStore(this.vault);

  List<AssistantProfile> _profiles = const [AssistantProfile()];
  String _selected = 'default';
  bool _loaded = false, _saving = false;
  bool get loaded => _loaded;
  List<AssistantProfile> get profiles => _profiles;
  AssistantProfile get active => byId(_selected);
  AssistantProfile byId(String? id) => _profiles.firstWhere(
    (profile) => profile.id == (id ?? _selected),
    // A deleted profile must never inherit a different profile's grants.
    orElse: () => const AssistantProfile(),
  );

  Future<void> load() async {
    if (_loaded) return;
    final raw = await vault.read('assistants');
    if (raw != null) {
      final list = (raw['profiles'] as List)
          .map((item) => AssistantProfile.fromJson(item as Json))
          .toList();
      final ids = list.map((p) => p.id).toSet();
      if (ids.length != list.length ||
          !ids.contains('default') ||
          !ids.contains(raw['selected'])) {
        throw const FormatException('助手列表无效');
      }
      _selected = raw['selected'];
      _profiles = List.unmodifiable(list);
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _write(List<AssistantProfile> next, String selected) async {
    if (!_loaded || _saving) throw StateError('助手尚未就绪');
    if (!next.any((p) => p.id == selected)) throw StateError('助手已移除');
    _saving = true;
    try {
      await vault.save('assistants', {
        'selected': selected,
        'profiles': next.map((p) => p.toJson()).toList(),
      });
      _profiles = List.unmodifiable(next);
      _selected = selected;
      notifyListeners();
    } finally {
      _saving = false;
    }
  }

  Future<void> save(AssistantProfile profile) async {
    final next = [...profiles];
    final index = next.indexWhere((p) => p.id == profile.id);
    final copy = AssistantProfile.fromJson(profile.toJson());
    if (index < 0) {
      next.add(copy);
    } else {
      next[index] = copy;
    }
    await _write(next, _selected);
  }

  Future<void> select(String id) => _write(profiles, id);

  Future<void> remove(String id) async {
    if (id == 'default') throw StateError('保留默认助手');
    await _write(
      profiles.where((p) => p.id != id).toList(),
      _selected == id ? 'default' : _selected,
    );
  }
}
