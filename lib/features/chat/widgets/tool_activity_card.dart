import 'package:material_ui/material_ui.dart';

import '../../../luma_icons.dart';
import '../../../domain/conversation/conversation.dart';
import '../../../services/agent/activity.dart' show searchSourceTitle;
import '../../../shared/markdown/view.dart';
import '../../../style.dart';

/// Counts only observed requests. Further calls may still be issued.
class ToolProgress extends StatelessWidget {
  final List<ConversationData> items;
  final String? status;
  const ToolProgress(this.items, this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final done = items.where((e) => e['status'] == 'completed').length;
    final failed = items.where((e) => e['status'] == 'failed').length;
    final waiting = status == '待回答' || status == '待确认';
    final stage = waiting
        ? status!
        : items.any((e) => e['status'] == 'running')
        ? '正在使用工具'
        : '正在生成回复';
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          if (!waiting)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: SizedBox(
                width: 32,
                child: LinearProgressIndicator(minHeight: 3),
              ),
            ),
          Expanded(
            child: Text(
              [
                stage,
                if (done > 0) '已完成 $done 项',
                if (failed > 0) '失败 $failed 项',
              ].join(' · '),
              style: context.small,
            ),
          ),
        ],
      ),
    );
  }
}

class ToolActivityCard extends StatefulWidget {
  final ConversationData item;
  final bool waiting;
  final bool approvalPending;
  final List<_Step>? _steps;
  const ToolActivityCard(this.item, {required this.waiting, super.key})
    : _steps = null,
      approvalPending = false;
  ToolActivityCard._(
    List<_Step> steps, {
    required this.waiting,
    required this.approvalPending,
    super.key,
  }) : item = steps.first.item,
       _steps = steps;

  static List<ToolActivityCard> forAnswer(
    AnswerVersion answer, {
    required bool waiting,
    bool approvalPending = false,
  }) {
    if (answer.tools.isEmpty) return const [];
    final steps = _activitySteps(answer.tools);
    final cards = <ToolActivityCard>[];
    for (var start = 0; start < steps.length;) {
      final first = steps[start];
      var end = start + 1;
      while (!first.standalone &&
          end < steps.length &&
          !steps[end].standalone &&
          first.item['offset'] == steps[end].item['offset']) {
        end++;
      }
      // An arriving call can extend a group without resetting its disclosure.
      cards.add(
        ToolActivityCard._(
          steps.sublist(start, end),
          waiting: waiting,
          approvalPending: approvalPending,
          key: ValueKey((answer.id, first.item['id'] ?? start)),
        ),
      );
      start = end;
    }
    return cards;
  }

  @override
  State<ToolActivityCard> createState() => _ToolActivityCardState();
}

Iterable<(Uri, Object?)> _sources(ConversationData item) sync* {
  if (item['sources'] case final List list) {
    for (final entry in list.whereType<Map>()) {
      final url = entry['url'];
      final uri = url is String ? sourceLink(url) : null;
      if (uri != null) yield (uri, entry['title']);
    }
  }
}

class _Step {
  final ConversationData item;
  final sources = <Uri, String>{};
  _Step(this.item);

  bool get web => item['type'] == 'web_search';
  bool get needsApproval =>
      item['type'] == 'mcp' || item['type'] == 'skill_python';
  bool get standalone =>
      needsApproval ||
      item['type'] == 'ask_user' ||
      item['type'] == 'show_result';
  bool get completedSearch =>
      web &&
      item['status'] == 'completed' &&
      (item['action'] == null || item['action'] == 'search');

  String? _text(String key) => switch (item[key]) {
    final String text when text.trim().isNotEmpty => text,
    _ => null,
  };
  String get title => switch (item['action']) {
    'open_page' => '打开网页',
    'find_in_page' => '页内查找',
    _ => _text('label') ?? (web ? '联网搜索' : '工具调用'),
  };
  String? get query => _text('query');
  String? get error => _text('error');
  String? get duration => switch (item['durationMs']) {
    final int ms when ms >= 1000 => '${(ms / 1000).toStringAsFixed(1)} 秒',
    final int ms when ms >= 0 => '$ms 毫秒',
    _ => null,
  };

  String status({required bool waiting, required bool approvalPending}) =>
      switch (item['status']) {
        'completed' => '已完成',
        'failed' => '失败',
        'running' when waiting && item['type'] == 'ask_user' => '待回答',
        'running' when waiting && needsApproval && approvalPending => '待确认',
        'running' when waiting => '进行中',
        _ => '已中断',
      };
}

List<_Step> _activitySteps(List<ConversationData> items) {
  final steps = <_Step>[];
  final first = <Uri, _Step>{};
  for (final item in items) {
    final step = _Step(item);
    steps.add(step);
    for (final (uri, name) in _sources(item)) {
      // Later citations refine the first search. An open or a find is a
      // separate action and must still identify the page it targeted.
      final owner = step.completedSearch ? first[uri] ??= step : step;
      owner.sources[uri] =
          searchSourceTitle(name, uri) ?? owner.sources[uri] ?? '';
    }
  }
  return steps;
}

class _ToolActivityCardState extends State<ToolActivityCard> {
  bool expanded = false;

