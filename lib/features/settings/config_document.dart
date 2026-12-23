import 'dart:convert';

import '../../data.dart';

const configEncoder = JsonEncoder.withIndent('  ');

/// Never pass a decoder exception to a widget. It may contain the source text.
class ConfigIssue implements Exception {
  final String message;
  final int? offset;
  const ConfigIssue(this.message, [this.offset]);
}

Future<String> readConfigStream(Stream<List<int>> chunks) async {
  var size = 0;
  return utf8.decoder
      .bind(
        chunks.map((chunk) {
          size += chunk.length;
          if (size > 4 * 1024 * 1024) throw const ConfigIssue('配置文件超过 4 MB');
          return chunk;
        }),
      )
      .join();
}

dynamic decodeConfigText(String text) {
  try {
    return jsonDecode(text);
  } on FormatException catch (error) {
    final offset = error.offset ?? 0;
    final before = text.substring(0, offset);
    final line = '\n'.allMatches(before).length + 1;
    final column = offset - before.lastIndexOf('\n');
    throw ConfigIssue('第 $line 行，第 $column 列 · JSON 语法错误', offset);
  }
}

Book checkConfigText(String text) {
  final data = decodeConfigText(text);
  try {
    return parseConfig(data);
  } on FormatException catch (error) {
    final offset = _fieldOffset(text, error.message.split(' ').first);
    final line = offset == null
        ? null
        : '\n'.allMatches(text.substring(0, offset)).length + 1;
    throw ConfigIssue(
      [if (line != null) '第 $line 行', error.message].join(' · '),
      offset,
    );
  }
}

/// Walk only the tokens of an already decoded document so repeated keys in
/// other providers or quoted fragments in the prompt cannot skew the line.
int? _fieldOffset(String text, String field) {
  final tokens = RegExp(r'"(?:\\.|[^"\\])*"|[{}\[\]:,]|[^\s{}\[\]:,"]+');
  final states = <({String path, bool array, int index})>[];
  var path = '';
  int? nearest;
  for (final token in tokens.allMatches(text)) {
    final value = token.group(0)!;
    if (value == '}' || value == ']') {
      path = states.removeLast().path;
      continue;
    }
    if (value == ':') continue;
    if (value == ',') {
      final top = states.removeLast();
      states.add((path: top.path, array: top.array, index: top.index + 1));
      path = top.path;
      continue;
    }
    if (states.isNotEmpty) {
      final top = states.last;
      if (top.array) {
        path = '${top.path}[${top.index}]';
      } else if (path == top.path && value.startsWith('"')) {
        path = [if (top.path.isNotEmpty) top.path, jsonDecode(value)].join('.');
      }
    }
    if (path == field) return token.start;
    if (path.isNotEmpty &&
        (field.startsWith('$path.') || field.startsWith('$path['))) {
      nearest = token.start;
    }
    if (value == '{' || value == '[') {
      states.add((path: path, array: value == '[', index: 0));
    }
  }
  return nearest;
}

String maskedConfig(Book book) => configEncoder.convert({
  ...book.toJson(),
  'items': [
    for (final item in book.items)
      {...item.toJson(), 'key': item.key.isEmpty ? '' : '••••••••'},
  ],
});
