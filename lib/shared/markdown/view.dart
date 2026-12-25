import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/preview/diagram.dart';
import '../../features/preview/preview.dart';
import '../../style.dart';
import 'document.dart';
import 'stream_text.dart';

part 'blocks.dart';
part 'paragraph.dart';
part 'window.dart';

/// Keep unknown schemes, credentials and malformed authorities as plain text.
Uri? sourceLink(String href) {
  if (href.contains(RegExp(r'[\s\\\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'))) {
    return null;
  }
  final uri = Uri.tryParse(href);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.host.contains('%') ||
      uri.port > 65535) {
    return null;
  }
  return uri;
}

Future<void> openExternalLink(BuildContext context, Uri uri) async {
  if (sourceLink(uri.toString()) == null) return;
  if (!await confirm(context, '打开外部链接？', uri.toString(), '在浏览器中打开') ||
      !context.mounted) {
    return;
  }
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // A browser may be unavailable on this platform.
  }
  if (context.mounted) toast(context, '无法打开链接');
}

Future<void> _copy(BuildContext context, String value, String name) async {
  try {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) toast(context, '已复制$name');
  } on PlatformException {
    if (context.mounted) toast(context, '复制失败');
  }
}

class _QuoteArea extends StatefulWidget {
  final ValueChanged<String>? onQuote;
  final String Function() allText;
  final Widget child;
  const _QuoteArea({
    required this.onQuote,
    required this.child,
    required this.allText,
  });

  @override
  State<_QuoteArea> createState() => _QuoteAreaState();
}

class _QuoteAreaState extends State<_QuoteArea> {
  String _selected = '';
  final _hold = ValueNotifier(_SelectionMode.none);
  final _area = GlobalKey<SelectionAreaState>();
  String get _text =>
      _hold.value == _SelectionMode.all ? widget.allText() : _selected;

