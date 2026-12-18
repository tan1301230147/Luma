import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import 'assistant_store.dart';

String localToolState(Gateway gateway, bool inherited) {
  final state = !gateway.tools
      ? '已关闭'
      : !gateway.localTools
      ? '当前模型暂停使用'
      : '已开启';
  return '计算器和本地时间 · ${inherited ? '跟随供应商，' : ''}$state';
}

class AssistantTools extends StatelessWidget {
  final Gateway? target;
  final Map<String, bool> overrides;
  final void Function(String, bool?) onChanged;
  const AssistantTools({
    super.key,
    required this.target,
    required this.overrides,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    const labels = {'local': '本地工具', ...toolLabels};
    final available = target?.availableTools ?? const <String>[];
    final effective = target == null
        ? null
        : AssistantProfile(toolOverrides: overrides).apply(target!);
    return Group([
      for (final entry in labels.entries)
        if (entry.key == 'local' ||
            available.contains(entry.key) ||
            overrides.containsKey(entry.key))
          ListTile(
            title: Text(entry.value),
            subtitle: Text(
              entry.key == 'local' && effective != null
                  ? localToolState(effective, !overrides.containsKey('local'))
                  : [
                      switch (overrides[entry.key]) {
                        null => '跟随设置',
                        true => '开启',
                        false => '关闭',
                      },
                      if (!available.contains(entry.key))
                        '当前模型不可用'
                      else if (!overrides.containsKey(entry.key))
                        target!.enabledTools.contains(entry.key)
                            ? '已开启'
                            : '已关闭',
                    ].join(' · '),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              const choices = ['跟随设置', '开启', '关闭'];
              final current = overrides[entry.key];
              final result = await pickOne(
                context,
                entry.value,
                choices,
                choices[current == null
                    ? 0
                    : current
                    ? 1
                    : 2],
              );
              if (result == null || !context.mounted) return;
              onChanged(entry.key, switch (result) {
                '开启' => true,
                '关闭' => false,
                _ => null,
              });
            },
          ),
    ]);
  }
}

class SkillPermissions extends StatelessWidget {
  final SkillStore store;
  final List<String>? selected;
  final ValueChanged<List<String>?> onChanged;
  const SkillPermissions({
    super.key,
    required this.store,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final items = store.items;
    final count = items
        .where((s) => s.enabled && (selected?.contains(s.id) ?? true))
        .length;
    return ExpansionTile(
      title: const Text('技能 · Skills'),
      subtitle: Text(
        selected == null
            ? '允许所有已启用技能'
            : selected!.isEmpty
            ? '未选择'
            : '已选 ${selected!.length} 个 · $count 个可用',
      ),
      children: [
        SwitchListTile(
          title: const Text('允许所有已启用技能'),
          subtitle: Text('包括以后启用的技能。技能内容可能随请求发送给模型。', style: context.small),
          value: selected == null,
          onChanged: (enabled) => onChanged(enabled ? null : []),
        ),
        if (items.isEmpty) const ListTile(title: Text('请先在「设置 → 技能」中安装并启用技能。')),
        if (selected != null)
          for (final skill in items)
            CheckboxListTile(
              value: selected!.contains(skill.id),
              title: Text(skill.name),
              subtitle: Text(
                skill.enabled ? skill.description : '已停用',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onChanged: !skill.enabled && !selected!.contains(skill.id)
                  ? null
                  : (enabled) {
                      final next = selected!.toSet();
                      if (enabled == true) {
                        next.add(skill.id);
                      } else {
                        next.remove(skill.id);
                      }
                      onChanged(next.toList());
                    },
            ),
        if (selected != null && selected!.isNotEmpty)
          TextButton(onPressed: () => onChanged([]), child: const Text('清空选择')),
      ],
    );
  }
}
