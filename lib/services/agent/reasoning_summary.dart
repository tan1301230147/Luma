import 'dart:collection';

import '../../data.dart';

/// One Responses request. Only explicitly public summary events and
/// reasoning.summary[].summary_text are eligible for display.
class ReasoningSummary {
  final void Function(String) _publish;
  final _items = <_Item>[];

  ReasoningSummary(this._publish);

  void observe(Json event, Map body) {
    final type = event['type'];
    switch (type) {
      case 'response.reasoning_summary_text.delta':
      case 'response.reasoning_summary_text.done':
      case 'response.reasoning_summary_part.done':
        final delta = type == 'response.reasoning_summary_text.delta';
        _update(
          event['item_id'],
          event['output_index'],
          event['summary_index'],
          delta
              ? event['delta']
              : type == 'response.reasoning_summary_text.done'
              ? event['text']
              : _publicText(event['part']),
          delta: delta,
          sequence: event['sequence_number'],
        );
      case 'response.output_item.done':
        _capture(event['item'], event['output_index']);
      case 'response.completed':
      case 'response.incomplete':
      case 'response.failed':
        final items = body['output'];
        if (items is List) {
          for (final (i, item) in items.indexed) {
            _capture(item, i);
          }
        }
    }
  }

  Object? _publicText(Object? part) =>
      part is Map && part['type'] == 'summary_text' ? part['text'] : null;

  void _capture(Object? item, Object? output) {
    if (item is! Map || item['type'] != 'reasoning') return;
    final parts = item['summary'];
    if (parts is! List) return;
    for (final (i, part) in parts.indexed) {
      _update(item['id'], output, i, _publicText(part));
    }
  }

  void _update(
    Object? id,
    Object? output,
    Object? index,
    Object? text, {
    bool delta = false,
    Object? sequence,
  }) {
    if (text is! String || text.isEmpty || index is! int || index < 0) return;
    final position = output is int && output >= 0 ? output : null;
    final name = id is String && id.isNotEmpty ? id : null;
    if (name == null && position == null) return;
    final item = _resolve(name, position);
    final part = item.parts.putIfAbsent(index, _Part.new);
    if (delta) {
      if (part.done) return;
      if (sequence is int) {
        if (sequence <= part.lastSequence) return;
        part.lastSequence = sequence;
      }
      part.text += text;
    } else {
      part.done = true;
      if (part.text == text || text.trim().isEmpty) return;
      part.text = text;
    }

    final summary = _items
        .expand((item) => item.parts.values)
        .map((part) => part.text.trim())
        .where((value) => value.isNotEmpty)
        .join('\n\n');
    if (summary.isNotEmpty) _publish(summary);
  }

  // Some compatible endpoints omit the ID in either the delta or final item.
  // Never combine distinct IDs just because they share an output index.
  _Item _resolve(String? id, int? position) {
    for (final item in _items) {
      if (id != null && item.id != null) {
        if (id != item.id) continue;
      } else if (item.position != position) {
        continue;
      }
      item.id ??= id;
      return item;
    }
    final next = _Item(id, position ?? _items.length);
    _items.add(next);
    _items.sort((a, b) => a.position.compareTo(b.position));
    return next;
  }
}

class _Item {
  String? id;
  final int position;
  final parts = SplayTreeMap<int, _Part>();
  _Item(this.id, this.position);
}

class _Part {
  String text = '';
  int lastSequence = -1;
  bool done = false;
}
