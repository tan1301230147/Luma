import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import '../mcp/mcp_scope_picker.dart';
import '../settings/draft_guard.dart';
import 'assistant_store.dart';
import 'permission_fields.dart';

class AssistantEditor extends StatefulWidget {
  final Book book;
  final AssistantStore store;
  final SkillStore? skills;
  final AssistantProfile initial;
  final bool creating;
  final bool startAtPermissions;

  const AssistantEditor({
    super.key,
    required this.book,
    required this.store,
    required this.skills,
    required this.initial,
    required this.creating,
    this.startAtPermissions = false,
  });

  @override
  State<AssistantEditor> createState() => _AssistantEditorState();
}

class _AssistantEditorState extends State<AssistantEditor> {
  final form = GlobalKey<FormState>();
  final permissions = GlobalKey();
  final nameFocus = FocusNode();
  late final profile = widget.initial;
  late final name = TextEditingController(text: profile.name);
  late final language = TextEditingController(text: profile.language);
  late final style = TextEditingController(text: profile.style);
  late final prompt = TextEditingController(text: profile.prompt);
  late String providerId = profile.providerId,
      model = profile.model,
      effort = profile.effort;
  late final overrides = {...profile.toolOverrides};
  late List<String>? skillIds = profile.skillIds;
  late List<String> serverIds = profile.mcpServerIds,
      toolIds = profile.mcpToolIds;
  bool dirty = false, busy = false;

  Gateway? get provider => providerId.isEmpty
      ? widget.book.active
      : widget.book.items.where((g) => g.id == providerId).firstOrNull;

