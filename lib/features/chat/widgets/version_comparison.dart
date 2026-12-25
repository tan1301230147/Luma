import 'package:material_ui/material_ui.dart';

import '../../../luma_icons.dart';
import '../../../domain/conversation/conversation.dart';
import '../../../style.dart';
import '../../reading/reader.dart';

String versionStatus(AnswerVersion version) => switch (version.status) {
  AnswerStatus.success => '已完成',
  AnswerStatus.failed => '生成失败',
  AnswerStatus.stopped => '已停止',
  AnswerStatus.interrupted => '生成中断',
  AnswerStatus.streaming => '生成中',
};

Future<int?> pickVersion(
  BuildContext context,
  Turn turn, {
  required int selected,
  int? exclude,
}) async {
  final options = <String, int>{
    for (final (i, version) in turn.versions.indexed)
      if (i != exclude)
        '第 ${i + 1} 版 · ${version.model} · ${versionStatus(version)}': i,
  };
  final name = await pickOne(
    context,
    exclude == null ? '查看回答版本' : '选择要对比的版本',
    options.keys,
    options.keys.firstWhere((k) => options[k] == selected),
  );
  return options[name];
}

/// Only adoption changes the active version. The two panes can be scrolled
/// and switched independently without touching the conversation.
class VersionComparison extends StatefulWidget {
  final Turn turn;
  final double? lineHeight;
  const VersionComparison(this.turn, {super.key, this.lineHeight});

  @override
  State<VersionComparison> createState() => _VersionComparisonState();
}

class _VersionComparisonState extends State<VersionComparison> {
  late final indices = [
    widget.turn.versionIndex == 0 ? 0 : widget.turn.versionIndex - 1,
    widget.turn.versionIndex == 0 ? 1 : widget.turn.versionIndex,
  ];

  Future<void> choose(int side) async {
    final index = await pickVersion(
      context,
      widget.turn,
      selected: indices[side],
      exclude: indices[1 - side],
    );
    if (mounted && index != null) setState(() => indices[side] = index);
  }

  Widget pane(int side) {
    final index = indices[side];
    final version = widget.turn.versions[index];
    final current = widget.turn.versionIndex == index;
    return Expanded(
      child: Column(
        children: [
          TextButton(
            onPressed: widget.turn.versions.length > 2
                ? () => choose(side)
                : null,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              disabledForegroundColor: context.ink,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '第 ${index + 1} 版 · ${version.model}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.turn.versions.length > 2) const Icon(LumaIcons.down),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              key: ValueKey(version.id),
              primary: false,
              padding: const EdgeInsets.all(12),
              children: [
                if (version.answer.isNotEmpty)
                  Reply(version.answer, lineHeight: widget.lineHeight),
                if (version.error.isNotEmpty)
                  Text(
                    version.error,
                    style: context.small.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: current ? null : () => Navigator.pop(context, index),
              child: Text(current ? '当前版本' : '采用此版'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('对比回答版本')),
    body: SafeArea(
      child: Row(children: [pane(0), const VerticalDivider(width: 1), pane(1)]),
    ),
  );
}
