import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../style.dart';
import 'document.dart';

part 'blocks.dart';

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
  final Widget child;
  const _QuoteArea({required this.onQuote, required this.child});

  @override
  State<_QuoteArea> createState() => _QuoteAreaState();
}

class _QuoteAreaState extends State<_QuoteArea> {
  String _selected = '';

  Widget _toolbar(BuildContext c, SelectableRegionState region) {
    final text = _selected;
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
        ...region.contextMenuButtonItems,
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
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: (content) => _selected = content?.plainText ?? '',
    contextMenuBuilder: _toolbar,
    child: widget.child,
  );
}

class MarkdownView extends StatefulWidget {
  final Node? root;
  final String fallback;
  final ValueChanged<String>? onQuote;
  final double lineHeight;
  final Map<Node, GlobalKey> headingKeys;

  const MarkdownView({
    required this.root,
    this.fallback = '',
    this.onQuote,
    this.headingKeys = const {},
    this.lineHeight = 1.56,
    super.key,
  });

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> {
  final _links = <Uri, TapGestureRecognizer>{};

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
  void didUpdateWidget(MarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.root != oldWidget.root) _clearLinks();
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

  Widget _body(List<Node> nodes) {
    final blocks = <Widget>[], spans = <InlineSpan>[];
    void flush() {
      if (spans.isEmpty) return;
      blocks.add(Text.rich(TextSpan(children: [...spans]), style: _style));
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
        'block' || 'table' => _Block(
          n,
          lineHeight: widget.lineHeight,
          onQuote: widget.onQuote,
        ),
        'rule' => Divider(color: context.line),
        'quote' => Container(
          decoration: BoxDecoration(
            color: context.mist,
            border: Border(left: BorderSide(width: 3, color: context.accent)),
          ),
          padding: const EdgeInsets.all(12),
          child: _body(n.children),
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
                      style: _style.copyWith(
                        color: context.accent,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Expanded(child: _body(item.children)),
                  ],
                ),
              ),
          ],
        ),
        'heading' => Semantics(
          key: widget.headingKeys[n],
          header: true,
          child: Text.rich(
            _inline(n),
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
    final root = widget.root;
    return _QuoteArea(
      onQuote: widget.onQuote,
      child: root == null
          ? Text(widget.fallback, style: _style)
          : root.kind == 'table'
          ? _table(root)
          : _body(root.children),
    );
  }
}
