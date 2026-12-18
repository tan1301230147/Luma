import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../native_core.dart';

/// Executed off the UI isolate. Keep the native parser and its ownership
/// contract independent of Flutter-specific math rendering.
List parseMessage((String, bool) work) {
  final (source, rich) = work;
  if (source.length > 1024 * 1024) return [];
  final math = _Equations();
  final protected = math.protect(source);
  if (math.values.isNotEmpty && utf8.encode(source).length > 1024 * 1024) {
    return [];
  }
  final bytes = utf8.encode(protected);
  if (bytes.length > 1024 * 1024) return [];
  final lib = openCore();
  final render = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>, UintPtr, Uint8),
        Pointer<Utf8> Function(Pointer<Utf8>, int, int)
      >('luma_markdown');
  final release = lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('luma_free');
  final src = calloc<Uint8>(bytes.length + 1);
  final Pointer<Utf8> result;
  try {
    src.asTypedList(bytes.length).setAll(0, bytes);
    result = render(src.cast(), bytes.length, rich ? 1 : 0);
  } finally {
    calloc.free(src);
  }
  if (result == nullptr) return [];
  try {
    final events = jsonDecode(result.toDartString()) as List;
    return math.values.isEmpty ? events : math.restore(events).toList();
  } finally {
    release(result);
  }
}

/// Hide complete equations before CommonMark consumes backslashes, underscores
/// or line breaks. Code, link destinations and fenced content stay verbatim.
class _Equations {
  static final _markers = RegExp(
    r'(?<!\\)(?:\$\$?|\\[()\[\]]|`+|~{3,}|\n[ \t]*\n)',
  );
  static final _slot = RegExp('\ue000([0-9]+)\ue001');
  static const _closing = {
    r'$': r'$',
    r'$$': r'$$',
    r'\(': r'\)',
    r'\[': r'\]',
  };
  final values = <({String raw, String tex, bool display})>[];

  String protect(String source) {
    if (source.contains('\ue000') ||
        !(source.contains(r'$') ||
            source.contains(r'\(') ||
            source.contains(r'\['))) {
      return source;
    }
    final output = StringBuffer();
    var cursor = 0;
    RegExpMatch? opening;
    String? code;
    for (final marker in _markers.allMatches(source)) {
      final token = marker[0]!;
      if (token.startsWith('`') || token.startsWith('~')) {
        if (code == null) {
          code = token;
        } else if (token == code ||
            (code.length >= 3 && token.startsWith(code))) {
          code = null;
        }
        opening = null;
        continue;
      }
      if (code != null) continue;
      final start = opening;
      if (start != null && _closing[start[0]] == token) {
        final body = source.substring(start.end, marker.start);
        final tex = body.trim();
        final display = token == r'$$' || token == r'\]';
        if (tex.isNotEmpty &&
            tex.length <= 2048 &&
            (display || !tex.contains('\n')) &&
            (token != r'$' ||
                (body == tex &&
                    RegExp(r'\d').matchAsPrefix(source, marker.end) == null))) {
          output.write(source.substring(cursor, start.start));
          output.write('\ue000${values.length}\ue001');
          values.add((
            raw: source.substring(start.start, marker.end),
            tex: tex,
            display: display,
          ));
          cursor = marker.end;
          opening = null;
          if (values.length == 128) break;
          continue;
        }
      }
      opening = _closing.containsKey(token) ? marker : null;
    }
    if (values.isEmpty) return source;
    output.write(source.substring(cursor));
    return output.toString();
  }

  Iterable<List> restore(List events) sync* {
    for (final List e in events) {
      final index = switch (e.first) {
        'text' || 'code' => 1,
        'block' => 2,
        '+' when e[1] == 'link' => 2,
        _ => null,
      };
      if (index == null || !(e[index] as String).contains('\ue000')) {
        yield e;
        continue;
      }
      final text = e[index] as String;
      var cursor = 0;
      final plain = StringBuffer();
      for (final part in _slot.allMatches(text)) {
        final i = int.tryParse(part[1]!);
        if (i == null || i >= values.length) continue;
        final formula = values[i];
        final before = text.substring(cursor, part.start);
        if (e.first == 'text') {
          if (before.isNotEmpty) yield ['text', before];
          yield [formula.display ? 'displayMath' : 'math', formula.tex];
        } else {
          plain.write(before);
          plain.write(formula.raw);
        }
        cursor = part.end;
      }
      final tail = text.substring(cursor);
      if (e.first == 'text') {
        if (tail.isNotEmpty) yield ['text', tail];
      } else {
        plain.write(tail);
        e[index] = plain.toString();
        if (e.first == 'block') e[3] = [];
        yield e;
      }
    }
  }
}

class Node {
  final String kind;
  final dynamic value;
  final List<Node> children = [];
  Node(this.kind, [this.value]);

  static Node tree(List events) {
    final root = Node('root'), stack = [root];
    for (final e in events) {
      if (e[0] == '-') {
        stack.removeLast();
        continue;
      }
      final n = e[0] == '+'
          ? Node(e[1], e.length > 2 ? e[2] : null)
          : Node(
              e[0],
              e[0] == 'block'
                  ? e
                  : e.length > 1
                  ? e[1]
                  : null,
            );
      stack.last.children.add(n);
      if (e[0] == '+') stack.add(n);
    }
    return root;
  }

  String get plainText => switch (kind) {
    'text' || 'code' || 'math' || 'displayMath' => value as String,
    'block' => value[2] as String,
    'root' || 'quote' => children.map((n) => n.plainText).join('\n\n'),
    'table' => tsv,
    'list' => [
      for (final (i, child) in children.indexed)
        (value == null ? '• ' : '${value + i}. ') + child.plainText,
    ].join('\n'),
    'item' =>
      children
          .map((n) => n.kind == 'list' ? '\n${n.plainText}' : n.plainText)
          .join(),
    'link' when children.isEmpty => value as String,
    _ => children.map((n) => n.plainText).join(),
  };

  String get tsv => children
      .map(
        (row) => row.children
            .map((c) => c.plainText.replaceAll(RegExp(r'[\t\r\n]+'), ' '))
            .join('\t'),
      )
      .join('\n');

  Iterable<Node> descendants(String type) sync* {
    if (kind == type) yield this;
    for (final n in children) {
      yield* n.descendants(type);
    }
  }
}
