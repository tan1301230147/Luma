import 'package:material_ui/material_ui.dart';

import '../../services/skills/skill_store.dart';
import '../../style.dart';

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
      title: Row(
        children: [
          const Expanded(child: Text('Skills')),
          Text(
            selected == null ? '全部 · $count' : '${selected!.length}',
            style: context.small,
          ),
        ],
      ),
      children: [
        LumaSwitchRow(
          title: const Text('允许所有已启用技能'),
          subtitle: Text('包括以后启用的技能。技能内容可能随请求发送给模型。', style: context.small),
          value: selected == null,
          onChanged: (enabled) => onChanged(enabled ? null : []),
        ),
        if (items.isEmpty)
          const LumaRow(title: Text('请先在「设置 → Skills」中导入并启用技能。')),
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
