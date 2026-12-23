import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../domain/conversation/conversation.dart';
import '../../style.dart';
import 'history_query.dart';

/// Returns a turn id. Leaving the dialog without choosing a result keeps the
/// caller's reading position intact.
Future<String?> searchThread(BuildContext context, Thread thread) {
  var index = 0;
  RegExp? query;
  var hits = <HistoryHit>[];
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final hit = hits.isEmpty ? null : hits[index];
        void move(int step) =>
            update(() => index = (index + step) % hits.length);
        return AlertDialog(
          title: const Text('在对话中查找'),
          scrollable: true,
          insetPadding: const EdgeInsets.all(16),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    labelText: '问题或回答',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                  onChanged: (value) => update(() {
                    index = 0;
                    query = searchPattern(value);
                    hits = query == null
                        ? []
                        : turnHits(thread, query).toList();
                  }),
                  onSubmitted: (_) {
                    if (hits.length > 1) move(1);
                  },
                ),
                if (query != null)
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            hit == null
                                ? '没有匹配结果'
                                : '${index + 1} / ${hits.length}',
                            style: ctx.small,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '上一个匹配',
                        onPressed: hits.length < 2 ? null : () => move(-1),
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      ),
                      IconButton(
                        tooltip: '下一个匹配',
                        onPressed: hits.length < 2 ? null : () => move(1),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ],
                  ),
                if (hit != null) ...[
                  Text('第 ${hit.index! + 1} 轮', style: ctx.strong),
                  const SizedBox(height: 8),
                  HistorySnippet(hit, query, lines: 4),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            prism.FilledButton(
              onPressed: hit == null
                  ? null
                  : () => Navigator.pop(ctx, hit.turn!.id),
              child: const Text('定位'),
            ),
          ],
        );
      },
    ),
  );
}
