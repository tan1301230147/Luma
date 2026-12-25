part of 'view.dart';

// The background matches the native parser's base16-ocean.dark tokens.
const _codeSurface = Color(0xff1b2733);

class _Block extends StatefulWidget {
  final Node node;
  final int index;
  final bool streaming;
  final bool windowed;
  final double lineHeight;
  final bool fullscreen, animate;
  final Duration? addedAt;
  final ValueChanged<String>? onQuote;
  const _Block(
    this.node, {
    this.index = -1,
    this.streaming = false,
    this.windowed = false,
    required this.lineHeight,
    this.fullscreen = false,
    this.animate = false,
    this.addedAt,
    this.onQuote,
  });

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  bool _wrap = false;
  bool _source = false;
  String? _diagramError;
  // Only complete, unhighlighted groups survive a streaming append. The
  // final group can still grow, even when it ends on a newline.
  final _sourceGroups = <_WindowGroup>[];
  int _sourceOffset = 0;
  double? _sourceHeight;

  void _resetGroups() {
    _sourceGroups.clear();
    _sourceOffset = 0;
  }

  @override
  void didUpdateWidget(_Block old) {
    super.didUpdateWidget(old);
    if (old.node != widget.node) {
      _source = false;
      _diagramError = null;
      if (_sourceGroups.isNotEmpty &&
          (widget.node.kind != 'block' ||
              (widget.node.value[3] as List).isNotEmpty ||
              !(widget.node.value[2] as String).startsWith(
                old.node.value[2] as String,
              ))) {
        _resetGroups();
      }
    }
  }

  Future<void> _preview() => openBlockPreview(
    context,
    language: widget.node.value[1],
    source: widget.node.value[2],
    index: widget.index,
  );

