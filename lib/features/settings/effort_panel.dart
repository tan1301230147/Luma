import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../data.dart';
import '../../style.dart';

typedef ChatOptions = ({String effort, bool? search});

class EffortPanel extends StatefulWidget {
  final Gateway g;
  final String? selected;
  final bool? search;
  final ValueChanged<ChatOptions>? onChanged;
  const EffortPanel(
    this.g, {
    this.selected,
    this.search,
    this.onChanged,
    super.key,
  });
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
  void update({int? position, bool? web}) {
    if ((position ?? index) == index && (web ?? search) == search) return;
    setState(() {
      index = position ?? index;
      search = web ?? search;
    });
    widget.onChanged?.call((
      effort: levels.isEmpty ? '' : levels[index],
      search: hasSearch ? search : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final level = levels.isEmpty ? '' : levels[index];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasSearch)
            LumaSwitchRow(
              contentPadding: EdgeInsets.zero,
              title: const Text('联网搜索'),
              secondary: const Icon(LumaIcons.web),
              value: search,
              onChanged: (value) => update(web: value),
            ),
          if (levels.isNotEmpty) ...[
            if (hasSearch) const Divider(height: 32),
            Row(
              children: [
                ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: 72,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        for (final angle in [-.39, .39])
                          Transform.rotate(
                            angle: angle,
                            child: Container(
                              width: 58,
                              height: 58,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: context.accent.withValues(
                                  alpha: angle < 0 ? .12 : .18,
                                ),
                              ),
                            ),
                          ),
                        Transform.rotate(
                          angle: index * .16,
                          child: Icon(
                            LumaIcons.effortOrbit,
                            color: context.accent,
                            size: 36,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('推理强度', style: context.small.copyWith(height: 1.2)),
                      const SizedBox(height: 4),
                      Text(
                        efforts[level]!,
                        style: context.strong.copyWith(
                          fontSize: 30,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (level == 'persistent')
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('最长 24 小时，可能产生较高费用。', style: context.small),
              ),
            if (levels.length > 1) ...[
              const SizedBox(height: 20),
              LumaSlider(
                shape: _EffortTrack(context.accent, context.mist, context.card),
                min: 0,
                max: (levels.length - 1).toDouble(),
                divisions: levels.length - 1,
                value: index.toDouble(),
                onChanged: (v) => update(position: v.round()),
                semanticFormatterCallback: (v) {
                  final key = levels[v.round()];
                  return '${efforts[key]}，第 ${v.round() + 1} 档，共 ${levels.length} 档${key == widget.g.effort ? '，默认' : ''}';
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _EffortTrack extends prism.SliderShape {
  const _EffortTrack(this.accent, this.rail, this.surface);
  final Color accent, rail, surface;
  @override
  double get height => 48;
  @override
  double get thumbInset => 18;
  @override
  void paint(
    Canvas canvas,
    Size size, {
    required double value,
    required double activation,
    required bool enabled,
    required int? divisions,
    required TextDirection textDirection,
  }) {
    if (size.width <= 2 * thumbInset) return;
    canvas.save();
    if (textDirection == TextDirection.rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final span = size.width - 2 * thumbInset;
    final x = thumbInset + span * value;
    final y = size.height / 2;
    final paint = Paint();
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, y - 20, size.width, 40),
      const Radius.circular(13),
    );
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, paint..color = rail);
    canvas.drawRect(Rect.fromLTWH(0, y - 20, x, 40), paint..color = accent);
    for (int i = 0; i <= (divisions ?? 0); i++) {
      final dx = thumbInset + span * i / (divisions ?? 1);
      if ((dx - x).abs() > 7) {
        canvas.drawCircle(
          Offset(dx, y),
          2,
          paint..color = dx < x ? surface : accent,
        );
      }
    }
    canvas.restore();
    canvas.drawRect(
      Rect.fromLTRB(x - 6, y - 20, x + 6, y + 20),
      paint..color = surface,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, y),
          width: 4 + activation * 2,
          height: 48,
        ),
        const Radius.circular(3),
      ),
      paint..color = accent,
    );
    canvas.restore();
  }
}