  void _selectAll(SelectionChangedCause cause) {
    _area.currentState?.selectableRegion.clearSelection();
    _hold.value = _SelectionMode.all;
    // Wait for off-screen content to register with SelectableRegion.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hold.value == _SelectionMode.all) {
          _area.currentState?.selectableRegion.selectAll(cause);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  Widget _toolbar(BuildContext c, SelectableRegionState region) {
    final text = _text;
    void finish() {
      region.hideToolbar();
      region.clearSelection();
    }

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: [
        if (text.isNotEmpty && widget.onQuote != null)
          ContextMenuButtonItem(
            label: '引用',
            onPressed: () {
              finish();
              widget.onQuote!(text);
            },
          ),
        for (final item in region.contextMenuButtonItems)
          if (item.kind == ContextMenuButtonKind.selectAll)
            localizedTextAction(
              item.copyWith(
                onPressed: () {
                  region.hideToolbar();
                  _selectAll(SelectionChangedCause.toolbar);
                },
              ),
            )
          else if (item.kind == ContextMenuButtonKind.copy &&
              _hold.value == _SelectionMode.all)
            localizedTextAction(
              item.copyWith(
                onPressed: () {
                  finish();
                  Clipboard.setData(ClipboardData(text: text));
                },
              ),
            )
          else
            localizedTextAction(item),
        if (text.isNotEmpty)
          ContextMenuButtonItem(
            label: '复制为引用',
            onPressed: () {
              finish();
              _copy(
                context,
                text.split('\n').map((s) => '> $s').join('\n'),
                '引用',
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
        onInvoke: (intent) {
          _selectAll(SelectionChangedCause.keyboard);
          return null;
        },
      ),
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (intent) {
          if (_text.isNotEmpty) Clipboard.setData(ClipboardData(text: _text));
          return null;
        },
      ),
    },
    child: SelectionArea(
      key: _area,
      onSelectionChanged: (content) {
        _selected = content?.plainText ?? '';
        if (_selected.isEmpty) {
          _hold.value = _SelectionMode.none;
        } else if (_hold.value != _SelectionMode.all) {
          _hold.value = _SelectionMode.range;
        }
      },
      contextMenuBuilder: _toolbar,
      child: _SelectionHold(notifier: _hold, child: widget.child),
    ),
  );
}

class MarkdownView extends StatefulWidget {
  final Node? root;
  final String fallback;
  final bool animate;
  final bool streaming;
  final ValueChanged<String>? onQuote;
  final double lineHeight;
  final Map<Node, GlobalKey> headingKeys;

  const MarkdownView({
    required this.root,
    this.fallback = '',
    this.animate = false,
    this.streaming = false,
    this.onQuote,
    this.headingKeys = const {},
    this.lineHeight = 1.56,
    super.key,
  });

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> {
  final _sections = <_Section>[];

  // Chunk contiguous blocks without splitting a list, quote or table.
  // Headings stay mounted for immediate jumps and reading position recovery.
  Widget _document(Node root) {
    final nodes = root.children;
    final manyCards =
        root.codeCount >= 10 ||
        nodes.where((n) => n.kind == 'table').take(10).length == 10;
    final long = nodes.length >= 120 || manyCards;
    final children = <Widget>[];
    bool eligible(Node n) =>
        n.headings.isEmpty && n.codeCount == 0 && n.kind != 'table';
    int firstCode = 0;
    for (var start = 0; start < nodes.length;) {
      var end = start + 1;
      final lazy = eligible(nodes[start]);
      if (lazy) {
        while (end < nodes.length && end - start < 12 && eligible(nodes[end])) {
          end++;
        }
      }
      final group = nodes.sublist(start, end);
      final pieces = <Widget>[];
      for (var pos = start; pos < end; pos++) {
        final node = nodes[pos];
        final previous = pos < _sections.length ? _sections[pos] : null;
        final section =
            previous != null &&
                previous.windowCards == manyCards &&
                previous.matches(widget, node, firstCode)
            ? previous
            : _Section(
                [node],
                firstCode,
                widget.streaming,
                widget.animate,
                widget.lineHeight,
                widget.onQuote,
                {
                  for (final h in node.headings)
                    if (widget.headingKeys[h] != null)
                      h: widget.headingKeys[h]!,
                },
                windowCards: manyCards,
                addedAt: widget.animate && previous == null && !long
                    ? WidgetsBinding.instance.currentFrameTimeStamp
                    : null,
              );
        if (pos == _sections.length) {
          _sections.add(section);
        } else {
          _sections[pos] = section;
        }
        firstCode += node.codeCount;
        pieces.add(section);
      }
      Widget buildGroup(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: pieces,
      );
      final top = start == 0 ? 0.0 : 12.0;
      children.add(
        Padding(
          padding: EdgeInsets.only(top: top),
          child: lazy
              ? _WindowGroup(
                  enabled: long,
                  estimate:
                      group.length *
                          (MediaQuery.textScalerOf(context).scale(16) *
                                  widget.lineHeight +
                              12) -
                      12,
                  builder: buildGroup,
                )
              : pieces.first,
        ),
      );
      start = end;
    }
    _sections.length = nodes.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  @override
  Widget build(BuildContext context) {
    final root = widget.root;
    if (root == null || root.kind == 'table') _sections.clear();
    return _QuoteArea(
      onQuote: widget.onQuote,
      allText: () => widget.root?.plainText ?? widget.fallback,
      child: root == null || root.kind == 'table'
          ? _Section(
              [?root],
              0,
              widget.streaming,
              widget.animate,
              widget.lineHeight,
              widget.onQuote,
              const {},
              fallback: widget.fallback,
              table: root != null,
            )
          : _document(root),
    );
  }
}

// Each section owns its recognizers, so reusing another section never
// leaves a link pointing at a disposed recognizer.
class _Section extends StatefulWidget {
  final List<Node> nodes;
  final int firstCode;
  final bool streaming, animate, table;
  final bool windowCards;
  // Cached groups may be mounted again much later. Never replay an old
  // entrance animation after a viewport or Markdown structure change.
  final Duration? addedAt;
  final bool? headerCell;
  final double lineHeight;
  final ValueChanged<String>? onQuote;
  final Map<Node, GlobalKey> headingKeys;
  final String fallback;
  const _Section(
    this.nodes,
    this.firstCode,
    this.streaming,
    this.animate,
    this.lineHeight,
    this.onQuote,
    this.headingKeys, {
    this.fallback = '',
    this.table = false,
    this.windowCards = false,
    this.addedAt,
    this.headerCell,
  });

  bool matches(MarkdownView view, Node next, int index) =>
      view.lineHeight == lineHeight &&
      (!animate || view.animate) &&
      _matches(next, index, view.streaming, view.onQuote, view.headingKeys);

  bool _matches(
    Node next,
    int index,
    bool live,
    ValueChanged<String>? quote,
    Map<Node, GlobalKey> keys,
  ) {
    if ((next.codeCount != 0 || next.hasTable) &&
        (index != firstCode || quote != onQuote || live != streaming)) {
      return false;
    }
    if (!nodes.single.sameAs(next)) return false;
    for (final (i, h) in next.headings.indexed) {
      if (headingKeys[nodes.single.headings[i]] != keys[h]) return false;
    }
    return true;
  }

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  final _links = <Uri, TapGestureRecognizer>{};
  int _nextBlock = 0;
  final _streamBlocks = <_Block>[];
  int _slot = 0;
  final _parts = <_Section>[];
  int _part = 0;

  // A list, quote or table can remain the mutable tail for many updates.
  // Give each item/cell its own link lifetime and reuse the settled prefix.
  _Section _nested(Node next, {bool? headerCell}) {
    final id = _part++;
    final old = id < _parts.length ? _parts[id] : null;
    final code = _nextBlock;
    _nextBlock += next.codeCount;
    if (old != null &&
        old.headerCell == headerCell &&
        (!old.animate || widget.animate) &&
        old.lineHeight == widget.lineHeight &&
        old.windowCards == widget.windowCards &&
        old._matches(
          next,
          code,
          widget.streaming,
          widget.onQuote,
          widget.headingKeys,
        )) {
      return old;
    }
    final child = _Section(
      [next],
      code,
      widget.streaming,
      widget.animate,
      widget.lineHeight,
      widget.onQuote,
      {
        for (final h in next.headings)
          if (widget.headingKeys[h] != null) h: widget.headingKeys[h]!,
      },
      headerCell: headerCell,
      windowCards: widget.windowCards,
      addedAt: old != null || !widget.animate
          ? null
          : _previousCount > 0
          ? WidgetsBinding.instance.currentFrameTimeStamp
          : widget.addedAt,
    );
    if (old == null) {
      _parts.add(child);
    } else {
      _parts[id] = child;
    }
    return child;
  }

  int _previousCount = 0;

  @override
  void dispose() {
    _clearLinks();
    super.dispose();
  }

  void _clearLinks() {
    for (final link in _links.values) {
      link.dispose();
    }
    _links.clear();
  }

  @override
  void didUpdateWidget(_Section oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nodes != oldWidget.nodes) _clearLinks();
  }

  Widget _formula(Node n) {
    final display = n.kind == 'displayMath';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Math.tex(
        n.value as String,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        textStyle: TextStyle(fontSize: display ? 19 : 16, color: context.ink),
        onErrorFallback: (_) => Text(n.value as String),
      ),
    );
  }

  InlineSpan _inline(Node n, [TapGestureRecognizer? link]) {
    if (n.kind == 'text' || n.kind == 'code') {
      return TextSpan(
        text: n.value as String,
        recognizer: link,
        style: n.kind == 'text'
            ? null
            : TextStyle(
                fontFamily: 'monospace',
                color: context.accent,
                backgroundColor: context.mist,
                fontSize: 14,
              ),
      );
    }
    if (n.kind == 'math' || n.kind == 'displayMath') {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: _formula(n),
      );
    }
    final href = n.kind == 'link' ? n.value as String : '';
    final uri = href.isEmpty ? null : sourceLink(href);
    final action = uri == null
        ? link
        : _links.putIfAbsent(
            uri,
            () =>
                TapGestureRecognizer()
                  ..onTap = () => openExternalLink(context, uri),
          );
    return TextSpan(
      style: switch (n.kind) {
        'strong' => const TextStyle(fontWeight: FontWeight.w800),
        'em' => const TextStyle(fontStyle: FontStyle.italic),
        'strike' => const TextStyle(decoration: TextDecoration.lineThrough),
        'link' when uri != null => TextStyle(
          color: context.accent,
          decoration: TextDecoration.underline,
        ),
        _ => null,
      },
      children: [
        for (final child in n.children) _inline(child, action),
        if (href.isNotEmpty && (uri == null || n.children.isEmpty))
          TextSpan(
            text: n.children.isEmpty ? href : ' ($href)',
            recognizer: action,
          ),
      ],
    );
  }

  TextStyle get _style => TextStyle(fontSize: 16, height: widget.lineHeight);

  Widget _text(TextSpan span, {required TextStyle style}) =>
      widget.animate && !MediaQuery.disableAnimationsOf(context)
      ? StreamText(span, style: style, addedAt: widget.addedAt)
      : Text.rich(span, style: style);

  Widget _containerChildren(Node node) {
    final list = node.kind == 'list';
    final items = node.children;
    final children = [for (final item in items) _nested(item)];
    Widget slice(int start, int end) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: list ? 0 : 12,
        children: [
          for (var i = start; i < end; i++)
            if (!list)
              children[i]
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.value == null ? '•  ' : '${node.value + i}. ',
                      style: _style.copyWith(
                        color: context.accent,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Expanded(child: children[i]),
                  ],
                ),
              ),
        ],
      );
    }

    if (items.length < 96 ||
        node.codeCount != 0 ||
        node.hasTable ||
        node.headings.isNotEmpty) {
      return slice(0, items.length);
    }
    final height =
        MediaQuery.textScalerOf(context).scale(16) * widget.lineHeight;
    Widget group(int start) {
      final end = math.min(items.length, start + 12);
      return _WindowGroup(
        estimate: (end - start) * (height + (list ? 5 : 12)) - (list ? 0 : 12),
        builder: (_) => slice(start, end),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: list ? 0 : 12,
      children: [for (var i = 0; i < items.length; i += 12) group(i)],
    );
  }

  Widget _body(List<Node> nodes) {
    if (nodes.length == 1 && nodes.single.kind == 'text') {
      final text = nodes.single.value as String;
      if (text.length >= 4096) return _LongParagraph(text, _style);
    }
    final blocks = <Widget>[], spans = <InlineSpan>[];
    void flush() {
      if (spans.isEmpty) return;
      blocks.add(_text(TextSpan(children: [...spans]), style: _style));
      spans.clear();
    }

    for (final n in nodes) {
      if (const {
        'text',
        'code',
        'math',
        'strong',
        'em',
        'strike',
        'link',
      }.contains(n.kind)) {
        spans.add(_inline(n));
        continue;
      }
      flush();
      blocks.add(switch (n.kind) {
        'displayMath' => Center(child: _formula(n)),
        'block' || 'table' => _block(n),
        'rule' => Divider(color: context.line),
        'quote' => Container(
          decoration: BoxDecoration(
            color: context.mist,
            border: Border(left: BorderSide(width: 3, color: context.accent)),
          ),
          padding: const EdgeInsets.all(12),
          child: _containerChildren(n),
        ),
        'list' => _containerChildren(n),
        'heading' => Semantics(
          key: widget.headingKeys[n],
          header: true,
          child: _text(
            _inline(n) as TextSpan,
            style: context.strong.copyWith(
              fontSize: switch (n.value) {
                1 => 23,
                2 => 20,
                _ => 17,
              },
              height: 1.42,
            ),
          ),
        ),
        _ => _body(n.children),
      });
    }
    flush();
    if (blocks.length == 1) return blocks.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, block) in blocks.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
            child: block,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    _nextBlock = widget.firstCode;
    _slot = 0;
    _part = 0;
    _previousCount = _parts.length;
    final area = widget.nodes.isEmpty
        ? widget.animate
              ? _text(TextSpan(text: widget.fallback), style: _style)
              : Text(widget.fallback, style: _style)
        : widget.table
        ? _table(widget.nodes.single)
        : widget.headerCell != null
        ? _text(
            _inline(widget.nodes.single) as TextSpan,
            style: TextStyle(
              height: widget.lineHeight,
              fontWeight: widget.headerCell!
                  ? FontWeight.bold
                  : FontWeight.normal,
            ),
          )
        : _body(widget.nodes);
    _streamBlocks.length = _slot;
    _parts.length = _part;
    return area;
  }
}