  @override
  void initState() {
    super.initState();
    if (widget.startAtPermissions) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = permissions.currentContext;
        if (mounted && target != null) Scrollable.ensureVisible(target);
      });
    }
  }

  @override
  void dispose() {
    nameFocus.dispose();
    for (final field in [name, language, style, prompt]) {
      field.dispose();
    }
    super.dispose();
  }

  void changed([String? _]) {
    if (!dirty) setState(() => dirty = true);
  }

  Future<void> save() async {
    if (busy) return;
    if (!form.currentState!.validate()) {
      nameFocus.requestFocus();
      return;
    }
    if (provider == null ||
        model.isNotEmpty && !provider!.ids.contains(model)) {
      toast(context, '请重新选择供应商或模型');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.store.save(
        AssistantProfile(
          id: profile.id,
          name: name.text.trim(),
          language: language.text.trim(),
          style: style.text.trim(),
          prompt: prompt.text.trim(),
          providerId: providerId,
          model: model,
          effort: effort,
          toolOverrides: overrides,
          skillIds: skillIds,
          mcpServerIds: serverIds,
          mcpToolIds: toolIds,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) toast(context, '无法保存助手，修改已保留');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove() async {
    final yes = await confirm(
      context,
      '删除助手？',
      '将删除「${profile.name}」的设置，保留已有对话。',
      '删除',
    );
    if (!yes || !mounted) return;
    setState(() => busy = true);
    try {
      await widget.store.remove(profile.id);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) toast(context, '删除失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget choice(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> update,
  ) => ListTile(
    title: Text(label),
    subtitle: Text(
      options[value] ?? '已不可用，请重新选择',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () async {
      final keys = options.keys.toList();
      final chosen = await panel<String>(
        context,
        Builder(
          builder: (ctx) => ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            shrinkWrap: true,
            itemCount: keys.length,
            itemBuilder: (_, i) => ListTile(
              title: Text(options[keys[i]]!),
              selected: value == keys[i],
              trailing: value == keys[i]
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(ctx, keys[i]),
            ),
          ),
        ),
      );
      if (chosen != null && mounted && value != chosen) {
        setState(() {
          update(chosen);
          dirty = true;
        });
      }
    },
  );

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(text, style: context.strong.copyWith(color: context.accent)),
  );

  @override
  Widget build(BuildContext context) {
    final g = provider;
    final id = model.isNotEmpty
        ? model
        : providerId.isEmpty
        ? g?.model
        : g?.defaultId;
    final target = g != null && id != null && g.ids.contains(id)
        ? g.choose(id)
        : null;
    final levels = target?.choices(target.model) ?? <String>[];
    return DraftGuard(
      changed: dirty,
      busy: busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.creating ? '新建助手' : '编辑助手'),
          actions: [
            TextButton(
              onPressed: busy ? null : save,
              child: Text(busy ? '保存中' : '保存'),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: AbsorbPointer(
                  absorbing: busy,
                  child: Form(
                    key: form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: name,
                          focusNode: nameFocus,
                          onChanged: changed,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(labelText: '助手名称'),
                          validator: (value) {
                            final next = value!.trim();
                            if (next.isEmpty) return '请输入助手名称';
                            if (widget.store.profiles.any(
                              (p) => p.id != profile.id && p.name == next,
                            )) {
                              return '已有同名助手';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: prompt,
                          onChanged: (_) => setState(() => dirty = true),
                          minLines: 4,
                          maxLines: 12,
                          decoration: const InputDecoration(
                            labelText: '系统提示词',
                            alignLabelWithHint: true,
                            hintText: '留空使用供应商默认提示词',
                          ),
                        ),
                        if (target != null && prompt.text.trim().isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                            child: Text(
                              '当前默认提示词 · ${target.instructions}',
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: context.small,
                            ),
                          ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: language,
                          onChanged: changed,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: '回复语言',
                            hintText: '如 简体中文',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: style,
                          onChanged: changed,
                          maxLines: 3,
                          minLines: 1,
                          decoration: const InputDecoration(
                            labelText: '回复风格',
                            hintText: '如 简洁，先给结论',
                          ),
                        ),
                        heading('默认模型'),
                        Group([
                          choice(
                            '供应商',
                            providerId,
                            {
                              '': '跟随当前供应商',
                              for (final item in widget.book.items)
                                item.id:
                                    '${item.name} · ${Uri.parse(item.url).authority}',
                            },
                            (value) {
                              providerId = value;
                              model = effort = '';
                            },
                          ),
                          if (g != null)
                            choice(
                              '模型',
                              model,
                              {
                                '': providerId.isEmpty ? '跟随当前模型' : '使用供应商默认模型',
                                for (final item in g.ids) item: item,
                              },
                              (value) {
                                if (value.isNotEmpty) providerId = g.id;
                                model = value;
                                effort = '';
                              },
                            ),
                          if (levels.isNotEmpty || effort.isNotEmpty)
                            choice('推理强度', effort, {
                              '': '跟随模型设置',
                              for (final level in levels)
                                level: efforts[level]!,
                            }, (value) => effort = value),
                        ]),
                        heading('工具与权限'),
                        AssistantTools(
                          key: permissions,
                          target: target,
                          overrides: overrides,
                          onChanged: (key, value) => setState(() {
                            if (value == null) {
                              overrides.remove(key);
                            } else {
                              overrides[key] = value;
                            }
                            dirty = true;
                          }),
                        ),
                        const SizedBox(height: 12),
                        Group([
                          if (widget.skills != null)
                            SkillPermissions(
                              store: widget.skills!,
                              selected: skillIds,
                              onChanged: (value) => setState(() {
                                skillIds = value;
                                dirty = true;
                              }),
                            ),
                          McpScopePicker(
                            serverIds: serverIds,
                            toolIds: toolIds,
                            onChanged: (servers, tools) => setState(() {
                              serverIds = servers;
                              toolIds = tools;
                              dirty = true;
                            }),
                          ),
                        ]),
                        if (!widget.creating && profile.id != 'default') ...[
                          const SizedBox(height: 20),
                          TextButton.icon(
                            onPressed: busy ? null : remove,
                            style: TextButton.styleFrom(
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.error,
                            ),
                            icon: const Icon(Icons.delete_outline_rounded),
                            label: const Text('删除助手'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
