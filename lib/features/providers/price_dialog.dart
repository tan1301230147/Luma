import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';
import '../../style.dart';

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
          LumaField(
            controller: fields.first,
            readOnly: true,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '模型 ID'),
          ),

          const SizedBox(height: 18),
          Text('费率 · 美元 / 百万 Tokens', style: context.strong),
          const SizedBox(height: 6),
          Text('选填。缓存单价留空时按输入价计算。调价后会重新计算历史费用和已用预算。', style: context.small),
          for (int i = 1; i <= 4; i++)
            Padding(
              padding: const EdgeInsets.only(top: 13),
              child: LumaField(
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
      prism.FilledButton(onPressed: submit, child: const Text('确定')),
    ],
  );
}
