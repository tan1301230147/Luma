part of 'assistant_store.dart';

Json _document(List<AssistantProfile> profiles, String selected) => {
  'version': 2,
  'selected': selected,
  'profiles': profiles.map((p) => p.toJson()).toList(),
};

({
  Book book,
  List<AssistantProfile> profiles,
  String selected,
  List<String> notices,
  bool changed,
})
_prepare(Book book, Json? raw) {
  if (raw != null && raw.containsKey('version') && raw['version'] != 2) {
    throw const FormatException('助手配置版本无效');
  }
  final legacy = raw?['version'] == null;
  final selected = raw == null ? 'default' : raw['selected'] as String;
  final items = raw == null
      ? <Json>[
          {'id': 'default', 'name': 'Luma'},
        ]
      : (raw['profiles'] as List).cast<Json>();
  final profiles = <AssistantProfile>[];
  final ids = <String>{};
  final names = <String>{};
  final denied = <String>{};
  final requested = <String>{};
  for (final item in items) {
    final data = {...item};
    if (legacy) {
      final id = data['providerId'] ?? '';
      final model = (data['model'] as String? ?? '').trim();
      final provider = id == ''
          ? book.active
          : book.items.where((g) => g.id == id).firstOrNull;
      if (id == '' && model != '') data['providerId'] = book.active.id;
      if (model == '' && id != '' && provider != null) {
        data['model'] = provider.defaultId;
      }
      if ((data['prompt'] as String? ?? '').trim().isEmpty) {
        data['prompt'] = provider?.instructions ?? defaultPrompt;
      }
      final overrides = Map<String, bool>.from(
        data['toolOverrides'] ?? const {},
      );
      validateToolNames(
        overrides.keys.where((key) => key != 'local').toList(),
        'toolOverrides',
      );
      for (final entry in overrides.entries) {
        final target = entry.value ? requested : denied;
        if (entry.key == 'local') {
          target.addAll(const ['function', 'skill_python', 'local_time']);
        } else if (toolLabels.containsKey(entry.key)) {
          target.add(entry.key);
        }
      }
    }
    final profile = AssistantProfile.fromJson(data);
    if (!ids.add(profile.id) || !names.add(profile.name.trim())) {
      throw const FormatException('助手列表包含重复项');
    }
    profiles.add(profile);
  }
  if (!ids.contains('default') || !ids.contains(selected)) {
    throw const FormatException('助手列表无效');
  }
  final changed =
      (legacy && raw != null) ||
      book.items.any((g) => g.needsToolMigration || g.prompt.isNotEmpty);
  final notices = <String>[];
  final next = changed
      ? Book(
          [
            for (final g in book.items)
              _mergeChoices(g, denied, requested, notices),
          ],
          book.index,
          book.titleGeneration,
        )
      : book;
  return (
    book: next,
    profiles: profiles,
    selected: selected,
    notices: notices,
    changed: changed,
  );
}

Gateway _mergeChoices(
  Gateway original,
  Set<String> denied,
  Set<String> requested,
  List<String> notices,
) {
  // A legacy override also applied when the user manually switched models.
  // Never let a positive override unlock an option disabled at the model.
  final data = original.toJson()..remove('prompt');
  final options = data['modelOptions'] as Json;
  for (final model in original.ids) {
    final available = original.profile(model).availableTools;
    final current = options[model] as Json? ?? const {};
    final selected =
        (current['enabledTools'] as List?)?.cast<String>() ?? available;
    final disabled = selected.where(denied.contains).toSet();
    if (disabled.isNotEmpty) {
      options[model] = {
        ...current,
        'enabledTools': selected.where((t) => !denied.contains(t)).toList(),
      };
    }
    final affected = {
      ...disabled,
      for (final t in requested)
        if (available.contains(t) && !selected.contains(t)) t,
    };
    if (affected.isNotEmpty) {
      final labels = affected.map((t) => toolLabels[t]).join('、');
      notices.add('${original.name} · $model 已按旧权限关闭$labels，可在编辑模型时重新开启');
    }
  }
  return Gateway.from(data);
}
