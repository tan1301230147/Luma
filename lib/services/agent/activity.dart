import '../../data.dart';

/// Each update replaces the entry with the same id. Notes are compatibility
/// summaries and are sent only once, on completion.
class ToolActivity {
  final void Function(String) note;
  final void Function(Json)? onActivity;
  final _items = <String, Json>{};
  final _searchByUrl = <String, String>{};
  String? lastSearch;
  final _timers = <String, Stopwatch>{};
  ToolActivity(this.note, [this.onActivity]);

  void update(
    String id,
    String type,
    String status, {
    String? label,
    String? summary,
    Object? action,
    Object? query,
    Object? sources,
    String? error,
    Json? card,
  }) {
    final old = _items[id];
    if (old?['status'] == 'failed' ||
        old?['status'] == 'completed' && status == 'running') {
      return;
    }
    final nextAction = action is String ? action : old?['action'];
    final search =
        type == 'web_search' && (nextAction == null || nextAction == 'search');
    if (type == 'web_search' && old == null) lastSearch = id;
    final links = <String, Json>{
      for (final link in old?['sources'] ?? []) link['url']: link,
    };
    var changed = false;
    if (sources is List) {
      for (final source in sources) {
        final link = _source(source);
        if (link == null) continue;
        final url = link['url'] as String;
        final previous = links[url];
        if (previous != null &&
            (link['title'] == null || previous['title'] == link['title'])) {
          continue;
        }
        if (links.length >= 100 && previous == null) continue;
        links[url] = link;
        if (search) _searchByUrl[url] = id;
        changed = true;
      }
    }
    final nextLabel = label ?? old?['label'] ?? toolLabels[type] ?? type;
    final nextQuery = query is String && query.isNotEmpty
        ? query.substring(0, query.length.clamp(0, 512))
        : old?['query'];
    if (!changed &&
        status == old?['status'] &&
        nextLabel == old?['label'] &&
        nextAction == old?['action'] &&
        nextQuery == old?['query']) {
      return;
    }
    if (status == 'running') {
      _timers.putIfAbsent(id, () => Stopwatch()..start());
    }
    // Citation frames can add sources after the timer has stopped.
    final elapsed = status == 'running'
        ? null
        : _timers.remove(id)?.elapsedMilliseconds ?? old?['durationMs'];
    final item = _items[id] = {
      'durationMs': ?elapsed,
      'card': ?card,
      'id': id,
      'type': type,
      'status': status,
      'label': nextLabel,
      'action': ?nextAction,
      'query': ?nextQuery,
      'error': ?error,
      'sources': links.values.toList(),
    };
    onActivity?.call(item);
    if (status == 'completed' && old?['status'] != 'completed') {
      note(
        summary ??
            switch (type) {
              'web_search' => '已联网搜索',
              'tool_search' => '已搜索工具',
              _ => nextLabel,
            },
      );
    }
  }

  void citations(Object? sources, String fallbackId) {
    if (sources is! List) return;
    // A single annotation frame may cite results from several searches.
    final groups = <String, List<Json>>{};
    for (final source in sources) {
      final link = _source(source);
      if (link == null) continue;
      final id = _searchByUrl[link['url']] ?? lastSearch ?? fallbackId;
      (groups[id] ??= []).add(link);
    }
    for (final MapEntry(key: id, value: links) in groups.entries) {
      final old = _items[id];
      update(
        id,
        old?['type'] ?? 'web_search',
        old?['status'] ?? 'completed',
        sources: links,
      );
    }
  }

  void failRunning(String reason) {
    for (final item in _items.values.toList()) {
      if (item['status'] == 'running') {
        update(item['id'], item['type'], 'failed', error: reason);
      }
    }
  }
}

Json? _source(Object? source) {
  if (source is Map && source['url_citation'] is Map) {
    source = source['url_citation'];
  }
  final url = source is Map ? source['url'] ?? source['link'] : source;
  if (url is! String ||
      url.length > 4096 ||
      url.contains(RegExp(r'[\x00-\x20]'))) {
    return null;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final title = source is Map ? searchSourceTitle(source['title'], uri) : null;
  return {
    'url': url,
    if (title != null) 'title': String.fromCharCodes(title.runes.take(256)),
  };
}

/// Older activities used the host as a placeholder for an unknown title.
String? searchSourceTitle(Object? value, Uri uri) {
  if (value is! String) return null;
  final title = value.trim();
  if (title.isEmpty ||
      title.toLowerCase() == uri.host ||
      title == uri.toString()) {
    return null;
  }
  return title;
}
