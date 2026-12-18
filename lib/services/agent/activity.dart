import '../../data.dart';

/// Each update replaces the entry with the same id. Notes are compatibility
/// summaries and are sent only once, on completion.
class ToolActivity {
  final void Function(String) note;
  final void Function(Json)? onActivity;
  final _items = <String, Json>{};
  String? lastSearch;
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
  }) {
    final old = _items[id];
    if (old?['status'] == 'failed' ||
        old?['status'] == 'completed' && status == 'running') {
      return;
    }
    if (type == 'web_search' || type == 'web_fetch') lastSearch = id;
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
            (previous['title'] == link['title'] ||
                link['title'] == Uri.parse(url).host)) {
          continue;
        }
        if (links.length >= 100 && previous == null) continue;
        links[url] = link;
        changed = true;
      }
    }
    final nextLabel = label ?? old?['label'] ?? toolLabels[type] ?? type;
    final nextAction = action is String ? action : old?['action'];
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
    final item = _items[id] = {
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
              'web_fetch' => '已读取网页',
              'code_interpreter' => '已运行代码解释器',
              _ => nextLabel,
            },
      );
    }
  }

  void citations(Object? sources, String fallbackId) {
    if (sources is! List || !sources.any((s) => _source(s) != null)) return;
    final id = lastSearch ?? fallbackId;
    final old = _items[id];
    update(
      id,
      old?['type'] ?? 'web_search',
      old?['status'] ?? 'completed',
      sources: sources,
    );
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
  final title = source is Map ? source['title'] : null;
  return {
    'url': url,
    'title': title is String && title.trim().isNotEmpty
        ? title.substring(0, title.length.clamp(0, 256))
        : uri.host,
  };
}
