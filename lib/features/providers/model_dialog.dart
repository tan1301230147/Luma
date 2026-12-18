import 'package:material_ui/material_ui.dart';
import '../../style.dart';

import '../../data.dart';

typedef ModelEdit = ({
  String id,
  List<String> levels,
  String effort,
  ModelOptions options,
});

class ModelDialog extends StatefulWidget {
  final Gateway gateway;
  final String? id;
  const ModelDialog(this.gateway, this.id, {super.key});
  @override
  State<ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<ModelDialog> {
  late final controller = TextEditingController(text: widget.id);
  String? error;
  late final g = widget.gateway;
  late List<String> selected = g.choices(id);
  late String initial = g.initial(id);
  late ModelOptions options = g.optionsFor(id);
  String get id => controller.text.trim();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void update(List<String> next) {
    selected = profile.supported.where(next.contains).toList();
    initial = profile.initial(selected, initial);
  }

  ModelProfile get profile => g.profile(id);

  void save() {
    if (id.isEmpty || id != widget.id && g.ids.contains(id)) {
      setState(() => error = '请填写不重复的模型 ID');
      return;
    }
    final invalid = options.budget(profile).error;
    if (invalid != null) {
      setState(() => error = invalid.$2);
      return;
    }
    Navigator.pop(context, (
      id: id,
      levels: selected,
      effort: initial,
      options: options,
    ));
  }

  Future<void> editBudget() async {
    final value = await showDialog<ModelOptions>(
      context: context,
      builder: (_) => _BudgetDialog(profile, options),
    );
    if (value != null && mounted) setState(() => options = value);
  }

  Widget capabilities() {
    final budget = options.budget(profile);
    final model = g.choose(id).withOptions(options);
    final available = model.availableTools;
    final enabled = model.enabledTools;
    void updateTools() {
      setState(
        () => options = options.edit({
          'availableTools': available,
          'enabledTools': enabled.where(available.contains).toList(),
        }),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('上下文与预算', style: context.strong),
          subtitle: Text(
            '输入 ${budget.input} · 输出 ${budget.output}\n窗口 ${budget.window} Tokens',
            style: context.small,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: editBudget,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('图片输入'),
          value: model.supportsImages,
          onChanged: (v) =>
              setState(() => options = options.edit({'supportsImages': v})),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('文件输入'),
          value: model.supportsFiles,
          onChanged: (v) =>
              setState(() => options = options.edit({'supportsFiles': v})),
        ),
        if (profile.availableTools.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('可用 API 工具', style: context.strong),
          Wrap(
            spacing: 8,
            children: [
              for (final tool in profile.availableTools)
                FilterChip(
                  label: Text(toolLabels[tool]!),
                  selected: available.contains(tool),
                  onSelected: (v) {
                    if (v) {
                      available.add(tool);
                    } else {
                      available.remove(tool);
                    }
                    updateTools();
                  },
                ),
            ],
          ),
          if (available.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('默认启用', style: context.strong),
            Wrap(
              spacing: 8,
              children: [
                for (final tool in available)
                  FilterChip(
                    label: Text(toolLabels[tool]!),
                    selected: enabled.contains(tool),
                    onSelected: (v) {
                      if (v) {
                        enabled.add(tool);
                      } else {
                        enabled.remove(tool);
                      }
                      updateTools();
                    },
                  ),
              ],
            ),
            Text('只影响此模型。工具调用可能另外收费。', style: context.small),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.all(16),
    title: Text(widget.id == null ? '添加模型' : '编辑模型'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            autocorrect: false,
            decoration: InputDecoration(labelText: '模型 ID', errorText: error),
            onChanged: (_) => setState(() {
              error = null;
              selected = g.choices(id);
              initial = g.initial(id);
              options = g.optionsFor(id);
            }),
          ),
          if (id.isNotEmpty && profile.supported.isNotEmpty) ...[
            const SizedBox(height: 16),
            if (!profile.known)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('配置推理强度'),
                subtitle: Text('按供应商支持的档位设置', style: context.small),
                value: selected.isNotEmpty,
                onChanged: (v) =>
                    setState(() => update(v ? profile.supported : [])),
              )
            else
              Text('可用推理档位', style: context.strong),
            if (selected.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final level in profile.supported)
                    FilterChip(
                      label: Text(efforts[level]!),
                      selected: selected.contains(level),
                      onSelected: (v) => setState(() {
                        if (!v && selected.length == 1) {
                          toast(context, '至少保留一个推理档位');
                          return;
                        }
                        update(
                          v
                              ? [...selected, level]
                              : selected
                                    .where((item) => item != level)
                                    .toList(),
                        );
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('默认推理强度', style: context.strong),
              Wrap(
                spacing: 8,
                children: [
                  for (final level in selected)
                    ChoiceChip(
                      label: Text(efforts[level]!),
                      selected: initial == level,
                      onSelected: (_) => setState(() => initial = level),
                    ),
                ],
              ),
              if (profile.astra)
                Text(
                  profile.canPersist
                      ? '持续模式会启用服务端时钟，最多运行 24 小时，费用可能较高。'
                      : '持续模式需要支持该功能的 Responses 接口。',
                  style: context.small,
                ),
            ],
          ],
          if (id.isNotEmpty) capabilities(),
          const SizedBox(height: 12),
          Text('单价自动匹配，可在「模型价格」里修改。', style: context.small),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('确定')),
    ],
  );
}

class _BudgetDialog extends StatefulWidget {
  final ModelProfile profile;
  final ModelOptions options;
  const _BudgetDialog(this.profile, this.options);

  @override
  State<_BudgetDialog> createState() => _BudgetState();
}

class _BudgetState extends State<_BudgetDialog> {
  static const names = {
    'contextWindow': '上下文窗口',
    'inputBudget': '输入预算',
    'outputBudget': '输出预算',
  };
  final form = GlobalKey<FormState>();
  late final fields = {
    for (final key in names.keys)
      key: TextEditingController(
        text: widget.options.toJson()[key]?.toString(),
      ),
  };

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  ModelOptions get proposed => widget.options.edit({
    for (final e in fields.entries) e.key: int.tryParse(e.value.text.trim()),
  });

  @override
  Widget build(BuildContext context) {
    final budget = proposed.budget(widget.profile);
    final error = budget.error;
    final limits = [
      if (budget.maxWindow != null) '窗口 ${budget.maxWindow}',
      if (budget.maxInput != null) '输入 ${budget.maxInput}',
      if (budget.maxOutput != null) '输出 ${budget.maxOutput}',
    ];
    return AlertDialog(
      title: const Text('上下文与预算'),
      insetPadding: const EdgeInsets.all(16),
      content: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('单位为 Tokens，留空自动设置。默认输入 256K，输出 32K。', style: context.small),
              if (limits.isNotEmpty)
                Text('已知上限 · ${limits.join(' · ')}', style: context.small),
              for (final e in fields.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: TextFormField(
                    controller: e.value,
                    keyboardType: TextInputType.number,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: (raw) {
                      final v = raw?.trim() ?? '';
                      if (v.isEmpty) return null;
                      final n = int.tryParse(v);
                      if (!RegExp(r'^[0-9]+$').hasMatch(v) ||
                          n == null ||
                          n <= 0 ||
                          n > 2147483647) {
                        return '请填写有效的正整数';
                      }
                      return null;
                    },
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: names[e.key],
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      hintText: switch (e.key) {
                        'contextWindow' => '${budget.window}',
                        'inputBudget' => '${budget.input}',
                        _ => '${budget.output}',
                      },
                    ),
                  ),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error.$2,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() {
            for (final field in fields.values) {
              field.clear();
            }
          }),
          child: const Text('恢复自动'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate() && error == null) {
              Navigator.pop(context, proposed);
            }
          },
          child: const Text('应用'),
        ),
      ],
    );
  }
}
