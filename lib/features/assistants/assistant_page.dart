import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import 'assistant_editor.dart';
import 'assistants.dart';
import 'permission_overview.dart';
import 'provider_defaults.dart';

class AssistantPage extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(Book) commit;
  final AssistantStore store;
  final SkillStore? skills;
  const AssistantPage(
    this.read,
    this.commit,
    this.store, {
    this.skills,
    super.key,
  });

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  bool busy = false;

  Future<void> retry() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.store.load();
    } catch (_) {
      if (mounted) toast(context, '无法读取助手配置，原文件已保留');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(AssistantProfile profile) async {
    if (busy || profile.id == widget.store.active.id) return;
    setState(() => busy = true);
    try {
      await widget.store.select(profile.id);
      if (mounted) toast(context, '已将「${profile.name}」设为默认助手');
    } catch (_) {
      if (mounted) toast(context, '设置默认助手失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([
    AssistantProfile? profile,
    bool permissions = false,
  ]) async {
    if (busy) return;
    final random = Random.secure();
    final id = base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AssistantEditor(
          book: widget.read(),
          store: widget.store,
          skills: widget.skills,
          initial: profile ?? AssistantProfile(id: id, name: ''),
          creating: profile == null,
          startAtPermissions: permissions,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) => ReadingPage('助手', [
      if (!widget.store.loaded)
        Group([
          ListTile(
            title: const Text('助手配置未载入'),
            subtitle: const Text('检查本机 assistants.json 后点此重试'),
            trailing: const Icon(Icons.refresh_rounded),
            onTap: busy ? null : retry,
          ),
        ])
      else ...[
        Text('点选默认助手，或点编辑图标调整提示词、模型和工具权限。', style: context.small),
        const SizedBox(height: 12),
        Group([
          for (final p in widget.store.profiles)
            AssistantTile(
              profile: p,
              selected: p.id == widget.store.active.id,
              onTap: () => select(p),
              trailing: IconButton(
                tooltip: '编辑助手 ${p.name}',
                onPressed: busy ? null : () => edit(p),
                icon: const Icon(Icons.edit_outlined),
              ),
            ),
        ]),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy ? null : () => edit(),
          icon: const Icon(Icons.add_rounded),
          label: const Text('新建助手'),
        ),
        const SizedBox(height: 20),
        PermissionOverview(
          key: ValueKey(widget.store.active.id),
          store: widget.store,
          skills: widget.skills,
          book: widget.read(),
          edit: (p) => edit(p, true),
        ),
      ],
      const SizedBox(height: 24),
      Group([
        ListTile(
          leading: Brand(widget.read().active.provider),
          title: const Text('供应商默认设置'),
          subtitle: Text(
            '${widget.read().active.name} · 默认提示词与工具',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            await Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => AssistantSettings(widget.read, widget.commit),
              ),
            );
            if (mounted) setState(() {});
          },
        ),
      ]),
    ]),
  );
}
