import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../services/mcp/mcp_service.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import '../mcp/mcp_page.dart';
import '../skills/skills_page.dart';
import 'assistants.dart';
import 'permission_fields.dart';

/// The preview selection is independent of the default and current chat.
class PermissionOverview extends StatefulWidget {
  final AssistantStore store;
  final SkillStore? skills;
  final Book book;
  final ValueChanged<AssistantProfile> edit;
  const PermissionOverview({
    super.key,
    required this.store,
    required this.skills,
    required this.book,
    required this.edit,
  });

  @override
  State<PermissionOverview> createState() => _PermissionOverviewState();
}

class _PermissionOverviewState extends State<PermissionOverview> {
  String? reviewId;
  bool saving = false;

  Future<void> revoke(
    AssistantProfile profile,
    String label,
    Json changes,
  ) async {
    if (saving) return;
    final accepted = await confirm(
      context,
      '撤销$label？',
      '仅撤销「${profile.name}」的$label权限，从下次请求起生效。其他助手和供应商设置保持不变。',
      '撤销',
    );
    if (!mounted || !accepted) return;
    setState(() => saving = true);
    try {
      if (!identical(widget.store.byId(profile.id), profile)) {
        throw StateError('助手已更改');
      }
      await widget.store.save(
        AssistantProfile.fromJson({...profile.toJson(), ...changes}),
      );
    } catch (_) {
      if (mounted) toast(context, '未能撤销权限，请重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> preview(AssistantProfile current) async {
    final choice = await showAssistantPicker(
      context,
      widget.store,
      selectedId: current.id,
      reviewing: true,
    );
    if (mounted && choice != null) setState(() => reviewId = choice.id);
  }

  @override
  Widget build(BuildContext context) {
    final mcp = McpService.instance;
    final skills = widget.skills;
    final store = widget.store;
    final p =
        store.profiles.where((s) => s.id == reviewId).firstOrNull ??
        store.active;
    final g = p.apply(p.defaults(widget.book).active);
    final enabled = {
      ...g.enabledTools,
      for (final k in toolLabels.keys)
        if (p.toolOverrides[k] == true) k,
    };
    final hasSkills = p.skillIds?.isNotEmpty ?? true;
    final hasMcp = p.mcpToolIds.isNotEmpty || p.mcpServerIds.isNotEmpty;
    final granted = [
      for (final s in skills?.items ?? const <LumaSkill>[])
        if ((p.skillIds?.contains(s.id) ?? s.enabled))
          s.enabled ? s.name : '${s.name}（已停用）',
    ];
    final servers = [
      for (final s in mcp.servers)
        if (p.mcpServerIds.contains(s.id))
          for (final t in s.tools)
            if (p.mcpToolIds.contains(t.id))
              '${s.name} · ${t.name}${s.enabled && !t.blocked ? '' : '（已停用）'}',
    ];
    Future<void> manage(Widget page) async {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => page),
      );
      if (mounted) setState(() {});
    }

    Widget grant(
      String label,
      String description,
      Json? revokeChanges, {
      VoidCallback? managePage,
    }) => ListTile(
      title: Text(label),
      subtitle: Text(description, style: context.small.copyWith(height: 1.45)),
      onTap: saving ? null : managePage ?? () => widget.edit(p),
      trailing: revokeChanges == null
          ? const Icon(Icons.chevron_right_rounded)
          : IconButton(
              icon: const Icon(Icons.remove_circle_outline_rounded),
              tooltip: '撤销$label',
              onPressed: saving ? null : () => revoke(p, label, revokeChanges),
            ),
    );

    Json deny(String key) => {
      'toolOverrides': {...p.toolOverrides, key: false},
    };
    String summary(List<String> items) => items.length <= 3
        ? items.join('、')
        : '${items.take(3).join('、')} 等 ${items.length} 项';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '权限概览 · ${p.name}',
              style: context.strong.copyWith(color: context.accent),
            ),
            if (store.profiles.length > 1)
              TextButton(
                onPressed: saving ? null : () => preview(p),
                child: const Text('查看其他助手'),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 12),
          child: Text(
            '${g.name} · ${g.model}\n按默认设置显示。点按管理，减号只撤销此助手的权限。',
            style: context.small,
          ),
        ),
        Group([
          grant(
            '本地工具',
            localToolState(g, !p.toolOverrides.containsKey('local')),
            g.tools ? deny('local') : null,
          ),
          if (enabled.isEmpty)
            grant(
              'API 工具',
              g.availableTools.isEmpty ? '当前模型不可用' : '均已关闭',
              null,
            ),
          for (final key in enabled)
            grant(
              toolLabels[key]!,
              !g.uses(key)
                  ? 'API 工具 · 当前模型不可用'
                  : p.toolOverrides.containsKey(key)
                  ? 'API 工具 · 已开启'
                  : 'API 工具 · 跟随模型，已开启',
              deny(key),
            ),
          grant(
            '技能',
            !hasSkills
                ? '未授权'
                : [
                    if (p.skillIds == null) '允许所有已启用技能',
                    if (granted.isNotEmpty) summary(granted),
                    if (granted.isEmpty && p.skillIds != null) '已选技能不可用',
                  ].join(' · '),
            hasSkills ? {'skillIds': <String>[]} : null,
            managePage: skills == null
                ? null
                : () => manage(SkillsPage(store: skills)),
          ),
          grant(
            'MCP 工具',
            !hasMcp
                ? '未授权 · ${mcp.servers.where((s) => s.enabled).length} 个服务器已启用'
                : servers.isEmpty
                ? '已选服务器或工具不可用'
                : '${summary(servers)}\n调用前逐次询问',
            hasMcp
                ? {'mcpToolIds': <String>[], 'mcpServerIds': <String>[]}
                : null,
            managePage: () => manage(const McpPage()),
          ),
        ]),
        TextButton.icon(
          onPressed: saving ? null : () => widget.edit(p),
          icon: const Icon(Icons.tune_rounded),
          label: const Text('逐项调整助手权限'),
        ),
      ],
    );
  }
}
