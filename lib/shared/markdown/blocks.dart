part of 'view.dart';

// The background matches the native parser's base16-ocean.dark tokens.
const _codeSurface = Color(0xff1b2733);

class _Block extends StatefulWidget {
  final Node node;
  final double lineHeight;
  final bool fullscreen;
  final ValueChanged<String>? onQuote;
  const _Block(
    this.node, {
    required this.lineHeight,
    this.fullscreen = false,
    this.onQuote,
  });

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  bool _wrap = false;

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
    final node = widget.node;
    final code = node.kind == 'block';
    final full = widget.fullscreen;
    final title = code ? '代码' : '表格';
    final language = code ? node.value[1] as String : '';
    final color = code ? Colors.white : context.secondary;
    final actions = [
      if (code)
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
        tooltip: code ? '复制代码' : '复制为 TSV',
        onPressed: () =>
            _copy(context, code ? node.value[2] as String : node.tsv, title),
        icon: Icon(Icons.copy_rounded, size: 18, color: color),
      ),
      if (!full)
        IconButton(
          tooltip: '全屏查看$title',
          onPressed: _expand,
          icon: Icon(Icons.open_in_full_rounded, size: 18, color: color),
        ),
    ];
    final content = code
        ? _code(node.value as List)
        : MarkdownView(
            root: node,
            lineHeight: widget.lineHeight,
            onQuote: widget.onQuote,
          );
    final label = Text(
      language.isEmpty ? title : language,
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
      color: code ? _codeSurface : context.card,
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
                    constraints: const BoxConstraints(maxWidth: 100),
                    child: label,
                  ),
                  Wrap(children: actions),
                ],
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

  Widget _code(List data) {
    final tokens = data[3] as List;
    final content = Text.rich(
      TextSpan(
        text: tokens.isEmpty ? data[2] : null,
        children: [
          for (final pair in tokens)
            TextSpan(
              text: pair[1],
              style: TextStyle(color: Color(0xff000000 + (pair[0] as int))),
            ),
        ],
      ),
      style: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 14,
        height: 1.5,
        color: Colors.white,
      ),
    );
    final body = _wrap
        ? content
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          );
    return widget.fullscreen
        ? _QuoteArea(onQuote: widget.onQuote, child: body)
        : body;
  }
}

extension on _MarkdownViewState {
  Widget _table(Node table) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder.all(color: context.line),
      children: [
        for (final row in table.children)
          TableRow(
            decoration: BoxDecoration(
              color: row.kind == 'head' ? context.mist : context.card,
            ),
            children: [
              for (final cell in row.children)
                Container(
                  constraints: const BoxConstraints(maxWidth: 240),
                  padding: const EdgeInsets.all(12),
                  child: Text.rich(
                    _inline(cell),
                    style: TextStyle(
                      height: widget.lineHeight,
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
  );
}
