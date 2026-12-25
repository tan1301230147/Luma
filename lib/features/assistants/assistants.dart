import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';
import 'assistant_store.dart';

export 'assistant_store.dart';

Future<AssistantProfile?> showAssistantPicker(
  BuildContext context,
  AssistantStore store, {
  String? selectedId,
  Book? book,
}) => panel<AssistantProfile>(
  context,
  Builder(
    builder: (ctx) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Text('切换助手', style: context.strong.copyWith(fontSize: 18)),
        ),
        for (final p in store.profiles)
          AssistantTile(
            profile: p,
            book: book,
            selected: p.id == (selectedId ?? store.active.id),
            onTap: () {
              if (book != null && p.unavailable(book)) {
                toast(ctx, '默认模型已失效，请编辑助手并重新选择');
                return;
              }
              Navigator.pop(ctx, p);
            },
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Text('在「设置 → 助手」中新增助手或编辑角色。', style: context.small),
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
  final Book? book;
  const AssistantTile({
    super.key,
    required this.profile,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.book,
  });
  @override
  Widget build(BuildContext context) {
    final source = book;
    final summary = source != null && profile.unavailable(source)
        ? '模型已失效，请重新选择'
        : profile.model.isEmpty
        ? '跟随当前模型'
        : source == null
        ? profile.model
        : '${profile.model} · ${source.items.firstWhere((g) => g.id == profile.providerId).name}';
    return LumaRow(
      selected: selected,

      leading: Icon(
        selected
            ? Icons.check_circle_outline_rounded
            : Icons.person_outline_rounded,
        size: 20,
        color: selected ? context.accent : context.secondary,
        semanticLabel: selected ? (trailing == null ? '当前助手' : '默认助手') : null,
      ),
      title: Text(profile.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        summary,
        style: context.small,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