  String _status(_Step step) => step.status(
    waiting: widget.waiting,
    approvalPending: widget.approvalPending,
  );

  @override
  Widget build(BuildContext context) {
    final steps = widget._steps ?? _activitySteps([widget.item]);
    final first = steps.first;
    final grouped = steps.length > 1;
    final canExpand =
        grouped ||
        first.sources.isNotEmpty ||
        first.query != null ||
        first.error != null;
    final show = expanded && canExpand;
    final total = <Uri>{for (final step in steps) ...step.sources.keys}.length;
    final statuses = steps.map(_status).toSet();
    final summary = ['进行中', '失败', '已中断'].where(statuses.contains).join(' · ');
    final compact = grouped && !show && steps.length > 4;
    final visible = compact
        ? [steps.first, ...steps.skip(steps.length - 2)]
        : steps;
    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (grouped)
            InkWell(
              onTap: () => setState(() => expanded = !expanded),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Icon(
                      show ? LumaIcons.down : LumaIcons.next,
                      color: context.secondary,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        [
                          '${steps.length} 项操作',
                          if (total > 0 && !show) '$total 个来源',
                          if (compact && summary.isNotEmpty) summary,
                        ].join(' · '),
                        style: context.small,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          for (final (index, step) in visible.indexed) ...[
            if (compact && index == 1)
              TextButton(
                onPressed: () => setState(() => expanded = true),
                child: Text('展开其余 ${steps.length - 3} 项'),
              ),
            Container(
              margin: EdgeInsetsDirectional.only(start: grouped ? 7 : 0),
              padding: EdgeInsetsDirectional.only(start: grouped ? 12 : 0),
              decoration: grouped
                  ? BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(color: context.line, width: 2),
                      ),
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    expanded: canExpand ? show : null,
                    button: canExpand,
                    child: InkWell(
                      onTap: canExpand
                          ? () => setState(() => expanded = !expanded)
                          : null,
                      borderRadius: BorderRadius.circular(10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: _ActivityLine(
                          title: step.title,
                          status: _status(step),
                          preview: !show && step.web
                              ? step.query ??
                                    step.sources.keys.firstOrNull?.host
                              : null,
                          technical: step.needsApproval,
                          duration: step.duration,
                          sourceCount: grouped && !show
                              ? 0
                              : step.sources.length,
                          expanded: !grouped && canExpand ? show : null,
                        ),
                      ),
                    ),
                  ),
                  if (show) ...[
                    if (step.query case final query?)
                      Text(
                        query,
                        style: context.small.copyWith(fontFamily: 'monospace'),
                      ),
                    if (step.error case final error?)
                      Text(
                        error,
                        style: context.small.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    for (final source in step.sources.entries)
                      ListTile(
                        minTileHeight: 48,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          source.value.isEmpty
                              ? source.key.toString()
                              : source.value,
                          style: context.small.copyWith(color: context.accent),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: source.value.isEmpty
                            ? null
                            : Text(
                                source.key.toString(),
                                style: context.small,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        trailing: const Icon(LumaIcons.externalLink, size: 18),
                        onTap: () => openExternalLink(context, source.key),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ActivityLine extends StatelessWidget {
  final String title, status;
  final bool technical;
  final String? duration, preview;
  final int sourceCount;
  final bool? expanded;
  const _ActivityLine({
    required this.title,
    required this.technical,
    required this.status,
    required this.sourceCount,
    this.duration,
    this.preview,
    this.expanded,
  });

  @override
  Widget build(BuildContext context) {
    final failed = status.contains('失败');
    final color = failed
        ? Theme.of(context).colorScheme.error
        : status == '待回答' || status == '待确认' || status.contains('进行中')
        ? context.accent
        : context.secondary;
    final icon = failed
        ? LumaIcons.failure
        : switch (status) {
            '待回答' => LumaIcons.messages,
            '待确认' => LumaIcons.approval,
            '进行中' || '进行中 · 已中断' => LumaIcons.clock,
            '已中断' => LumaIcons.interrupted,
            _ => LumaIcons.done,
          };
    return Row(
      spacing: 6,
      children: [
        Icon(
          technical && status == '已完成' ? LumaIcons.code : icon,
          size: 16,
          color: color,
        ),
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                title,
                style: context.small.copyWith(
                  fontFamily: technical ? 'monospace' : null,
                  fontSize: 14,
                  color: context.ink,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (preview != null)
                Text(
                  preview!.replaceAll(RegExp(r'[\n\t\r]'), ' '),
                  style: context.small.copyWith(
                    fontFamily: 'monospace',
                    color: context.ink,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              if (status != '已完成' || duration != null || sourceCount > 0)
                Text(
                  [
                    if (status != '已完成') status,
                    ?duration,
                    if (sourceCount > 0) '$sourceCount 个来源',
                  ].join(' · '),
                  style: context.small.copyWith(color: color),
                ),
            ],
          ),
        ),
        if (expanded != null)
          Icon(
            expanded! ? LumaIcons.up : LumaIcons.down,
            size: 18,
            color: context.secondary,
          ),
      ],
    );
  }
}
