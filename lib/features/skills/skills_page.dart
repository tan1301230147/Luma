import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data.dart';
import '../../agent.dart' show Problem;
import '../../services/skills/skill_python.dart';
import '../../services/skills/skill_package.dart';
import '../../services/skills/skill_source.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';

part 'skill_import_page.dart';
part 'skill_detail_page.dart';
part 'script_trial.dart';

class SkillsPage extends StatelessWidget {
  const SkillsPage({super.key, required this.store});
  final SkillStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final items = store.items;
      final active = items.where((s) => s.enabled).length;
      return ReadingPage('技能', [
        if (!store.loaded)
          Group([
            LumaRow(
              title: const Text('技能库未载入'),
              subtitle: const Text('检查本地数据后重试'),
              trailing: const Icon(Icons.refresh_rounded),
              onTap: () async {
                try {
                  await store.load();
                } catch (_) {
                  if (context.mounted) toast(context, '未能读取技能库，请检查本机文件');
                }
              },
            ),
          ])
        else ...[
          if (items.isEmpty) ...[
            const SizedBox(height: 24),
            Center(
              child: CircleAvatar(
                radius: 32,
                backgroundColor: context.mist,
                child: Icon(
                  Icons.extension_rounded,
                  color: context.accent,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '为助手添加技能',
              textAlign: TextAlign.center,
              style: context.strong.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 8),
            Text(
              '用 SKILL.md 描述常用任务的步骤。\n导入前可预览指令、参考资料和 Python 脚本。',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.secondary, height: 1.6),
            ),
            const SizedBox(height: 24),
          ],
          prism.FilledButton.icon(
            onPressed: store.saving ? null : () => _openImport(context, store),
            icon: const Icon(Icons.add_rounded),
            label: const Text('导入技能'),
          ),
          if (items.isNotEmpty) ...[
            _heading(context, '已启用 $active / ${items.length}'),
            Group([
              for (final s in items) ...[
                if (s != items.first) const Divider(height: 1, indent: 16),
                LumaRow(
                  title: Text(
                    s.name,
                    style: context.strong,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${s.enabled
                        ? s.automatic
                              ? '自动匹配'
                              : '手动调用'
                        : '已停用'} · ${s.description}',
                    style: context.small,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Semantics(
                    label: '启用 ${s.name}',
                    child: LumaSwitch(
                      value: s.enabled,
                      onChanged: store.saving
                          ? null
                          : (v) => _change(context, store, s, enabled: v),
                    ),
                  ),
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => _SkillDetailPage(store: store, skill: s),
                    ),
                  ),
                ),
              ],
            ]),
            const SizedBox(height: 16),
            Text(
              '在助手设置中选择可用技能。对话时输入 @技能名 可手动调用。开启自动匹配后，也可根据提问选择技能。',
              style: context.small.copyWith(height: 1.5),
            ),
          ],
        ],
      ]);
    },
  );
}

Widget _heading(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
  child: Text(title, style: context.strong.copyWith(color: context.accent)),
);

Future<void> _change(
  BuildContext context,
  SkillStore store,
  LumaSkill skill, {
  bool? enabled,
  bool? automatic,
}) async {
  try {
    await store.configure(skill.id, enabled: enabled, automatic: automatic);
  } catch (_) {
    if (context.mounted) toast(context, '未能保存，已保留原设置');
  }
}
