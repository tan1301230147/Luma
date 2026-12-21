import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../../native_core.dart';

// An exclusive native handle follows a single answer, including when an
// isolate finishes after the widget was unmounted.
class MarkdownStreamParser {
  static final _free = openCore()
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('luma_markdown_stream_free');
  static final _cleanup = Finalizer<int>(
    (address) => _free(Pointer.fromAddress(address)),
  );
  Pointer<Void> _handle = nullptr;
  Node? _previous;
  bool _busy = false, _disposed = false;

  void _reset() {
    if (_handle != nullptr) {
      _cleanup.detach(this);
      _free(_handle);
      _handle = nullptr;
    }
    _previous = null;
  }

  void dispose() {
    _disposed = true;
    if (!_busy) _reset();
  }

  Future<Node?> parse(String source, {required bool rich}) async {
    if (_disposed || _busy) throw StateError('解析器已关闭或正在使用');
    _busy = true;
    try {
      if (!rich && _handle == nullptr) {
        _handle = openCore()
            .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
              'luma_markdown_stream_new',
            )();
        if (_handle != nullptr) {
          _cleanup.attach(this, _handle.address, detach: this);
        }
      }
      final (keep, events) = await _parseAway(
        source,
        rich,
        rich ? 0 : _handle.address,
      );
      final old = _previous?.children ?? const <Node>[];
      if (keep > old.length) throw const FormatException('无效的段落位置');
      if (events.isEmpty && keep == 0) {
        _reset();
        return null;
      }
      final result = Node('root')..children.addAll(old.take(keep));
      for (final node in Node.tree(events).children) {
        final i = result.children.length;
        result.children.add(
          i < old.length && old[i].sameAs(node) ? old[i] : node,
        );
      }
      _previous = result;
      return result;
    } catch (_) {
      _reset();
      final events = await Isolate.run(_fullParse(source, rich));
      return events.isEmpty ? null : Node.tree(events);
    } finally {
      _busy = false;
      if (rich || _disposed) _reset();
    }
  }
}

// Construct closures outside of the parser so the isolate does not capture
// its previous tree, finalizer or the widget that owns it.
List Function() _fullParse(String source, bool rich) =>
    () => parseMessage((source, rich));
Future<(int, List)> _parseAway(String source, bool rich, int address) =>
    Isolate.run(() => _parse((source, rich), address));

/// Executed off the UI isolate. Keep the native parser and its ownership
/// contract independent of Flutter-specific math rendering.
List parseMessage((String, bool) work) => _parse(work, 0).$2;

(int, List) _parse((String, bool) work, int address) {
  final (source, rich) = work;
  if (source.length > 1024 * 1024) return (0, const []);
  final math = _Equations();
  final protected = math.protect(source);
  if (math.values.isNotEmpty && utf8.encode(source).length > 1024 * 1024) {
    return (0, const []);
  }
  final bytes = utf8.encode(protected);
  if (bytes.length > 1024 * 1024) return (0, const []);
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
    result = address == 0
        ? render(src.cast(), bytes.length, rich ? 1 : 0)
        : lib.lookupFunction<
            Pointer<Utf8> Function(
              Pointer<Void>,
              Pointer<Utf8>,
              UintPtr,
              Uint8,
            ),
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>, int, int)
          >('luma_markdown_stream_parse')(
            Pointer.fromAddress(address),
            src.cast(),
            bytes.length,
            0,
          );
  } finally {
    calloc.free(src);
  }
  if (result == nullptr) return (0, const []);
  try {
    final data = jsonDecode(result.toDartString()) as List;
    final keep = address == 0 ? 0 : data[0] as int;
    final events = address == 0 ? data : data[1] as List;
    return (keep, math.values.isEmpty ? events : math.restore(events).toList());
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

  bool sameAs(Node other) =>
      identical(this, other) ||
      (kind == other.kind &&
          _equal(value, other.value) &&
          _equal(children, other.children));

  static bool _equal(Object? a, Object? b) {
    if (a == b) return true;
    if (a is Node && b is Node) return a.sameAs(b);
    if (a is! List || b is! List || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_equal(a[i], b[i])) return false;
    }
    return true;
  }

  late final int codeCount = kind == 'block'
      ? 1
      : children.fold<int>(0, (count, child) => count + child.codeCount);
  late final bool hasTable = kind == 'table' || children.any((n) => n.hasTable);
  late final List<Node> headings = [
    if (kind == 'heading') this,
    for (final child in children) ...child.headings,
  ];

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
