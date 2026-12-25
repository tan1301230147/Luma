import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';
import '../settings/draft_guard.dart';
import 'model_tools.dart';

typedef ModelEdit = ({
  String id,
  List<String> levels,
  String effort,
  ModelOptions options,
});

class ModelEditor extends StatefulWidget {
  final Gateway gateway;
  final String? id;
  const ModelEditor(this.gateway, this.id, {super.key});
  @override
  State<ModelEditor> createState() => _ModelEditorState();
}

class _ModelEditorState extends State<ModelEditor>
    with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 3, vsync: this);
  final form = GlobalKey<FormState>();
  late final controller = TextEditingController(text: widget.id);
  late final g = widget.gateway;
  late ModelOptions options = g.optionsFor(id);
  late List<String> selected = g.choices(id);
  late String initial = g.initial(id);
  late final window = _Length(options.contextWindow, const [256, 372, 1000]);
  late final output = _Length(options.outputBudget, const [32, 64, 128]);
  bool edited = false;

  String get id => controller.text.trim();
  ModelProfile get profile => g.profile(id);
  ModelOptions get proposed => options.edit({
    'contextWindow': window.tokens,
    'outputBudget': output.tokens,
  });

  @override
  void dispose() {
    controller.dispose();
    window.dispose();
    output.dispose();
    tabs.dispose();
    super.dispose();
  }

  void edit(VoidCallback update) => setState(() {
    edited = true;
    update();
  });

  void updateLevels(List<String> next) {
    selected = profile.supported.where(next.contains).toList();
    initial = profile.initial(selected, initial);
  }

  void changeId(String _) => edit(() {
    // Retain the user's draft when renaming, including disabled tools. Catalog
    // limits belong to the original model and cannot be applied to another ID.
    final original = g.optionsFor(widget.id ?? '');
    final same = id == widget.id;
    options = options.edit({
      'maxInput': same ? original.maxInput : null,
      'maxOutput': same ? original.maxOutput : null,
      'maxContext': same ? original.maxContext : null,
    });
    if (same || widget.id == null) {
      selected = g.choices(id);
      initial = g.initial(id);
    } else {
      final retained = profile.supported.where(selected.contains).toList();
      updateLevels(retained.isEmpty ? g.choices(id) : retained);
    }
  });

  void save() {
    final invalid = form.currentState!.validateGranularly();
    final error = proposed.budget(profile).error;
    if (invalid.isNotEmpty || error != null) {
      tabs.index = 0;
      final target =
          invalid.firstOrNull?.context ??
          (error?.$1 == 'contextWindow' ? window : output).key.currentContext;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target, alignment: .25);
        }
      });
      return;
    }
    Navigator.pop(context, (
      id: id,
      levels: selected,
      effort: initial,
      options: proposed.edit({
        'enabledTools': options.enabledTools
            ?.where(profile.availableTools.contains)
            .toList(),
      }),
    ));
  }

  Widget title(String value) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 4),
    child: Text(value, style: context.strong),
  );

  Widget length(
    _Length length,
    String label,
    int actual,
    int? cap,
    String? error,
  ) {
    String amount(int n) => n == tokensPerM
        ? '1M'
        : n % tokensPerK == 0
        ? '${tokenK(n)}K'
        : '$n Tokens';
    final maximum = cap == null ? null : amount(cap);
    final choices = [...length.presets];
    if (cap != null &&
        cap % tokensPerK == 0 &&
        !choices.contains(cap) &&
        cap < choices.last) {
      choices.add(cap);
    }
    if (!length.custom && !choices.contains(actual)) choices.add(actual);
    return Column(
      key: length.key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title(label),
        Wrap(
          spacing: 8,
          children: [
            for (final n in choices)
              LumaChoice(
                label: amount(n),
                selected: !length.custom && n == actual,
                onSelected: cap != null && n > cap
                    ? null
                    : (_) => edit(() {
                        length.custom = false;
                        length.controller.text = tokenK(n);
                      }),
              ),
            LumaChoice(
              label: '自定义',
              selected: length.custom,
              onSelected: (_) => edit(() {
                if (!length.custom) length.controller.text = tokenK(actual);
                length.custom = true;
              }),
            ),
          ],
        ),
        if (length.custom)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LumaField(
              controller: length.controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              autovalidateMode: AutovalidateMode.onUserInteraction,
              onChanged: (_) => edit(() {}),
              validator: (_) => length.tokens == null ? '请输入有效的正数' : null,
              decoration: InputDecoration(
                labelText: '自定义$label',
                suffixText: 'K',
                errorMaxLines: 3,
              ),
            ),
          ),
        if (error != null)
          Text(
            error,
            style: context.small.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          )
        else if (maximum != null)
          Text('可用上限 $maximum', style: context.small),
      ],
    );
  }

  List<Widget> reasoning() => [
    if (!profile.known)
      LumaSwitchRow(
        contentPadding: EdgeInsets.zero,
        title: const Text('配置推理档位'),
        subtitle: Text('请按供应商支持的档位设置', style: context.small),
        value: selected.isNotEmpty,
        onChanged: (v) => edit(() => updateLevels(v ? profile.supported : [])),
      ),
    if (selected.isNotEmpty) ...[
      title('可用推理档位'),
      Wrap(
        spacing: 8,
        children: [
          for (final level in profile.supported)
            LumaFilter(
              label: efforts[level]!,
              selected: selected.contains(level),
              onSelected: (v) {
                if (!v && selected.length == 1) {
                  toast(context, '至少保留一个推理档位');
                  return;
                }
                edit(
                  () => updateLevels(
                    v
                        ? [...selected, level]
                        : selected.where((item) => item != level).toList(),
                  ),
                );
              },
            ),
        ],
      ),
      title('默认推理档位'),
      Wrap(
        spacing: 8,
        children: [
          for (final level in selected)
            LumaChoice(
              label: efforts[level]!,
              selected: initial == level,
              onSelected: (_) => edit(() => initial = level),
            ),
        ],
      ),
      if (selected.contains('persistent'))
        Text('持续模式会启用服务端时钟，最多运行 24 小时，费用可能较高。', style: context.small),
    ],
  ];

  Widget fixedOption(String label, String value) => Column(
    children: [
      Divider(height: 1, color: context.line),
      LumaRow(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        trailing: Text(value, style: context.small.copyWith(fontSize: 14)),
      ),
    ],
  );

  Widget basics(Gateway model) {
    final budget = proposed.budget(profile);
    final error = budget.error;
    final outputCap = math.min(
      budget.maxOutput ?? budget.window,
      budget.window - 1,
    );
    return Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LumaField(
            controller: controller,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '模型 ID',
              errorMaxLines: 2,
            ),
            onChanged: changeId,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (_) =>
                id.isEmpty || id != widget.id && g.ids.contains(id)
                ? '请填写不重复的模型 ID'
                : null,
          ),
          title('模型类型'),
          const Wrap(
            spacing: 8,
            children: [
              LumaChoice(label: '文本', selected: true),
              LumaChoice(label: '图像', selected: false),
            ],
          ),
          title('输入模态'),
          Wrap(
            spacing: 8,
            children: [
              const LumaFilter(label: '文本', selected: true, onSelected: null),
              LumaFilter(
                label: '图片',
                selected: model.supportsImages,
                onSelected: (v) =>
                    edit(() => options = options.edit({'supportsImages': v})),
              ),
              const LumaFilter(label: '视频', selected: false, onSelected: null),
              const LumaFilter(label: '音频', selected: false, onSelected: null),
            ],
          ),
          LumaSwitchRow(
            contentPadding: EdgeInsets.zero,
            title: const Text('文件输入'),
            subtitle: const Text('PDF 和 Office 附件'),
            value: model.supportsFiles,
            onChanged: (v) =>
                edit(() => options = options.edit({'supportsFiles': v})),
          ),
          title('输出模态'),
          const Wrap(
            spacing: 8,
            children: [
              LumaFilter(label: '文本', selected: true, onSelected: null),
              LumaFilter(label: '图片', selected: false, onSelected: null),
            ],
          ),
          Text('目前仅支持文本模型，暂未接入音视频输入和图片输出。', style: context.small),
          length(
            window,
            '上下文长度',
            budget.window,
            budget.maxWindow,
            error?.$1 == 'contextWindow' ? error?.$2 : null,
          ),
          length(
            output,
            '输出长度',
            budget.output,
            outputCap > 0 ? outputCap : null,
            error?.$1 == 'outputBudget' ? error?.$2 : null,
          ),
          Text('1K = $tokensPerK Tokens，输出长度必须小于上下文长度。', style: context.small),
          if (profile.supported.isNotEmpty) ...reasoning(),
          if (profile.supportsVerbosity || profile.supportsSummary)
            const SizedBox(height: 16),
          if (profile.supportsVerbosity) fixedOption('输出详细程度', '高'),
          if (profile.supportsSummary && initial != 'none')
            fixedOption('推理摘要', '详细'),
        ],
      ),
    );
  }

  Widget page(Widget child) => SingleChildScrollView(
    primary: false,
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        const SizedBox(height: 16),
        Text('保存后返回供应商草稿，点击「保存配置」后生效。', style: context.small),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Keep typing independent of the size of the provider's catalog.
    final model = Gateway(
      model: id,
      protocol: g.protocol,
      provider: g.provider,
      modelOptions: {id: options},
    );
    return DraftGuard(
      changed: edited,
      busy: false,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.id == null ? '添加模型' : '编辑模型'),
          actions: [
            TextButton(onPressed: save, child: const Text('保存')),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                children: [
                  LayoutBuilder(
                    builder: (context, box) {
                      final scale = MediaQuery.textScalerOf(context);
                      final scroll = scale.scale(300) > box.maxWidth;
                      return TabBar(
                        controller: tabs,
                        isScrollable: scroll,
                        tabAlignment: scroll
                            ? TabAlignment.start
                            : TabAlignment.fill,
                        labelPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        onTap: (_) => FocusScope.of(context).unfocus(),
                        tabs: [
                          for (final name in ['基础配置', 'API 工具', '本地工具'])
                            Tab(
                              text: name,
                              height: math.max(48, scale.scale(20) + 16),
                            ),
                        ],
                      );
                    },
                  ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: tabs,
                      builder: (_, child) => IndexedStack(
                        index: tabs.index,
                        children: [
                          page(basics(model)),
                          for (final local in [false, true])
                            page(
                              ModelTools(
                                model,
                                local: local,
                                onChanged: (v) => edit(() => options = v),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Length {
  final key = GlobalKey();
  final TextEditingController controller;
  final List<int> presets;
  bool custom;
  _Length(int? value, List<int> k)
    : controller = TextEditingController(
        text: value == null ? '' : tokenK(value),
      ),
      presets = [for (final n in k) n * tokensPerK],
      custom = value != null && !k.any((n) => n * tokensPerK == value);

  int? get tokens => parseTokenK(controller.text);

  void dispose() => controller.dispose();
}
