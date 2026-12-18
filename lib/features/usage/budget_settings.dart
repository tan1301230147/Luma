import 'package:material_ui/material_ui.dart';

import '../../meter.dart';
import '../../style.dart';

Future<void> showBudgetSettings(BuildContext context, Ledger ledger) async {
  await ledger.budgetReady;
  if (!context.mounted) return;
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _BudgetSettings(ledger),
  );
  if (saved == true && context.mounted) {
    toast(context, ledger.budget.enabled ? '已保存费用预算' : '已关闭费用预算');
  }
}

class _BudgetSettings extends StatefulWidget {
  final Ledger ledger;
  const _BudgetSettings(this.ledger);
  @override
  State<_BudgetSettings> createState() => _BudgetSettingsState();
}

class _BudgetSettingsState extends State<_BudgetSettings> {
  final _form = GlobalKey<FormState>();
  late final _turn = TextEditingController(
    text: widget.ledger.budget.turn?.toString(),
  );
  late final _session = TextEditingController(
    text: widget.ledger.budget.session?.toString(),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _turn.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ledger.saveBudget(
        CostBudget(
          turn: double.tryParse(_turn.text.trim()),
          session: double.tryParse(_session.text.trim()),
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，原预算保持不变。请重试。';
      });
    }
  }

  Widget _amount(String label, TextEditingController controller) =>
      TextFormField(
        decoration: InputDecoration(
          labelText: label,
          hintText: '不限',
          errorMaxLines: 3,
        ),
        controller: controller,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: controller == _turn
            ? TextInputAction.next
            : TextInputAction.done,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (text) {
          final raw = text?.trim() ?? '';
          if (raw.isEmpty) return null;
          final n = double.tryParse(raw);
          return n != null && n.isFinite && n > 0 ? null : '请填写大于 0 的美元金额，或留空';
        },
      );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: const Text('费用预算'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.ledger.budgetFailed)
              Text(
                '无法读取原预算，请重新设置。',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const Text('适用于所有对话，留空表示不限。重试和工具续调都会累加。'),
            const SizedBox(height: 16),
            _amount('每轮上限（美元）', _turn),
            const SizedBox(height: 16),
            _amount('每个会话上限（美元）', _session),
            const SizedBox(height: 12),
            Text(
              '发送前按预计输入和输出上限估算。超出预算、单价未知或已有请求费用不明时暂停。',
              style: context.small,
            ),
            const SizedBox(height: 8),
            Text(
              '启用后会暂停单独收费不明的外部工具。供应商内置工具附加费、实际用量等可能让账单超出预算。',
              style: context.small,
            ),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    ),
  );
}
