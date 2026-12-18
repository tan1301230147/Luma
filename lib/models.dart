import 'package:material_ui/material_ui.dart';
import 'style.dart';
import 'action_glyph.dart';
import 'data.dart';

class PriceDialog extends StatefulWidget {
  final String id;
  final List<double>? rates;
  const PriceDialog(this.id, this.rates, {super.key});
  @override
  State<PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<PriceDialog> {
  late final fields = [
    TextEditingController(text: widget.id),
    for (int i = 0; i < 4; i++)
      TextEditingController(
        text: i < (widget.rates?.length ?? 0)
            ? widget.rates![i].toString()
            : null,
      ),
  ];
  String? error;
  @override
  void dispose() {
    for (final c in fields) {
      c.dispose();
    }
    super.dispose();
  }

  void submit() {
    final id = fields.first.text.trim();
    final values = fields.skip(1).map((c) => c.text.trim()).toList();
    final nums = values.map(double.tryParse).toList();
    List<double>? rate;
    if (values.any((v) => v.isNotEmpty)) {
      if (values[2].isEmpty) nums[2] = nums.first;
      if (values[3].isEmpty) nums[3] = nums.first;
      if (nums.any((n) => n == null || !n.isFinite || n < 0)) {
        setState(() => error = '请填写有效的输入和输出单价，或全部留空');
        return;
      }
      rate = nums.cast<double>();
    }
    Navigator.pop(context, (id, rate));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
    title: const Text('模型价格'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: fields.first,
            readOnly: true,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '模型 ID'),
          ),

          const SizedBox(height: 18),
          Text('费率 · 美元 / 百万 Tokens', style: context.strong),
          const SizedBox(height: 6),
          Text('选填。缓存单价留空时按输入价计算。费率仅用于后续请求的成本估算。', style: context.small),
          for (int i = 1; i <= 4; i++)
            Padding(
              padding: const EdgeInsets.only(top: 13),
              child: TextField(
                controller: fields[i],
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: ['', '输入单价', '输出单价', '缓存读取单价', '缓存写入单价'][i],
                ),
              ),
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, (widget.id, null)),
        child: const Text('恢复自动'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: submit, child: const Text('确定')),
    ],
  );
}

class Chooser extends StatelessWidget {
  final Book book;
  const Chooser(this.book, {super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
      children: [
        Row(
          children: [
            Text('切换模型', style: context.strong.copyWith(fontSize: 20)),
            const Spacer(),
            TextButton.icon(
              onPressed: () =>
                  Navigator.pop(context, (book.items.length, 'edit')),
              icon: const Icon(Icons.add),
              label: const Text('添加供应商'),
            ),
          ],
        ),
        for (final (i, g) in book.items.indexed) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Brand(g.provider),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(g.name, style: context.strong),
                    Text(Uri.parse(g.url).host, style: context.small),
                  ],
                ),
              ),
              IconButton(
                tooltip: '编辑供应商',
                onPressed: () => Navigator.pop(context, (i, 'edit')),
                icon: const Icon(Icons.tune_rounded),
              ),
              if (book.items.length > 1)
                IconButton(
                  tooltip: '删除供应商',
                  onPressed: () => Navigator.pop(context, (i, 'delete')),
                  icon: ActionIcon(
                    ActionGlyph.trash,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
            ],
          ),
          for (final model in g.ids)
            ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              selectedTileColor: context.mist,
              selected: i == book.index && model == g.model,
              title: Text(model),
              trailing: i == book.index && model == g.model
                  ? const Icon(Icons.check_circle_rounded)
                  : null,
              onTap: () => Navigator.pop(context, (i, 'model:$model')),
            ),
          const Divider(),
        ],
      ],
    ),
  );
}

typedef ModelEdit = ({String id, List<String> levels, String effort});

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
    Navigator.pop(context, (id: id, levels: selected, effort: initial));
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
