import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../data.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import 'assistant_editor.dart';
import 'assistants.dart';

class AssistantPage extends StatefulWidget {
  final Book Function() read;
  final AssistantStore store;
  final SkillStore? skills;
  const AssistantPage(this.read, this.store, {this.skills, super.key});

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage> {
  bool busy = false;

  Future<void> retry() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      // Re-read both files. A desktop edit during repair must win over a
      // previous migration draft, including any new model restrictions.
      await (widget.store.reload ?? widget.store.load)();
      if (mounted && widget.store.migrationPending) {
        toast(context, '迁移尚未保存，请在生成结束后检查存储空间并重试');
      }
    } catch (_) {
      if (mounted) toast(context, '无法载入助手配置，原文件已保留');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(AssistantProfile profile) async {
    if (busy || profile.id == widget.store.active.id) return;
    if (profile.unavailable(widget.read())) {
      toast(context, '默认模型已失效，请编辑助手并重新选择');
      return;
    }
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

  Future<void> edit([AssistantProfile? profile]) async {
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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) {
      final store = widget.store;
      final ready = store.loaded && !store.migrationPending;
      final book = widget.read();
      return Scaffold(
        appBar: AppBar(
          title: const Text('助手'),
          actions: [
            if (store.migrationChanges.isNotEmpty)
              IconButton(
                tooltip: '迁移详情',
                icon: const Icon(LumaIcons.info),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReadingPage('迁移详情', [
                      for (final line in store.migrationChanges)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(line),
                        ),
                    ]),
                  ),
                ),
              ),
            IconButton(
              tooltip: '新建助手',
              onPressed: busy || !ready ? null : () => edit(),
              icon: const Icon(LumaIcons.add),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  if (!ready)
                    Group([
                      LumaRow(
                        title: Text(
                          store.migrationPending ? '配置迁移未保存' : '助手配置未载入',
                        ),
                        subtitle: Text(
                          store.migrationPending
                              ? '原文件已保留，检查存储空间后点此重试'
                              : '检查本机配置后点此重试',
                        ),
                        trailing: const Icon(LumaIcons.refresh),
                        onTap: busy ? null : retry,
                      ),
                    ])
                  else
                    Group([
                      for (final p in store.profiles) ...[
                        if (p != store.profiles.first)
                          const LumaRowDivider(leadingWidth: 20),
                        AssistantTile(
                          profile: p,
                          book: book,
                          selected: p.id == store.active.id,
                          onTap: () => select(p),
                          trailing: IconButton(
                            tooltip: '编辑助手 ${p.name}',
                            onPressed: busy ? null : () => edit(p),
                            icon: Icon(
                              LumaIcons.edit,
                              color: context.secondary,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ]),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
