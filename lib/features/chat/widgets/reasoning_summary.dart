import 'package:material_ui/material_ui.dart';

import '../../../style.dart';

class ReasoningSummaryView extends StatefulWidget {
  final Iterable<String> summaries;
  final bool streaming;

  const ReasoningSummaryView({
    required this.summaries,
    required this.streaming,
    super.key,
  });

  @override
  State<ReasoningSummaryView> createState() => _ReasoningSummaryViewState();
}

class _ReasoningSummaryViewState extends State<ReasoningSummaryView> {
  // Finishing a visible reply must not collapse text above the reading point.
  late bool expanded = widget.streaming;

  @override
  Widget build(BuildContext context) {
    final text = widget.summaries.join('\n\n').trim();
    if (text.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: expanded,
          child: TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: EdgeInsets.zero,
              foregroundColor: context.secondary,
            ),
            onPressed: () => setState(() => expanded = !expanded),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                const Flexible(child: Text('推理摘要')),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Container(
            padding: const EdgeInsetsDirectional.only(start: 12),
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: context.line, width: 2),
              ),
            ),
            child: SelectionArea(
              child: Text(
                text,
                style: TextStyle(
                  color: context.secondary,
                  fontSize: 14,
                  height: 1.55,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
