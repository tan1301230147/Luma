import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'native_core.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'style.dart';

List parseMessage((String, bool) work) {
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
  final bytes = utf8.encode(work.$1);
  final src = calloc<Uint8>(bytes.length + 1);
  src.asTypedList(bytes.length).setAll(0, bytes);
  final result = render(src.cast(), bytes.length, work.$2 ? 1 : 0);
  calloc.free(src);
  if (result == nullptr) return [];
  try {
    return jsonDecode(result.toDartString());
  } finally {
    release(result);
  }
}

class Node {
  final String kind;
  final dynamic value;
  final List<Node> children = [];
  Node(this.kind, [this.value]);
  static Node tree(List events) {
    final root = Node('root'), stack = <Node>[];
    stack.add(root);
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
}

class Reply extends StatefulWidget {
  final String text;
  final bool streaming;
  const Reply(this.text, {this.streaming = false, super.key});
  @override
  State<Reply> createState() => _ReplyState();
}

class _ReplyState extends State<Reply> {
  Node? root;
  Timer? timer;
  bool loading = false, dirty = false;
  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(Reply old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.streaming != widget.streaming) {
      schedule();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void schedule() {
    if (loading) {
      dirty = true;
      return;
    }
    if (!widget.streaming) {
      timer?.cancel();
      timer = null;
    }
    timer ??= Timer(
      widget.streaming ? const Duration(milliseconds: 150) : Duration.zero,
      run,
    );
  }

  Future<void> run() async {
    timer = null;
    if (!mounted) return;
    final job = (widget.text, !widget.streaming);
    loading = true;
    try {
      final events = await compute(parseMessage, job);
      if (mounted) {
        setState(() => root = events.isEmpty ? null : Node.tree(events));
      }
    } catch (_) {
      if (mounted) setState(() => root = null);
    } finally {
      loading = false;
      if (mounted && dirty) {
        dirty = false;
        schedule();
      }
    }
  }

  TextSpan inline(Node n) {
    if (n.kind == 'text') return TextSpan(text: n.value);
    if (n.kind == 'code') {
      return TextSpan(
        text: n.value,
        style: TextStyle(
          fontFamily: 'monospace',
          color: context.accent,
          backgroundColor: context.mist,
          fontSize: 14,
        ),
      );
    }
    return TextSpan(
      style: switch (n.kind) {
        'strong' => const TextStyle(fontWeight: FontWeight.w800),
        'em' => const TextStyle(fontStyle: FontStyle.italic),
        'strike' => const TextStyle(decoration: TextDecoration.lineThrough),
        'link' => TextStyle(
          color: context.accent,
          decoration: TextDecoration.underline,
        ),
        _ => null,
      },
      children: [
        ...n.children.map(inline),
        if (n.kind == 'link' && n.value != '')
          TextSpan(text: ' (${n.value})', style: context.small),
      ],
    );
  }

  Widget body(List<Node> nodes) {
    final result = <Widget>[], spans = <InlineSpan>[];
    void flush() {
      if (spans.isEmpty) return;
      result.add(
        SelectableText.rich(
          TextSpan(children: [...spans]),
          style: const TextStyle(fontSize: 16, height: 1.56),
        ),
      );
      spans.clear();
    }

    for (final n in nodes) {
      if (['text', 'code', 'strong', 'em', 'strike', 'link'].contains(n.kind)) {
        spans.add(inline(n));
        continue;
      }
      flush();
      result.add(switch (n.kind) {
        'block' => code(n.value),
        'rule' => Divider(color: context.line),
        'quote' => Container(
          decoration: BoxDecoration(
            color: context.mist,
            border: Border(left: BorderSide(width: 3, color: context.accent)),
          ),
          padding: const EdgeInsets.all(12),
          child: body(n.children),
        ),
        'list' => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, item) in n.children.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.value == null ? '•  ' : '${n.value + i}. ',
                      style: TextStyle(
                        color: context.accent,
                        height: 1.55,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Expanded(child: body(item.children)),
                  ],
                ),
              ),
          ],
        ),
        'heading' => SelectableText.rich(
          inline(n),
          style: context.strong.copyWith(
            fontSize: switch (n.value) {
              1 => 23,
              2 => 20,
              _ => 17,
            },
            height: 1.42,
          ),
        ),
        'table' => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: context.line),
            children: [
              for (final row in n.children)
                TableRow(
                  decoration: BoxDecoration(
                    color: row.kind == 'head' ? context.mist : context.card,
                  ),
                  children: [
                    for (final cell in row.children)
                      Container(
                        constraints: const BoxConstraints(maxWidth: 225),
                        padding: const EdgeInsets.all(10),
                        child: Text.rich(
                          inline(cell),
                          style: TextStyle(
                            fontWeight: row.kind == 'head'
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        _ => body(n.children),
      });
    }
    flush();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, w) in result.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 9),
            child: w,
          ),
      ],
    );
  }

  Widget code(List data) {
    final String lang = data[1], source = data[2];
    final tokens = data[3] as List;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xff1b2733),
        borderRadius: BorderRadius.circular(15),
      ),
      padding: const EdgeInsets.fromLTRB(14, 0, 10, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  lang.isEmpty ? '代码' : lang,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
              IconButton(
                tooltip: '复制代码',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: source));
                  toast(context, '已复制代码');
                },
                icon: const Icon(Icons.copy, size: 17, color: Colors.white70),
              ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText.rich(
              TextSpan(
                text: tokens.isEmpty ? source : null,
                children: [
                  for (final pair in tokens)
                    TextSpan(
                      text: pair[1],
                      style: TextStyle(
                        color: Color(0xff000000 + (pair[0] as int)),
                      ),
                    ),
                ],
              ),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 14,
                height: 1.5,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => root == null
      ? SelectableText(
          widget.text,
          style: const TextStyle(fontSize: 16, height: 1.6),
        )
      : body(root!.children);
}
