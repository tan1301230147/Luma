import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../data.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import '../mcp/mcp_scope_picker.dart';
import '../providers/chooser.dart';
import '../settings/draft_guard.dart';
import 'assistant_store.dart';
import 'permission_fields.dart';

class AssistantEditor extends StatefulWidget {
  final Book book;
  final AssistantStore store;
  final SkillStore? skills;
  final AssistantProfile initial;
  final bool creating;

  const AssistantEditor({
    super.key,
    required this.book,
    required this.store,
    required this.skills,
    required this.initial,
    required this.creating,
  });

  @override
  State<AssistantEditor> createState() => _AssistantEditorState();
}

class _AssistantEditorState extends State<AssistantEditor> {
  final form = GlobalKey<FormState>();
  final nameFocus = FocusNode();
  late final profile = widget.initial;
  late final name = TextEditingController(text: profile.name);
  late final language = TextEditingController(text: profile.language);
  late final style = TextEditingController(text: profile.style);
  late final prompt = TextEditingController(text: profile.prompt);
  late String providerId = profile.providerId, model = profile.model;
  late List<String>? skillIds = profile.skillIds;
  late List<String> serverIds = profile.mcpServerIds,
      toolIds = profile.mcpToolIds;
  bool dirty = false, busy = false;

  Gateway? get target => widget.book.items
      .where((g) => g.id == providerId && g.ids.contains(model))
      .firstOrNull;

  bool get missing =>
      (providerId.isNotEmpty || model.isNotEmpty) && target == null;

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
    if (missing) {
      toast(context, '默认模型已失效，请重新选择');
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

  Future<void> chooseModel() async {
    final selected = await snapPanel<(int, String)>(
      context,
      (controller) => Chooser(
        widget.book,
        scrollController: controller,
        assistantDefault: (providerId, model),
      ),
    );
    if (selected == null || !mounted) return;
    final (index, id) = selected;
    final provider = index < 0 ? '' : widget.book.items[index].id;
    if (providerId == provider && model == id) return;
    setState(() {
      providerId = provider;
      model = id;
      dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final g = target;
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
                        LumaField(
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
                        Group([
                          LumaRow(
                            title: const Text('默认模型'),
                            subtitle: Text(
                              missing
                                  ? '模型已失效，请重新选择'
                                  : g == null
                                  ? '跟随当前模型'
                                  : '$model · ${g.name}',
                              style: missing
                                  ? TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    )
                                  : null,
                            ),
                            trailing: const Icon(LumaIcons.next),
                            onTap: chooseModel,
                          ),
                        ]),
                        const SizedBox(height: 16),
                        LumaField(
                          controller: prompt,
                          onChanged: changed,
                          minLines: 4,
                          maxLines: 12,
                          decoration: const InputDecoration(
                            labelText: '系统提示词',
                            alignLabelWithHint: true,
                            hintText: '留空使用默认提示词',
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () {
                              if (prompt.text == defaultPrompt) return;
                              prompt.text = defaultPrompt;
                              changed();
                            },
                            child: const Text('恢复默认提示词'),
                          ),
                        ),
                        LumaField(
                          controller: language,
                          onChanged: changed,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: '回复语言',
                            hintText: '可选，如简体中文',
                          ),
                        ),
                        const SizedBox(height: 12),
                        LumaField(
                          controller: style,
                          onChanged: changed,
                          maxLines: 3,
                          minLines: 1,
                          decoration: const InputDecoration(
                            labelText: '回复风格',
                            hintText: '可选，如简洁，先给结论',
                          ),
                        ),
                        const SizedBox(height: 16),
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
                            icon: const Icon(LumaIcons.delete),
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
