import 'package:material_ui/material_ui.dart';
import 'style.dart';
import 'data.dart';

class ModelDialog extends StatefulWidget {
  final String? id;
  final List<double>? rates;
  final List<String> ids;
  final bool priceOnly;
  const ModelDialog(
    this.id,
    this.rates,
    this.ids, {
    this.priceOnly = false,
    super.key,
  });
  @override
  State<ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<ModelDialog> {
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
    if (id.isEmpty || id != widget.id && widget.ids.contains(id)) {
      setState(() => error = '请填写不重复的模型 ID');
      return;
    }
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
    title: Text(
      widget.priceOnly
          ? '模型价格'
          : widget.id == null
          ? '添加模型'
          : '编辑模型',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: fields.first,
            readOnly: widget.priceOnly,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '模型 ID'),
          ),
          if (widget.priceOnly) ...[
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
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('保存后将自动匹配参考价。可在设置的「模型价格」中调整。', style: context.small),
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
      if (widget.priceOnly)
        TextButton(
          onPressed: () => Navigator.pop(context, (widget.id!, null)),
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
              label: const Text('添加网关'),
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
                tooltip: '编辑网关',
                onPressed: () => Navigator.pop(context, (i, 'edit')),
                icon: const Icon(Icons.tune_rounded),
              ),
              if (book.items.length > 1)
                IconButton(
                  tooltip: '删除网关',
                  onPressed: () => Navigator.pop(context, (i, 'delete')),
                  icon: const Icon(Icons.delete_outline_rounded),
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
