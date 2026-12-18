import 'package:material_ui/material_ui.dart';

import '../../../domain/conversation/conversation.dart';
import '../../../shared/markdown/view.dart';
import '../../../style.dart';

class ToolActivityCard extends StatefulWidget {
  final ConversationData item;
  final bool waiting;
  const ToolActivityCard(this.item, {required this.waiting, super.key});

  @override
  State<ToolActivityCard> createState() => _ToolActivityCardState();
}

class _ToolActivityCardState extends State<ToolActivityCard> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    String? text(String key) => item[key] is String ? item[key] : null;
    final title = text('label') ?? '工具调用';
    final query = text('query');
    final error = text('error');
    final sources = <Uri, String>{};
    if (item['sources'] case final List list) {
      for (final entry in list.whereType<Map>()) {
        final url = entry['url'];
        final uri = url is String ? sourceLink(url) : null;
        if (uri == null) continue;
        final name = entry['title'];
        sources[uri] = name is String && name.trim().isNotEmpty
            ? name
            : uri.host;
      }
    }
    final canExpand = sources.isNotEmpty || query != null || error != null;
    final (status, icon, color) = switch (item['status']) {
      'completed' => (
        '已完成',
        Icons.check_circle_outline_rounded,
        context.accent,
      ),
      'running' when widget.waiting => (
        '进行中',
        Icons.schedule_rounded,
        context.accent,
      ),
      'failed' => (
        '失败',
        Icons.error_outline_rounded,
        Theme.of(context).colorScheme.error,
      ),
      _ => ('已中断', Icons.pause_circle_outline_rounded, context.secondary),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: context.card,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: canExpand ? expanded : null,
              child: InkWell(
                onTap: canExpand
                    ? () => setState(() => expanded = !expanded)
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(icon, size: 18, color: color),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: context.strong),
                            Text(
                              [
                                status,
                                if (sources.isNotEmpty) '${sources.length} 个来源',
                              ].join('  ·  '),
                              style: context.small,
                            ),
                          ],
                        ),
                      ),
                      if (canExpand)
                        Icon(
                          expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (expanded) ...[
              if (query != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Text(query, style: context.small),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Text(
                    error,
                    style: context.small.copyWith(color: color),
                  ),
                ),
              for (final source in sources.entries)
                ListTile(
                  minTileHeight: 48,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    source.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(source.key.host, style: context.small),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => openExternalLink(context, source.key),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
