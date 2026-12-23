import 'package:material_ui/material_ui.dart';
import '../../../services/agent/interactive_tools.dart';
import '../../../style.dart';

/// Replaces only the busy composer. The form can scroll independently of chat.
class QuestionPanel extends StatefulWidget {
  final UserPrompt prompt;
  final VoidCallback onStop;
  const QuestionPanel(this.prompt, {required this.onStop, super.key});
  @override
  State<QuestionPanel> createState() => _QuestionPanelState();
}

class _QuestionPanelState extends State<QuestionPanel> {
  UserPrompt get prompt => widget.prompt;

  @override
  void didUpdateWidget(QuestionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prompt != prompt) {
      for (final controller in inputs) {
        controller.dispose();
      }
      inputs = [
        for (final note in prompt.notes) TextEditingController(text: note),
      ];
    }
  }

  late List<TextEditingController> inputs = [
    for (final note in prompt.notes) TextEditingController(text: note),
  ];
  @override
  void dispose() {
    for (final controller in inputs) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _question(BuildContext context, int i) {
    final q = prompt.questions[i];
    final selected = prompt.choices[i];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${prompt.questions.length > 1 ? "${i + 1}. " : ""}${q.title}',
          style: context.strong,
        ),
        if (q.options.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(q.multiple ? '可多选，也可以补充说明' : '单选或直接输入', style: context.small),
          for (final (index, label) in q.options.indexed)
            Semantics(
              selected: selected.contains(index),
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() {
                  if (!selected.remove(index)) {
                    if (!q.multiple) {
                      selected.clear();
                      prompt.notes[i] = '';
                      inputs[i].clear();
                    }
                    selected.add(index);
                  }
                }),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        q.multiple
                            ? selected.contains(index)
                                  ? Icons.check_box_rounded
                                  : Icons.check_box_outline_blank_rounded
                            : selected.contains(index)
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: selected.contains(index)
                            ? context.accent
                            : context.secondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(label)),
                      if (index == 0 && q.recommended)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            '推荐',
                            style: context.small.copyWith(
                              color: context.accent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(height: 8),
        TextFormField(
          controller: inputs[i],
          minLines: 1,
          maxLines: 4,
          maxLength: 1000,
          decoration: InputDecoration(
            hintText: q.options.isEmpty
                ? '输入回答'
                : q.multiple
                ? '补充说明（可选）'
                : '输入其他回答',
            counterText: '',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onChanged: (text) => setState(() {
            prompt.notes[i] = text;
            if (!q.multiple && text.trim().isNotEmpty) selected.clear();
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.card,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: context.line),
    ),
    clipBehavior: Clip.antiAlias,
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.forum_outlined, color: context.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '等待你的回答',
                  style: context.strong.copyWith(color: context.accent),
                ),
              ),
              IconButton(
                tooltip: '停止生成',
                onPressed: widget.onStop,
                icon: const Icon(Icons.stop_circle_outlined),
              ),
            ],
          ),
          for (var i = 0; i < prompt.questions.length; i++) ...[
            if (i > 0) const Divider(height: 28),
            _question(context, i),
          ],
          const SizedBox(height: 12),
          Text(
            '提交后将发送至 ${prompt.destination}。请勿填写密码或密钥。',
            style: context.small,
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 12,
            runSpacing: 6,
            children: [
              TextButton(
                onPressed: () => prompt.finish(skip: true),
                child: const Text('跳过'),
              ),
              FilledButton(
                onPressed: prompt.ready ? () => prompt.finish() : null,
                child: const Text('提交回答'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
