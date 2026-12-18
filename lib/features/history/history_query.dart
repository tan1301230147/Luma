import 'package:material_ui/material_ui.dart';

import '../../domain/conversation/conversation.dart';
import '../../style.dart';

enum HistorySection {
  all('全部'),
  pinned('置顶'),
  bookmarks('书签'),
  archived('归档');

  final String label;
  const HistorySection(this.label);
}

RegExp? searchPattern(String value) {
  final query = value.trim();
  return query.isEmpty
      ? null
      : RegExp(RegExp.escape(query), caseSensitive: false, unicode: true);
}

bool hasDraft(Thread thread) =>
    thread.draft.trim().isNotEmpty || thread.draftAttachments.isNotEmpty;

class HistoryHit {
  final Thread thread;
  final int? index;
  final String source;
  final int start;

  const HistoryHit(this.thread, this.source, {this.index, this.start = 0});

  Turn? get turn => index == null ? null : thread.turns[index!];
}

Iterable<HistoryHit> turnHits(
  Thread thread,
  RegExp? query, {
  bool bookmarks = false,
}) sync* {
  for (final (i, turn) in thread.turns.indexed) {
    if (bookmarks && !turn.bookmarked) continue;
    if (query == null) {
      yield HistoryHit(
        thread,
        turn.answer.isEmpty ? turn.question : turn.answer,
        index: i,
      );
      continue;
    }
    for (final text in [turn.question, turn.answer]) {
      final match = query.firstMatch(text);
      if (match == null) continue;
      yield HistoryHit(thread, text, index: i, start: match.start);
      break;
    }
  }
}

/// Keep the store's order within each group. Search and bookmarks address
/// individual turns, while the default list has only one row per thread.
Iterable<HistoryHit> historyHits(
  List<Thread> items,
  HistorySection section,
  RegExp? query, {
  String? tag,
}) sync* {
  final bookmarks = section == HistorySection.bookmarks;
  for (final pinned in [true, false]) {
    for (final thread in items) {
      if (thread.temporary ||
          thread.pinned != pinned ||
          (tag != null && !thread.tags.contains(tag)) ||
          (section == HistorySection.archived && !thread.archived) ||
          (section == HistorySection.pinned && !pinned)) {
        continue;
      }
      if (bookmarks || query != null) {
        var found = false;
        for (final hit in turnHits(thread, query, bookmarks: bookmarks)) {
          found = true;
          yield hit;
        }
        if (found || bookmarks) continue;
      }
      if (query != null) {
        final tags = thread.tags.map((tag) => '#$tag').join(' ');
        for (final text in [thread.title, tags, thread.draft]) {
          final match = query.firstMatch(text);
          if (match == null) continue;
          yield HistoryHit(thread, text, start: match.start);
          break;
        }
        continue;
      }
      final last = thread.turns.lastOrNull;
      final preview = thread.draft.trim().isNotEmpty
          ? thread.draft
          : last == null && thread.draftAttachments.isNotEmpty
          ? '待发送附件'
          : last == null
          ? '尚无消息'
          : last.answer.isNotEmpty
          ? last.answer
          : last.error.isNotEmpty
          ? last.error
          : last.question;
      yield HistoryHit(thread, preview);
    }
  }
}

class HistorySnippet extends StatelessWidget {
  final HistoryHit hit;
  final RegExp? query;
  final int lines;
  const HistorySnippet(this.hit, this.query, {super.key, this.lines = 2});

  @override
  Widget build(BuildContext context) {
    final start = hit.start;
    final source = hit.source;
    final before = source.substring(0, start).characters.takeLast(8).toString();
    final after = source
        .substring(start)
        .characters
        .take(lines * 40)
        .toString();
    final text = '${before.length < start ? '…' : ''}$before$after';
    final pattern = query;
    final highlight = TextStyle(
      color: context.ink,
      backgroundColor: context.mist,
      fontWeight: FontWeight.w700,
    );
    final spans = <TextSpan>[];
    final spaces = RegExp(r'\s+');
    void add(String text, {TextStyle? style}) {
      if (text.isEmpty) return;
      spans.add(TextSpan(text: text.replaceAll(spaces, ' '), style: style));
    }

    var cursor = 0;
    if (pattern != null) {
      for (final match in pattern.allMatches(text)) {
        add(text.substring(cursor, match.start));
        add(match.group(0)!, style: highlight);
        cursor = match.end;
      }
    }
    add(text.substring(cursor));
    return Text.rich(
      TextSpan(children: spans),
      style: context.small.copyWith(height: 1.5),
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
    );
  }
}
