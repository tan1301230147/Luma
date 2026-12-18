import 'package:material_ui/material_ui.dart';

import '../../style.dart';
import 'assistant_store.dart';

export 'assistant_store.dart';

Future<AssistantProfile?> showAssistantPicker(
  BuildContext context,
  AssistantStore store, {
  String? selectedId,
  bool reviewing = false,
}) => panel<AssistantProfile>(
  context,
  Builder(
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Text(
            reviewing ? '查看助手权限' : '切换助手',
            style: context.strong.copyWith(fontSize: 18),
          ),
        ),
        for (final p in store.profiles)
          AssistantTile(
            profile: p,
            selected: p.id == (selectedId ?? store.active.id),
            onTap: () => Navigator.pop(ctx, p),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Text(
            reviewing ? '查看权限不会更改默认助手。' : '在「设置 → 助手」中新增助手、调整权限。',
            style: context.small,
          ),
        ),
      ],
    ),
  ),
);

class AssistantTile extends StatelessWidget {
  final AssistantProfile profile;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  const AssistantTile({
    super.key,
    required this.profile,
    required this.selected,
    required this.onTap,
    this.trailing,
  });
  @override
  Widget build(BuildContext context) {
    final summary = [
      profile.language,
      profile.style,
      profile.model,
    ].where((s) => s.isNotEmpty).join(' · ');
    return ListTile(
      selected: selected,
      selectedTileColor: context.mist,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: Icon(selected ? Icons.check_circle_rounded : Icons.face_rounded),
      title: Text(profile.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        summary.isEmpty ? '跟随当前模型' : summary,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
