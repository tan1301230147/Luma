import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';

typedef ChatOptions = ({String effort, bool? search});

class EffortPanel extends StatefulWidget {
  final Gateway g;
  final String? selected;
  final bool? search;
  const EffortPanel(this.g, {this.selected, this.search, super.key});
  @override
  State<EffortPanel> createState() => _EffortState();
}

class _EffortState extends State<EffortPanel> {
  late final hasSearch = widget.g.uses('web_search');
  late bool search = widget.search ?? widget.g.uses('web_search');
  late final levels = widget.g.choices(widget.g.model);
  late int index = levels.indexOf(
    levels.contains(widget.selected) ? widget.selected! : widget.g.effort,
  );
  @override
  Widget build(BuildContext context) {
    final level = levels.isEmpty ? '' : levels[index];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            levels.isEmpty ? '对话选项' : '推理强度',
            style: context.strong.copyWith(fontSize: 20),
          ),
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
          if (levels.isNotEmpty)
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
          if (hasSearch) ...[
            if (levels.isNotEmpty) const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('联网搜索'),
              secondary: const Icon(Icons.language_rounded),
              value: search,
              onChanged: (value) => setState(() => search = value),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => setState(() {
                    index = levels.indexOf(widget.g.effort);
                    search = widget.g.uses('web_search');
                  }),
                  child: const Text('恢复设置'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => Navigator.pop(context, (
                    effort: level,
                    search: hasSearch ? search : null,
                  )),
                  child: Text(level.isEmpty ? '应用' : '应用 · ${efforts[level]}'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
