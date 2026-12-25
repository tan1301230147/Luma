import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../style.dart';
import 'diagram.dart';
import 'safe_html.dart';

typedef BlockPreview = ({String language, String source, int index});

class PreviewTarget extends InheritedWidget {
  final ValueChanged<BlockPreview> open;
  const PreviewTarget({super.key, required this.open, required super.child});
  @override
  bool updateShouldNotify(PreviewTarget oldWidget) => false;
}

Future<void> openBlockPreview(
  BuildContext context, {
  required String language,
  required String source,
  required int index,
}) async {
  final block = (language: language, source: source, index: index);
  final target = context.getInheritedWidgetOfExactType<PreviewTarget>();
  if (target != null) {
    target.open(block);
    return;
  }
  await fullPreview(context, block);
}

Future<void> fullPreview(BuildContext context, BlockPreview block) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (c) => Scaffold(
          body: SafeArea(
            child: PreviewPane(block: block, close: () => Navigator.pop(c)),
          ),
        ),
      ),
    );

class PreviewPane extends StatefulWidget {
  final BlockPreview block;
  final VoidCallback close;
  final bool docked;
  const PreviewPane({
    super.key,
    required this.block,
    required this.close,
    this.docked = false,
  });
  @override
  State<PreviewPane> createState() => _PreviewPaneState();
}

class _PreviewPaneState extends State<PreviewPane> {
  bool source = false;
  int generation = 0;
  @override
  void didUpdateWidget(PreviewPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.block != oldWidget.block) {
      generation++;
      source = false;
    }
  }

  Future<void> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.block.source));
      if (mounted) toast(context, '已复制源码');
    } catch (_) {
      if (mounted) toast(context, '复制失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    return Material(
      color: context.paper,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                IconButton(
                  tooltip: '关闭预览',
                  icon: const Icon(LumaIcons.close),
                  onPressed: widget.close,
                ),
                Expanded(
                  child: Text(
                    block.language == 'html' ? 'HTML 预览' : 'Mermaid 图表',
                    style: context.strong,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: '刷新预览',
                  icon: const Icon(LumaIcons.refresh),
                  onPressed: () => setState(() => generation++),
                ),
                IconButton(
                  tooltip: '复制源码',
                  icon: const CopyIcon(),
                  onPressed: copy,
                ),
                if (widget.docked)
                  IconButton(
                    tooltip: '全屏预览',
                    icon: const Icon(LumaIcons.fullscreen, size: 18),
                    onPressed: () => fullPreview(context, block),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: Row(
              children: [
                Expanded(
                  child: prism.SegmentedControl<bool>(
                    segments: const [(false, '预览'), (true, '源码')],
                    value: source,
                    onChanged: (v) => setState(() => source = v),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: context.line),
          Expanded(
            child: KeyedSubtree(
              key: ValueKey((source, generation)),
              child: source
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(18),
                      child: SelectableText(
                        block.source,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 14,
                          height: 1.55,
                        ),
                      ),
                    )
                  : block.language == 'mermaid'
                  ? DiagramView(source: block.source, expanded: true)
                  : SafeHtml(source: block.source),
            ),
          ),
        ],
      ),
    );
  }
}
