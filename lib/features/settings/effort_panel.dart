import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';

class EffortPanel extends StatefulWidget {
  final Gateway g;
  final String? selected;
  const EffortPanel(this.g, {this.selected, super.key});
  @override
  State<EffortPanel> createState() => _EffortState();
}

class _EffortState extends State<EffortPanel> {
  late final levels = widget.g.choices(widget.g.model);
  late int index = levels.indexOf(
    levels.contains(widget.selected) ? widget.selected! : widget.g.effort,
  );
  @override
  Widget build(BuildContext context) {
    if (levels.isEmpty) return const SizedBox.shrink();
    final level = levels[index];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('推理强度', style: context.strong.copyWith(fontSize: 20)),
          const SizedBox(height: 4),
          Text(widget.g.model, style: context.small),
          const SizedBox(height: 12),
          if (levels.length > 1)
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 22,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 15),
                activeTrackColor: context.accent,
                inactiveTrackColor: context.line,
              ),
              child: Slider(
                min: 0,
                max: (levels.length - 1).toDouble(),
                divisions: levels.length - 1,
                value: index.toDouble(),
                onChanged: (v) => setState(() => index = v.round()),
                semanticFormatterCallback: (v) => efforts[levels[v.round()]]!,
              ),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 4,
            children: [
              for (final (i, v) in levels.indexed)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: index == i
                        ? context.accent
                        : context.secondary,
                    backgroundColor: index == i ? context.mist : null,
                  ),
                  onPressed: () => setState(() => index = i),
                  child: Text(efforts[v]!),
                ),
            ],
          ),
          if (level == 'persistent')
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '启用服务端时钟，最长 24 小时。请保持连接，可能产生较高费用。',
                style: context.small,
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => setState(
                    () => index = levels.indexOf(
                      widget.g.initial(widget.g.model),
                    ),
                  ),
                  child: const Text('恢复设置'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => Navigator.pop(context, level),
                  child: Text('应用 · ${efforts[level]}'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
