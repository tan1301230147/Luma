import 'package:material_ui/material_ui.dart';

import '../../../domain/conversation/conversation.dart';
import '../../../services/agent/activity.dart' show searchSourceTitle;
import '../../../shared/markdown/view.dart';
import '../../../style.dart';

class ToolActivityCard extends StatefulWidget {
  final ConversationData item;
  final bool waiting;
  final Map<Uri, String>? _titles;
  const ToolActivityCard(this.item, {required this.waiting, super.key})
    : _titles = null;
  const ToolActivityCard._(
    this.item,
    this._titles, {
    required this.waiting,
    super.key,
  });

  static List<ToolActivityCard> forAnswer(
    AnswerVersion answer, {
    required bool waiting,
  }) {
    if (answer.tools.isEmpty) return const [];
    final titles = _searchTitles(answer.tools);
    return [
      for (final (index, item) in answer.tools.indexed)
        ToolActivityCard._(
          item,
          titles[index],
          waiting: waiting,
          key: ValueKey((answer.id, index)),
        ),
    ];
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

bool _completedSearch(ConversationData item) =>
    item['type'] == 'web_search' &&
    item['status'] == 'completed' &&
    (item['action'] == null || item['action'] == 'search');

Map<int, Map<Uri, String>> _searchTitles(List<ConversationData> items) {
  final cards = <int, Map<Uri, String>>{};
  final first = <Uri, int>{};
  for (final (index, item) in items.indexed) {
    if (!_completedSearch(item)) continue;
    cards[index] = {};
    for (final (uri, name) in _sources(item)) {
      final title = searchSourceTitle(name, uri);
      if (title == null) continue;
      // Keep the first position, even when a later search gets the citation.
      final owner = first[uri] ??= index;
      cards[owner]![uri] = title;
    }
  }
  return cards;
}

class _ToolActivityCardState extends State<ToolActivityCard> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    if (_completedSearch(item)) {
      final titles = widget._titles ?? _searchTitles([item])[0]!;
      return titles.isEmpty ? const SizedBox.shrink() : _SearchTitles(titles);
    }
    String? text(String key) => item[key] is String ? item[key] : null;
    final title = text('label') ?? '工具调用';
    final query = text('query');
    final error = text('error');
    final sources = <Uri, String>{
      for (final (uri, name) in _sources(item))
        uri: name is String && name.trim().isNotEmpty ? name : uri.host,
    };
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

class _SearchTitles extends StatefulWidget {
  final Map<Uri, String> sources;
  const _SearchTitles(this.sources);

  @override
  State<_SearchTitles> createState() => _SearchTitlesState();
}

class _SearchTitlesState extends State<_SearchTitles> {
  static const preview = 3;
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final sources = widget.sources.entries;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Group([
        for (final source in expanded ? sources : sources.take(preview))
          Semantics(
            link: true,
            child: InkWell(
              onTap: () => openExternalLink(context, source.key),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: AlignmentDirectional.centerStart,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  source.value,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.accent,
                    decoration: TextDecoration.underline,
                    decorationColor: context.accent,
                  ),
                ),
              ),
            ),
          ),
        if (sources.length > preview)
          Semantics(
            expanded: expanded,
            child: TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => expanded = !expanded),
              icon: Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              label: Text(expanded ? '收起' : '展开全部'),
            ),
          ),
      ]),
    );
  }
}
