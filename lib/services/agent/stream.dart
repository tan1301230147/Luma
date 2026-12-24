import '../../data.dart';
import '../../meter.dart';
import 'activity.dart';
import 'problem.dart';
import 'reasoning_summary.dart';

/// Observe wire metadata before AIMux normalizes missing values. Terminal
/// failures are sticky so a tail
/// usage frame or [DONE] can never turn a partial answer into a success.
class StreamState {
  final Meter meter;
  final ToolActivity _activity;
  ToolActivity get activity => closed ? ToolActivity((_) {}) : _activity;
  final int step;
  final Json anthropicUsage = {}, anthropicTools = {};
  final geminiUsage = <String, int>{};
  Problem? failure;
  bool ended = false;
  // A retry is safe only before content, tool activity or other effects.
  bool replayUnsafe = false;
  void Function()? onEvent;
  void Function()? onConnected;
  void received(Json event) {
    final type = event['type'];
    if (type == 'ping' || type == 'heartbeat' || event.isEmpty) return;
    onEvent?.call();
    // Only known setup frames may be replayed. Unknown payloads can
    // contain hosted tool calls, usage, signatures or assistant content.

    if (type == 'response.created' || type == 'response.in_progress') {
      final response = event['response'];
      if (response is Map &&
          (response['output'] == null ||
              response['output'] is List &&
                  (response['output'] as List).isEmpty)) {
        return;
      }
    }
    replayUnsafe = true;
  }

  // A terminal frame can still be followed by usage. Seal only once the
  // adapter has finished this request, before dispatching any tools.
  bool _closed = false;
  bool get closed => _closed;
  void close() => _closed = true;
  String completedText = '';
  final images = <String, String>{};
  final ReasoningSummary? _summary;
  StreamState(
    this.meter,
    this._activity,
    this.step, {
    void Function(String requestId, String text)? onReasoningSummary,
  }) : _summary = meter.g.responses && onReasoningSummary != null
           ? ReasoningSummary((text) => onReasoningSummary(meter.id, text))
           : null;

  void observe(Json event) {
    if (closed) return;
    final body = event['response'] ?? event;
    if (body is! Map) return;
    if (body['id'] is String) meter.responseId = body['id'];
    if (body['model'] is String) meter.returnedModel = body['model'];
    if (body['usage'] is Map) meter.raw(body['usage']);
    if (!ended) _summary?.observe(event, body);
    final type = event['type'];
    if (type == 'response.incomplete' || body['status'] == 'incomplete') {
      failure ??=
          finishProblem(body['incomplete_details']?['reason']) ?? incomplete;
      if (failure?.code == 'length' && body['output'] is List) {
        _captureText(body['output']);
      }
      ended = true;
    } else if (event['error'] != null ||
        body['error'] != null ||
        type == 'error' ||
        type == 'response.failed' ||
        body['status'] == 'failed') {
      failure ??= providerProblem(event['error'] ?? body['error'] ?? event);
      ended = true;
    } else if (type == 'response.completed') {
      ended = true;
      final items = body['output'];
      if (items is List) {
        for (final (i, item) in items.indexed) {
          if (item is! Json) continue;
          _item(item, i, true);
        }
        _captureText(items);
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

  void _captureText(List items) {
    final text = StringBuffer();
    for (final item in items.whereType<Json>()) {
      if (item['type'] != 'message' ||
          item['role'] != 'assistant' ||
          item['content'] is! List) {
        continue;
      }
      for (final part in (item['content'] as List).whereType<Json>()) {
        if (part['type'] == 'output_text' && part['text'] is String) {
          text.write(part['text']);
        }
      }
    }
    final next = text.toString();
    if (next.startsWith(completedText)) completedText = next;
  }

  static const _hosted = {
    'web_search_call': 'web_search',
    'tool_search_call': 'tool_search',
    'openrouter:web_search': 'web_search',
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
    if (type == 'tool_search' && item['execution'] == 'client') {
      failure ??= const Problem(
        '供应商要求客户端执行工具搜索，请关闭工具搜索后重试',
        code: 'tool_search',
      );
      return;
    }
    final action = item['action'];
    final details = action is Json ? action : const <String, dynamic>{};
    final status = switch (item['status']) {
      'failed' || 'incomplete' || 'cancelled' => 'failed',
      'completed' => 'completed',
      _ => done ? 'completed' : 'running',
    };
    final error = Problem('${toolLabels[type]}失败，请检查模型和工具权限', code: type);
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
