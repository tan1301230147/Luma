import 'dart:async';
import 'dart:convert';
import '../../data.dart';

typedef AskUser = Future<String> Function(List<Question> questions);

const _strings = {
  'type': 'array',
  'items': {'type': 'string'},
};
const askDefinition = {
  'type': 'function',
  'name': 'ask_user',
  'description':
      'Ask the user for missing preferences before proceeding. Never ask for secrets or permissions. Use 1-5 questions. Options (0-8) are optional, put a recommendation first and set recommended=true. Do not repeat skipped questions.',
  'inputSchema': {
    'type': 'object',
    'additionalProperties': false,
    'required': ['questions'],
    'properties': {
      'questions': {
        'type': 'array',
        'items': {
          'type': 'object',
          'additionalProperties': false,
          'required': ['title'],
          'properties': {
            'title': {'type': 'string'},
            'options': _strings,
            'multiple': {'type': 'boolean'},
            'recommended': {'type': 'boolean'},
          },
        },
      },
    },
  },
};
const resultDefinition = {
  'type': 'function',
  'name': 'show_result',
  'description':
      'Display a useful native result card in the user language. Use up to 30 rows of plain strings. table: 2-6 columns and matching cells. checklist: one task per row. chart: label and nonnegative number string. timeline: time and event. For non-tables columns can be empty. Follow with a short text takeaway, do not repeat the card.',
  'inputSchema': {
    'type': 'object',
    'additionalProperties': false,
    'required': ['title', 'kind', 'rows'],
    'properties': {
      'title': {'type': 'string'},
      'kind': {
        'type': 'string',
        'enum': ['table', 'checklist', 'chart', 'timeline'],
      },
      'columns': _strings,
      'rows': {'type': 'array', 'items': _strings},
    },
  },
};

bool _text(Object? v, int limit) =>
    v is String && v.trim().isNotEmpty && v.length <= limit;
bool _stringsOf(Object? v, int max, int limit) =>
    v is List && v.length <= max && v.every((x) => _text(x, limit));

class Question {
  final String title;
  final List<String> options;
  final bool multiple, recommended;
  const Question(this.title, this.options, this.multiple, this.recommended);

  static List<Question>? parse(Json data) {
    final list = data['questions'];
    if (data.length != 1 || list is! List || list.isEmpty || list.length > 5) {
      return null;
    }
    final questions = <Question>[];
    for (final q in list) {
      if (q is! Map ||
          !_text(q['title'], 240) ||
          q.keys.any(
            (k) => !const {
              'title',
              'options',
              'multiple',
              'recommended',
            }.contains(k),
          ) ||
          [
            'multiple',
            'recommended',
          ].any((k) => q.containsKey(k) && q[k] is! bool)) {
        return null;
      }
      final options = q.containsKey('options') ? q['options'] : const [];
      if (!_stringsOf(options, 8, 120)) return null;
      final labels = (options as List)
          .cast<String>()
          .map((e) => e.trim())
          .toList();
      if (labels.toSet().length != labels.length) return null;
      questions.add(
        Question(
          q['title'].trim(),
          labels,
          q['multiple'] == true,
          q['recommended'] == true,
        ),
      );
    }
    return questions;
  }
}

/// Owned by the running conversation, never serialized or shared between runs.
class UserPrompt {
  final List<Question> questions;
  final String destination;
  final _response = Completer<String>();
  late final choices = List.generate(questions.length, (_) => <int>{});
  late final notes = List.filled(questions.length, '');
  UserPrompt(this.questions, this.destination);
  Future<String> get response => _response.future;
  bool get ready => questions.indexed.every(
    (entry) =>
        choices[entry.$1].isNotEmpty || notes[entry.$1].trim().isNotEmpty,
  );
  void finish({bool skip = false}) {
    if (_response.isCompleted || (!skip && !ready)) return;
    _response.complete(
      jsonEncode(
        skip
            ? {'skipped': true}
            : {
                'answers': [
                  for (final (i, q) in questions.indexed)
                    {
                      'title': q.title,
                      'selected': [
                        for (final index in choices[i]) q.options[index],
                      ],
                      if (notes[i].trim().isNotEmpty) 'text': notes[i].trim(),
                    },
                ],
              },
      ),
    );
  }
}

class ResultData {
  final String kind, title;
  final List<String> columns;
  final List<List<String>> rows;
  ResultData._(this.kind, this.title, this.columns, this.rows);
  // Validate again on load. Saved chats may have been edited externally.
  static ResultData? parse(Object? data) {
    if (data is! Map ||
        !_text(data['title'], 160) ||
        data.keys.any(
          (k) => !const {'title', 'kind', 'columns', 'rows'}.contains(k),
        )) {
      return null;
    }
    final cols = data['columns'] ?? const [];
    final rows = data['rows'];
    final kind = data['kind'];
    if (!_stringsOf(cols, 6, 80) ||
        rows is! List ||
        rows.isEmpty ||
        rows.length > 30) {
      return null;
    }
    final columns = (cols as List).cast<String>();
    final width = switch (kind) {
      'table' when columns.length >= 2 => columns.length,
      'checklist' => 1,
      'chart' || 'timeline' => 2,
      _ => 0,
    };
    if (width == 0 || columns.isNotEmpty && columns.length != width) {
      return null;
    }
    final values = <List<String>>[];
    var size = 0;
    for (final row in rows) {
      if (row is! List || row.length != width || !_stringsOf(row, width, 400)) {
        return null;
      }
      if (kind == 'chart') {
        final n = double.tryParse(row[1]);
        if (n == null || !n.isFinite || n < 0) return null;
      }
      final cells = row.cast<String>();
      for (final cell in cells) {
        size += cell.length;
      }
      if (size > 12000) return null;
      values.add(cells);
    }
    return ResultData._(kind, data['title'], columns, values);
  }
}
