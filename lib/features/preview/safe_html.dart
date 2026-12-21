import 'dart:convert';

import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as ast;
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';

import '../../shared/markdown/view.dart' show openExternalLink, sourceLink;
import '../../style.dart';

part 'static_html_css.dart';

class SafeHtml extends StatefulWidget {
  final String source;
  const SafeHtml({required this.source, super.key});

  @override
  State<SafeHtml> createState() => _SafeHtmlState();
}

class _SafeHtmlState extends State<SafeHtml> {
  late _Page? _content = _staticContent(widget.source);

  @override
  void didUpdateWidget(SafeHtml oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _content = _staticContent(widget.source);
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    const fallback = Text('无法静态预览，请切换到源码查看');
    return SingleChildScrollView(
      key: ObjectKey(content?.links),
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: content == null
          ? fallback
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('静态预览 · 图片、脚本和表单已停用', style: context.small),
                const SizedBox(height: 12),
                SelectionArea(
                  contextMenuBuilder: (_, region) =>
                      AdaptiveTextSelectionToolbar.buttonItems(
                        anchors: region.contextMenuAnchors,
                        buttonItems: region.contextMenuButtonItems
                            .map(localizedTextAction)
                            .toList(),
                      ),
                  child: HtmlWidget(
                    content.markup,
                    factoryBuilder: _OfflineFactory.new,
                    textStyle: TextStyle(
                      fontSize: 16,
                      height: 1.5,
                      color: context.ink,
                    ),
                    onTapUrl: (token) async {
                      final uri = content.links[token];
                      if (uri != null) await openExternalLink(context, uri);
                      return true;
                    },
                    onErrorBuilder: (_, _, _) => fallback,
                  ),
                ),
              ],
            ),
    );
  }
}

// Also deny every image provider, including those used for CSS backgrounds.
class _OfflineFactory extends WidgetFactory {
  @override
  ImageProvider? imageProviderFromAsset(String url) => null;
  @override
  ImageProvider? imageProviderFromDataUri(String dataUri) => null;
  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;
  @override
  ImageProvider? imageProviderFromNetwork(String url) => null;
}

typedef _Page = ({String markup, Map<String, Uri> links});

const _tags = {
  'body',
  'main',
  'section',
  'article',
  'nav',
  'aside',
  'header',
  'footer',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'div',
  'p',
  'span',
  'br',
  'hr',
  'a',
  'b',
  'strong',
  'i',
  'em',
  'u',
  's',
  'del',
  'ins',
  'mark',
  'sub',
  'sup',
  'blockquote',
  'q',
  'cite',
  'abbr',
  'pre',
  'code',
  'kbd',
  'samp',
  'time',
  'ul',
  'ol',
  'li',
  'dl',
  'dt',
  'dd',
  'figure',
  'figcaption',
  'table',
  'caption',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'th',
  'td',
};

// Rebuild from known tags and escaped text. No supplied HTML, attributes,
// CSS rules or link destinations are handed directly to the renderer.
_Page? _staticContent(String source) {
  if (source.length > 128 * 1024) return null;
  try {
    final document = html.HtmlParser(source, parseMeta: false).parse();
    final body = document.body;
    if (body == null) return null;
    final styles = _StaticStyles();
    var nodes = 0;
    void collect(dom.Element element, int depth) {
      if (++nodes > 2048 || depth > 24) throw const FormatException();
      if (element.namespaceUri != body.namespaceUri) return;
      if (element.localName == 'style') {
        styles.addSheet(element.text);
        return;
      }
      if (element.localName != 'head' && !_tags.contains(element.localName)) {
        return;
      }
      for (final child in element.children) {
        collect(child, depth + 1);
      }
    }

    if (document.head case final head?) collect(head, 0);
    collect(body, 0);

    final links = <String, Uri>{};
    final buffer = StringBuffer();
    var hasText = false;
    void write(dom.Node node, {bool inTable = false}) {
      if (node is dom.Text) {
        if (node.data.trim().isNotEmpty) hasText = true;
        buffer.write(htmlEscape.convert(node.data));
        return;
      }
      if (node is! dom.Element ||
          node.namespaceUri != body.namespaceUri ||
          !_tags.contains(node.localName)) {
        return;
      }
      final tag = node.localName == 'body' ? 'div' : node.localName;
      if (tag == 'table' && inTable) throw const FormatException();
      buffer.write('<$tag');
      if (tag == 'a' && !node.attributes.containsKey('download')) {
        final uri = sourceLink(node.attributes['href'] ?? '');
        if (uri != null) {
          final token = '#${links.length}';
          links[token] = uri;
          buffer.write(' href="$token"');
        }
      }
      final style = styles.forElement(node);
      if (style.isNotEmpty) buffer.write(' style="$style"');
      buffer.write('>');
      if (tag == 'br' || tag == 'hr') return;
      for (final child in node.nodes) {
        write(child, inTable: inTable || tag == 'table');
      }
      buffer.write('</$tag>');
    }

    write(body);
    return hasText ? (markup: buffer.toString(), links: links) : null;
  } catch (_) {
    // Keep malformed or overly complex input on the source-only path.
    return null;
  }
}