  Future<void> _expand() async {
    final node = widget.node;
    final spacing = widget.lineHeight;
    final allowQuote = widget.onQuote != null;
    final quote = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => _Block(
          node,
          lineHeight: spacing,
          fullscreen: true,
          onQuote: allowQuote ? (s) => Navigator.pop(ctx, s) : null,
        ),
      ),
    );
    if (mounted && quote != null) widget.onQuote?.call(quote);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.windowed && !widget.fullscreen) {
      // Keep toolbar state outside the viewport-dependent subtree.
      final estimate = widget.node.kind == 'block'
          ? 76.0 +
                21 *
                    (1 +
                        '\n'
                            .allMatches(widget.node.value[2] as String)
                            .take(24)
                            .length)
          : 48.0 + 48 * math.min(widget.node.children.length, 24);
      return _WindowGroup(estimate: estimate, builder: _card);
    }
    return _card(context);
  }

  Widget _card(BuildContext context) {
    final node = widget.node;
    final code = node.kind == 'block';
    final full = widget.fullscreen;
    final title = code ? '代码' : '表格';
    final language = code ? node.value[1] as String : '';
    final preview =
        !full &&
        !widget.streaming &&
        (language == 'mermaid' || language == 'html');
    final issue = preview && (node.value as List).last == false
        ? '代码块未闭合'
        : _diagramError;
    final mermaid = preview && issue == null && language == 'mermaid';
    final diagram = mermaid && !_source;
    final color = code && !diagram ? Colors.white : context.secondary;
    final copyTitle = preview ? '源码' : title;
    final actions = [
      if (preview && issue == null)
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: diagram ? context.accent : Colors.white,
            minimumSize: const Size(48, 48),
          ),
          onPressed: mermaid
              ? () => setState(() => _source = !_source)
              : _preview,
          child: Text(mermaid ? (diagram ? '源码' : '图表') : '预览'),
        ),
      if (code && !diagram)
        IconButton(
          tooltip: _wrap ? '取消自动换行' : '自动换行',
          isSelected: _wrap,
          style: IconButton.styleFrom(
            foregroundColor: color,
            backgroundColor: _wrap ? Colors.white24 : Colors.transparent,
          ),
          onPressed: () => setState(() => _wrap = !_wrap),
          icon: const Icon(Icons.wrap_text_rounded, size: 20),
        ),
      IconButton(
        tooltip: code ? '复制$copyTitle' : '复制为 TSV',
        onPressed: () => _copy(
          context,
          code ? node.value[2] as String : node.tsv,
          copyTitle,
        ),
        icon: Icon(Icons.copy_rounded, size: 18, color: color),
      ),
      if (!full)
        IconButton(
          tooltip: diagram ? '查看图表' : '全屏查看$title',
          onPressed: diagram ? _preview : _expand,
          icon: Icon(Icons.open_in_full_rounded, size: 18, color: color),
        ),
    ];
    final content = diagram
        ? InlineDiagram(
            key: ObjectKey(node),
            source: node.value[2],
            onError: (reason) => setState(() => _diagramError = reason),
          )
        : code
        ? _code(node.value as List, animate: widget.animate && !preview)
        : MarkdownView(
            root: node,
            streaming: widget.streaming,
            animate: widget.animate,
            lineHeight: widget.lineHeight,
            onQuote: widget.onQuote,
          );
    final label = Text(
      switch (language) {
        'mermaid' => 'Mermaid',
        'html' when preview => 'HTML 源码',
        '' => title,
        _ => language,
      },
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: color,
        fontSize: full ? 18 : 14,
        fontWeight: FontWeight.w600,
      ),
    );
    if (full) {
      return Scaffold(
        backgroundColor: code ? _codeSurface : null,
        appBar: AppBar(
          backgroundColor: code ? _codeSurface : null,
          foregroundColor: code ? Colors.white : null,
          title: label,
          actions: actions,
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SizedBox(width: double.infinity, child: content),
          ),
        ),
      );
    }
    return Material(
      color: code && !diagram ? _codeSurface : context.card,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: preview ? 200 : 100),
                    child: label,
                  ),
                  Wrap(children: actions),
                ],
              ),
            ),
          ),
          if (issue != null)
            SelectionContainer.disabled(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  '$issue，已显示源码',
                  style: context.small.copyWith(color: Colors.white),
                ),
              ),
            ),
          Padding(
            padding: code
                ? const EdgeInsets.fromLTRB(12, 0, 12, 16)
                : EdgeInsets.zero,
            child: content,
          ),
        ],
      ),
    );
  }

  Widget _code(List data, {required bool animate}) {
    final tokens = data[3] as List;
    final source = data[2] as String;
    const style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 14,
      height: 1.5,
      color: Colors.white,
    );
    final lines = '\n'.allMatches(source);
    final content = lines.take(80).length == 80
        ? _longCode(source, tokens, style)
        : _sourceText(source, tokens, style, animate && source.length < 3072);
    final body = _wrap
        ? content
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          );
    return widget.fullscreen
        ? _QuoteArea(
            onQuote: widget.onQuote,
            allText: () => source,
            child: body,
          )
        : body;
  }

  Widget _sourceText(
    String source,
    List tokens,
    TextStyle style,
    bool animate,
  ) {
    final span = TextSpan(
      text: tokens.isEmpty ? source : null,
      children: [
        for (final pair in tokens)
          TextSpan(
            text: pair[1],
            style: TextStyle(color: Color(0xff000000 + (pair[0] as int))),
          ),
      ],
    );
    return animate && !MediaQuery.disableAnimationsOf(context)
        ? StreamText(span, style: style, addedAt: widget.addedAt)
        : Text.rich(span, style: style);
  }

  Widget _longCode(String source, List tokens, TextStyle style) {
    final lineHeight = MediaQuery.textScalerOf(context).scale(14) * 1.5;
    if (_sourceHeight != lineHeight) {
      _resetGroups();
      _sourceHeight = lineHeight;
    }
    final groups = <Widget>[..._sourceGroups];
    var start = _sourceOffset, token = 0, tokenStart = 0;
    while (start < source.length) {
      final from = start;
      var count = 0;
      for (; count < 24 && start < source.length; count++) {
        final next = source.indexOf('\n', start);
        start = next < 0 ? source.length : next + 1;
      }
      // Retain the newline in the selectable span. Remove only the extra
      // trailing line of layout between consecutive groups.
      final end = start;
      if (tokens.isEmpty && end < source.length) {
        final group = _plainCodeGroup(
          source.substring(from, end),
          style,
          count,
          lineHeight,
        );
        _sourceGroups.add(group);
        _sourceOffset = end;
        groups.add(group);
        continue;
      }
      final firstToken = token, firstOffset = tokenStart;
      while (token < tokens.length && tokenStart < start) {
        final next = tokenStart + (tokens[token][1] as String).length;
        if (next > start) break;
        tokenStart = next;
        token++;
      }
      groups.add(
        _WindowGroup(
          estimate: count * lineHeight,
          builder: (_) {
            final parts = <List>[];
            var offset = firstOffset;
            for (var i = firstToken; i < tokens.length && offset < end; i++) {
              final piece = tokens[i][1] as String;
              final left = math.max(0, from - offset),
                  right = math.min(end - offset, piece.length);
              if (right > left) {
                parts.add([tokens[i][0], piece.substring(left, right)]);
              }
              offset += piece.length;
            }
            final text = _sourceText(
              source.substring(from, end),
              parts,
              style,
              false,
            );
            if (end == source.length) return text;
            return _TrimLastLine(height: lineHeight, child: text);
          },
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: groups,
    );
  }

  _WindowGroup _plainCodeGroup(
    String text,
    TextStyle style,
    int lines,
    double height,
  ) => _WindowGroup(
    estimate: lines * height,
    builder: (_) => _TrimLastLine(
      height: height,
      child: _sourceText(text, const [], style, false),
    ),
  );
}

class _TrimLastLine extends SingleChildRenderObjectWidget {
  final double height;
  const _TrimLastLine({required this.height, required super.child});
  @override
  _TrimBox createRenderObject(BuildContext context) => _TrimBox(height);
  @override
  void updateRenderObject(BuildContext context, _TrimBox renderObject) {
    if (renderObject.height != height) {
      renderObject.height = height;
      renderObject.markNeedsLayout();
    }
  }
}

class _TrimBox extends RenderProxyBox {
  double height;
  _TrimBox(this.height);
  @override
  void performLayout() {
    super.performLayout();
    size = constraints.constrain(
      Size(size.width, math.max(0, size.height - height)),
    );
  }
}

extension on _SectionState {
  _Block _block(Node node) {
    final block = _Block(
      node,
      index: node.kind == 'block' ? _nextBlock++ : -1,
      streaming: widget.streaming,
      windowed: widget.windowCards,
      animate: widget.animate,
      addedAt: widget.addedAt,
      lineHeight: widget.lineHeight,
      onQuote: widget.onQuote,
    );
    if (!widget.streaming) return block;
    final slot = _slot++;
    if (slot == _streamBlocks.length) {
      _streamBlocks.add(block);
      return block;
    }
    final old = _streamBlocks[slot];
    if (old.index == block.index &&
        old.windowed == block.windowed &&
        old.animate == block.animate &&
        old.lineHeight == block.lineHeight &&
        old.onQuote == block.onQuote &&
        old.node.sameAs(node)) {
      return old;
    }
    _streamBlocks[slot] = block;
    return block;
  }

  Widget _table(Node table) {
    final rows = table.children;
    final long = rows.length >= 64;
    final size = MediaQuery.textScalerOf(
      context,
    ).scale(DefaultTextStyle.of(context).style.fontSize ?? 14);
    // A common width per column keeps separately mounted rows aligned.
    // Sample the header and leading rows so an appended cell can't resize
    // every preceding row.
    final widths = <int, TableColumnWidth>{};
    if (long) {
      for (var i = 0; i < rows.first.children.length; i++) {
        final length = rows
            .take(8)
            .map((r) => r.children[i].plainText.length)
            .fold<int>(0, math.max);
        widths[i] = FixedColumnWidth((length * size + 28).clamp(88.0, 240.0));
      }
    }
    final cells = [
      for (final row in rows)
        [
          for (final cell in row.children)
            _nested(cell, headerCell: row.kind == 'head'),
        ],
    ];
    Widget slice(int start, int end) => Table(
      columnWidths: widths,
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder.all(color: context.line),
      children: [
        for (var i = start; i < end; i++)
          TableRow(
            decoration: BoxDecoration(
              color: rows[i].kind == 'head' ? context.mist : context.card,
            ),
            children: [
              for (final cell in cells[i])
                Container(
                  constraints: const BoxConstraints(maxWidth: 240),
                  padding: const EdgeInsets.all(12),
                  child: cell,
                ),
            ],
          ),
      ],
    );
    Widget window(int start) {
      final end = math.min(rows.length, start + 12);
      return _WindowGroup(
        estimate: (end - start) * (24 + size * widget.lineHeight),
        builder: (_) => slice(start, end),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: long
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (var i = 0; i < rows.length; i += 12) window(i)],
            )
          : slice(0, rows.length),
    );
  }
}
