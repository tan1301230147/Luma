import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../data.dart';

part 'skill_match.dart';

const maxSkillFile = 128 * 1024;
const maxSkillBundle = 2 * 1024 * 1024;
const maxSkillFiles = 128;

String checkedSkillPath(String path) {
  if (path.length > 512 ||
      path.contains(RegExp(r'[\x00-\x1f\\:]')) ||
      path.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
    throw const FormatException('技能包内含不安全的路径');
  }
  return path;
}

bool isReference(String path) =>
    path.startsWith('references/') &&
    RegExp(
      r'\.(md|txt|csv|json|yaml|yml)$',
      caseSensitive: false,
    ).hasMatch(path);

bool isSkillScript(String path) =>
    path.startsWith('scripts/') &&
    path.endsWith('.py') &&
    !path.split('/').any((part) => part.startsWith('.'));

class LumaSkill {
  LumaSkill({
    required this.name,
    required this.description,
    required this.body,
    required this.source,
    this.folder = '',
    this.mirror = '',
    this.enabled = false,
    this.automatic = true,
    this.id = '',
    Map<String, String> references = const {},
    Map<String, String> scripts = const {},
  }) : scripts = Map.unmodifiable(scripts),
       references = Map.unmodifiable(references) {
    if (!RegExp(r'^[\p{L}\p{N}_-]{1,64}$', unicode: true).hasMatch(name) ||
        description.trim().isEmpty ||
        description.length > 1024 ||
        body.trim().isEmpty ||
        utf8.encode(body).length > maxSkillFile ||
        source.isEmpty ||
        source.length > 2048 ||
        references.length + scripts.length >= maxSkillFiles ||
        scripts.keys.any((key) => !isSkillScript(checkedSkillPath(key))) ||
        scripts.values.any((v) => utf8.encode(v).length > maxSkillFile) ||
        references.keys.any((key) => !isReference(checkedSkillPath(key))) ||
        references.values.any((v) => utf8.encode(v).length > maxSkillFile) ||
        size > maxSkillBundle) {
      throw const FormatException('请检查技能名称、描述、正文、脚本和参考资料');
    }
    if (folder.isNotEmpty) checkedSkillPath(folder);
  }

  final String id, name, description, body, source, folder, mirror;
  final Map<String, String> references, scripts;
  final bool enabled, automatic;

  int get size => [
    body,
    ...references.values,
    ...scripts.values,
  ].fold(0, (total, s) => total + utf8.encode(s).length);

  factory LumaSkill.fromJson(Json data) => LumaSkill(
    id: data['id'] as String,
    name: data['name'] as String,
    description: data['description'] as String,
    body: data['body'] as String,
    source: data['source'] as String,
    folder: data['folder'] as String,
    mirror: data['mirror'] as String,
    enabled: data['enabled'] as bool,
    automatic: data['automatic'] as bool,
    references: Map<String, String>.from(data['references'] as Map),
    scripts: Map<String, String>.from(data['scripts'] as Map? ?? const {}),
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'body': body,
    'source': source,
    'folder': folder,
    'mirror': mirror,
    'enabled': enabled,
    'automatic': automatic,
    'references': references,
    if (scripts.isNotEmpty) 'scripts': scripts,
  };

  LumaSkill _with({String? id, bool? enabled, bool? automatic}) => LumaSkill(
    id: id ?? this.id,
    name: name,
    description: description,
    body: body,
    source: source,
    folder: folder,
    mirror: mirror,
    enabled: enabled ?? this.enabled,
    automatic: automatic ?? this.automatic,
    references: references,
    scripts: scripts,
  );
}

class SkillStore extends ChangeNotifier {
  SkillStore(this._vault);
  final Vault _vault;
  List<LumaSkill> _items = const [];
  List<LumaSkill> get items => _items;
  bool _loaded = false;
  bool get loaded => _loaded;
  bool _saving = false;
  bool get saving => _saving;

  Future<void> load() async {
    if (_loaded) return;
    final raw = await _vault.read('skills');
    final list = raw == null
        ? <LumaSkill>[]
        : (raw as List).map((e) => LumaSkill.fromJson(e as Json)).toList();
    if (list.any((item) => item.id.isEmpty) ||
        list.map((item) => item.id).toSet().length != list.length) {
      throw const FormatException('技能记录异常');
    }
    _items = List.unmodifiable(list);
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save(List<LumaSkill> next) async {
    if (!_loaded || _saving) throw StateError('技能尚未就绪');
    _saving = true;
    notifyListeners();
    try {
      await _vault.save('skills', next.map((item) => item.toJson()).toList());
      _items = List.unmodifiable(next);
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> install(
    LumaSkill preview, {
    bool enabled = false,
    bool automatic = true,
    String? replace,
  }) async {
    final index = _items.indexWhere((s) => s.id == replace);
    if (replace != null &&
        (index == -1 || _items[index].name != preview.name)) {
      throw const FormatException('更新时请选择同名技能');
    }
    if (_items.any(
      (s) =>
          s.name.toLowerCase() == preview.name.toLowerCase() && s.id != replace,
    )) {
      throw const FormatException('该技能已存在，请从详情页更新');
    }
    final rng = Random.secure();
    final item = preview._with(
      id:
          replace ??
          base64Url.encode(List.generate(12, (_) => rng.nextInt(256))),
      enabled: enabled,
      automatic: automatic,
    );
    final list = [..._items];
    if (index == -1) {
      list.add(item);
    } else {
      list[index] = item;
    }
    await _save(list);
  }

  Future<void> configure(String id, {bool? enabled, bool? automatic}) => _save([
    for (final s in _items)
      if (s.id == id) s._with(enabled: enabled, automatic: automatic) else s,
  ]);

  Future<void> remove(String id) =>
      _save(_items.where((s) => s.id != id).toList());

  List<LumaSkill> match(String query, {Iterable<String>? skillIds}) => _match(
    _items.where(
      (s) => s.enabled && (skillIds == null || skillIds.contains(s.id)),
    ),
    query,
  );

  String promptFor(String query, {Iterable<String>? skillIds}) =>
      skillInstructions(match(query, skillIds: skillIds), query);
}
