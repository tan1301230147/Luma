import 'package:flutter/foundation.dart';

import '../../data.dart';

part 'assistant_migration.dart';
part 'assistant_prompt.dart';

/// Provider credentials and capabilities live in Book, never in a profile.
class AssistantProfile {
  final String id, name, prompt, language, style;
  final String providerId, model;
  final List<String>? skillIds;
  final List<String> mcpServerIds, mcpToolIds;

  const AssistantProfile({
    this.id = 'default',
    this.name = 'Luma',
    this.prompt = defaultPrompt,
    this.language = '',
    this.style = '',
    this.providerId = '',
    this.model = '',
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
    'skillIds': skillIds,
    'mcpServerIds': mcpServerIds,
    'mcpToolIds': mcpToolIds,
  };

  factory AssistantProfile.fromJson(Json data) {
    List<String> ids(String key) {
      final values = List<String>.unmodifiable(data[key] ?? const []);
      if (values.any((v) => v.trim().isEmpty) ||
          values.toSet().length != values.length) {
        throw const FormatException('助手授权无效');
      }
      return values;
    }

    final profile = AssistantProfile(
      id: data['id'],
      name: data['name'],
      prompt: _role(data['prompt'] ?? ''),
      language: data['language'] ?? '',
      style: data['style'] ?? '',
      providerId: data['providerId'] ?? '',
      model: (data['model'] as String? ?? '').trim(),
      skillIds: data.containsKey('skillIds') && data['skillIds'] == null
          ? null
          : ids('skillIds'),
      mcpServerIds: ids('mcpServerIds'),
      mcpToolIds: ids('mcpToolIds'),
    );
    if (profile.id.trim().isEmpty ||
        profile.name.trim().isEmpty ||
        profile.providerId.isEmpty && profile.model.isNotEmpty) {
      throw const FormatException('助手配置无效');
    }
    return profile;
  }

  bool unavailable(Book book) =>
      (model.isNotEmpty || providerId.isNotEmpty) &&
      !book.items.any((g) => g.id == providerId && g.ids.contains(model));

  /// Never resolve the same model ID at another provider.
  Book defaults(Book book) {
    if (model.isEmpty || unavailable(book)) return book;
    final index = book.items.indexWhere((g) => g.id == providerId);
    return book.put(index, book.items[index].choose(model));
  }

  String instructions(
    Gateway g, {
    String question = '',
    bool hasFunctions = false,
    String skillPrompt = '',
  }) => _instructions(this, g, question, hasFunctions, skillPrompt);

  /// Request-only role. Tool rules are added after planning the actual turn.
  Gateway apply(Gateway g) => g.withPrompt(_baseInstructions(this));
}

class AssistantStore extends ChangeNotifier {
  final Vault vault;
  final Future<void> Function()? reload;
  AssistantStore(this.vault, {this.reload});

  List<AssistantProfile> _profiles = const [AssistantProfile()];
  String _selected = 'default';
  bool _loaded = false, _saving = false;
  bool get loaded => _loaded;
  bool _migrationPending = false;
  bool get migrationPending => _migrationPending;
  List<String> _changes = const [];
  List<String> get migrationChanges => _changes;
  List<String> get warnings => [
    if (migrationPending) '配置迁移未保存，原文件已保留，请在助手页重试',
    if (_changes.length > 1 || _changes.any((line) => line.length > 65))
      '已按旧权限限制 ${_changes.length} 个模型，请在助手页查看迁移详情'
    else
      ..._changes,
  ];
  List<AssistantProfile> get profiles => _profiles;
  AssistantProfile get active => byId(_selected);
  AssistantProfile byId(String? id) => _profiles.firstWhere(
    (profile) => profile.id == (id ?? _selected),
    // A deleted profile must never inherit a different profile's grants.
    orElse: () => const AssistantProfile(),
  );

  Future<void> load() async {
    if (_loaded && !migrationPending) return;
    await loadWithBook(Book.read(await vault.read('gateway')));
  }

  Future<Book> loadWithBook(Book book) async {
    _loaded = false;
    final raw = await vault.read('assistants') as Json?;
    final migration = _prepare(book, raw);
    final next = migration.book;
    final profiles = migration.profiles;
    final selected = migration.selected;
    final notices = migration.notices;
    bool pending = false;
    if (migration.changed) {
      final config = next.toJson();
      parseConfig(config);
      final assistants = _document(profiles, selected);
      try {
        await vault.migrateProfiles(config, assistants);
      } catch (_) {
        // Keep the conservative in-memory choices. Never write an individual
        // profile over the source before the two documents commit together.
        pending = true;
      }
    }
    _migrationPending = pending;
    _changes = List.unmodifiable(notices);
    _selected = selected;
    _profiles = List.unmodifiable(profiles);
    _loaded = true;
    notifyListeners();
    return next;
  }

  Future<void> _write(List<AssistantProfile> next, String selected) async {
    if (!_loaded || _saving || migrationPending) throw StateError('助手尚未就绪');
    if (!next.any((p) => p.id == selected)) throw StateError('助手已移除');
    _saving = true;
    try {
      await vault.save('assistants', _document(next, selected));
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
    if (next.any((p) => p.id != copy.id && p.name.trim() == copy.name.trim())) {
      throw const FormatException('已有同名助手');
    }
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
