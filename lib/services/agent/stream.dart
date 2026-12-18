import '../../data.dart';
import '../../meter.dart';
import 'activity.dart';
import 'problem.dart';

/// Observe wire metadata before AIMux normalizes missing values. Terminal
/// failures are sticky so a tail
/// usage frame or [DONE] can never turn a partial answer into a success.
class StreamState {
  final Meter meter;
  final ToolActivity activity;
  final int step;
  final Json anthropicUsage = {}, anthropicTools = {};
  final geminiUsage = <String, int>{};
  int geminiCodeIndex = 0;
  Problem? failure;
  bool ended = false;
  StreamState(this.meter, this.activity, this.step);

  void observe(Json event) {
    final body = event['response'] ?? event;
    if (body is! Map) return;
    if (body['id'] is String) meter.responseId = body['id'];
    if (body['model'] is String) meter.returnedModel = body['model'];
    if (body['usage'] is Map) meter.raw(body['usage']);
    final type = event['type'];
    if (type == 'response.incomplete' || body['status'] == 'incomplete') {
      failure ??=
          finishProblem(body['incomplete_details']?['reason']) ?? incomplete;
      ended = true;
    } else if (event['error'] != null ||
        body['error'] != null ||
        type == 'error' ||
        type == 'response.failed' ||
        body['status'] == 'failed') {
      failure ??= providerProblem(
        event['error'] ?? body['error'] ?? event,
        interpreter: meter.g.uses('code_interpreter'),
      );
      ended = true;
    } else if (type == 'response.completed') {
      ended = true;
      final items = body['output'];
      if (items is List) {
        for (final (i, item) in items.indexed) {
          if (item is Json) _item(item, i, true);
        }
      }
    } else if (type == 'response.output_item.added' ||
        type == 'response.output_item.done') {
      final item = event['item'];
      if (item is Json) {
        _item(item, event['output_index'], type == 'response.output_item.done');
      }
    } else if (type == 'response.output_text.annotation.added') {
      activity.citations([event['annotation']], '$step:citations');
    } else if (type == 'response.content_part.done' ||
        type == 'response.output_text.done') {
      activity.citations(
        event['part']?['annotations'] ?? event['annotations'],
        '$step:citations',
      );
    } else if (type is String && type.startsWith('response.')) {
      final parts = type.split('.');
      if (parts.length == 3 && _hosted.containsKey(parts[1])) {
        _item(
          {
            'type': parts[1],
            'id': event['item_id'],
            'status': parts.last,
            'action': event['action'],
          },
          event['output_index'],
          false,
        );
      }
    }
    final choice = (event['choices'] as List?)?.firstOrNull;
    final reason = choice?['finish_reason'];
    if (reason != null) {
      ended = true;
      failure ??= finishProblem(reason);
    }
    for (final sources in [
      choice?['delta']?['annotations'],
      choice?['message']?['annotations'],
      choice?['delta']?['citations'],
      event['citations'],
      event['search_results'],
      event['search_info']?['search_results'],
    ]) {
      if (sources != null) activity.citations(sources, '$step:citations');
    }
  }

  static const _hosted = {
    'web_search_call': 'web_search',
    'web_fetch_call': 'web_fetch',
    'web_extractor_call': 'web_fetch',
    'code_interpreter_call': 'code_interpreter',
  };

  void _item(Json item, Object? index, bool done) {
    final type = _hosted[item['type']];
    if (type == null) {
      if (item['type'] == 'message' && item['content'] is List) {
        for (final part in (item['content'] as List).whereType<Json>()) {
          activity.citations(part['annotations'], '$step:citations');
        }
      }
      return;
    }
    final action = item['action'];
    final details = action is Json ? action : const <String, dynamic>{};
    final status = switch (item['status']) {
      'failed' || 'incomplete' || 'cancelled' => 'failed',
      'completed' => 'completed',
      _ => done ? 'completed' : 'running',
    };
    final error = type == 'code_interpreter'
        ? interpreterError
        : Problem('${toolLabels[type]}失败，请检查模型和工具权限', code: type);
    if (status == 'failed') failure ??= error;
    final actionType = details['type'];
    final label = switch (actionType) {
      'open_page' => '打开网页',
      'find_in_page' => '页内查找',
      _ => null,
    };
    final links = details['sources'] ?? item['sources'];
    activity.update(
      '$step:$type:${item['id'] ?? index ?? 0}',
      type,
      status,
      label: label,
      summary: label == null ? null : '已完成$label',
      action: actionType,
      query:
          details['query'] ??
          details['pattern'] ??
          (details['queries'] is List ? details['queries'].join('、') : null),
      sources: [
        if (links is List) ...links,
        if (details['url'] is String) details,
      ],
      error: status == 'failed' ? error.message : null,
    );
  }
}
