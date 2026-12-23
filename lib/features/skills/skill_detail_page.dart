part of 'skills_page.dart';

class _SkillDetailPage extends StatefulWidget {
  const _SkillDetailPage({
    required this.store,
    required this.skill,
    this.previous,
  });
  final SkillStore store;
  final LumaSkill skill;
  final LumaSkill? previous;
  @override
  State<_SkillDetailPage> createState() => _SkillDetailState();
}

class _SkillDetailState extends State<_SkillDetailPage> {
  late bool enabled = widget.previous?.enabled ?? false;
  late bool automatic = widget.previous?.automatic ?? true;
  SkillStore get store => widget.store;
  bool get preview => widget.skill.id.isEmpty;

  Future<void> _save() async {
    try {
      await store.install(
        widget.skill,
        enabled: enabled,
        automatic: automatic,
        replace: widget.previous?.id,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        toast(context, e is FormatException ? e.message : '未能保存，原技能库未变更');
      }
    }
  }

  Future<void> _delete(LumaSkill skill) async {
    if (!await confirm(
      context,
      '删除技能？',
      '将删除 ${skill.name} 及其脚本和参考资料，已关联的助手将无法再使用该技能。',
      '删除',
    )) {
      return;
    }
    if (!mounted) return;
    try {
      await store.remove(skill.id);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) toast(context, '未能删除技能，请稍后再试');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final skill = preview
          ? widget.skill
          : store.items.where((s) => s.id == widget.skill.id).firstOrNull;
      if (skill == null) return const ReadingPage('技能详情', []);
      final refs = skill.references;
      final showAuto = preview ? enabled : skill.enabled;
      final busy = store.saving;
      final name = skill.name;
      Widget source(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: SelectableText(
          '$label  $value',
          style: context.small.copyWith(height: 1.5),
        ),
      );
      return ReadingPage(preview ? '技能预览' : '技能详情', [
        SelectableText(name, style: context.strong.copyWith(fontSize: 22)),
        const SizedBox(height: 8),
        SelectableText(
          skill.description,
          style: TextStyle(height: 1.5, color: context.ink),
        ),
        const SizedBox(height: 12),
        source('来源', skill.source),
        if (skill.mirror.isNotEmpty) source('加速服务', skill.mirror),
        if (skill.folder.isNotEmpty) source('目录', skill.folder),
        if (widget.previous != null) source('将替换', widget.previous!.source),
        const SizedBox(height: 12),
        Group([
          LumaRow(
            leading: Icon(Icons.info_outline_rounded, color: context.accent),
            title: const Text('使用与权限'),
            subtitle: Text(
              '指令和点名的参考资料会发给模型。导入和启用不会执行脚本，聊天中运行本地脚本需要你确认。',
              style: context.small.copyWith(height: 1.5),
            ),
          ),
          const Divider(height: 1, indent: 16),
          LumaSwitchRow(
            title: Text(preview ? '导入后启用' : '启用技能'),
            subtitle: Text('在提问中输入 @$name 调用', style: context.small),
            value: showAuto,
            onChanged: busy
                ? null
                : (v) {
                    if (preview) {
                      setState(() => enabled = v);
                    } else {
                      _change(context, store, skill, enabled: v);
                    }
                  },
          ),
          if (showAuto) ...[
            const Divider(height: 1, indent: 16),
            LumaSwitchRow(
              title: const Text('自动匹配'),
              subtitle: Text('根据提问与技能名称、描述的相似度选择', style: context.small),
              value: preview ? automatic : skill.automatic,
              onChanged: busy
                  ? null
                  : (v) {
                      if (preview) {
                        setState(() => automatic = v);
                      } else {
                        _change(context, store, skill, automatic: v);
                      }
                    },
            ),
          ],
        ]),
        _heading(context, '技能内容'),
        Group([
          _document(
            context,
            'SKILL.md',
            skill.body,
            Icons.description_outlined,
          ),
          if (skill.scripts.isNotEmpty) ...[
            const Divider(height: 1, indent: 16),
            ExpansionTile(
              title: Text('Python 脚本（${skill.scripts.length}）'),
              subtitle: Text('查看源码或在本地试运行', style: context.small),
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                for (final file in skill.scripts.entries)
                  LumaRow(
                    title: Text(file.key),
                    leading: const Icon(Icons.code_rounded),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _ScriptTrial(skill, file.key),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (refs.isNotEmpty) ...[
            const Divider(height: 1, indent: 16),
            ExpansionTile(
              title: Text('参考资料（${refs.length}）'),
              subtitle: Text('在提问中写出完整相对路径即可附带该文件', style: context.small),
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                for (final file in refs.entries)
                  _document(
                    context,
                    file.key,
                    file.value,
                    Icons.article_outlined,
                  ),
              ],
            ),
          ],
        ]),
        const SizedBox(height: 20),
        if (preview)
          prism.FilledButton(
            onPressed: busy ? null : _save,
            child: Text(widget.previous == null ? '确认导入' : '确认更新'),
          )
        else ...[
          FilledButton.tonalIcon(
            onPressed: busy ? null : () => _openImport(context, store, skill),
            icon: const Icon(Icons.update_rounded),
            label: const Text('更新技能'),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: busy ? null : () => _delete(skill),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('删除技能'),
          ),
        ],
      ]);
    },
  );

  Widget _document(
    BuildContext context,
    String name,
    String text,
    IconData icon,
  ) => LumaRow(
    leading: Icon(icon, color: context.accent),
    title: Text(name),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ReadingPage('查看内容', [
          SelectableText(name, style: context.strong),
          const SizedBox(height: 16),
          SelectableText(
            text,
            style: const TextStyle(fontSize: 16, height: 1.55),
          ),
        ]),
      ),
    ),
  );
}
