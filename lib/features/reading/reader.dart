import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/markdown/document.dart';
import '../../shared/markdown/view.dart';
import '../../style.dart';
import 'follow_chat.dart';

Future<String> plainReply(String markdown) async {
  final cached = _parsed[markdown.hashCode]?.target;
  if (cached != null && cached.text == markdown) {
    return cached.root?.plainText ?? markdown;
  }
  try {
    final events = await compute(parseMessage, (markdown, false));
    return events.isEmpty ? markdown : Node.tree(events).plainText;
  } catch (_) {
    return markdown;
  }
}

Future<void> openReader(
  BuildContext context,
  String text, {
  double? lineHeight,
  ValueChanged<String>? onQuote,
  ValueChanged<double>? onLineHeight,
}) async {
  final quote = await Navigator.push<String>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (ctx) => Reply(
        text,
        fullscreen: true,
        lineHeight: lineHeight,
        onLineHeight: onLineHeight,
        onQuote: onQuote == null ? null : (s) => Navigator.pop(ctx, s),
      ),
    ),
  );
  if (context.mounted && quote != null) onQuote?.call(quote);
}

/// A mounted reply retains the parsed tree across theme and chat updates.
/// The bounded weak cache also shares rich results with the full-screen reader.
final _parsed = <int, WeakReference<_Document>>{};

class _Document {
  final String text;
  final Node? root;
  final bool rich;
  _Document(this.text, this.root, this.rich);
}

class Reply extends StatefulWidget {
  final String text;
  final bool streaming, fullscreen;
  final double? lineHeight;
  final ValueChanged<double>? onLineHeight;
  final ValueChanged<String>? onQuote;

  const Reply(
    this.text, {
    this.streaming = false,
    this.fullscreen = false,
    this.lineHeight,
    this.onQuote,
    this.onLineHeight,
    super.key,
  });

  @override
  State<Reply> createState() => _ReplyState();
}

class _ReplyState extends State<Reply> {
  MarkdownStreamParser _parser = MarkdownStreamParser();
  int _lastParseMs = 0;
  _Document? _document;
  MarkdownView? _visibleBody;
  Timer? _timer;
  bool _busy = false;
  late bool _animate;
  final _anchors = <GlobalKey>[];
  final _scroll = ScrollController();
  List<Node> _headings = const [];
  double? _height;

  FollowChatState? _chat;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _chat = widget.fullscreen
        ? null
        : context.findAncestorStateOfType<FollowChatState>();
    _register();
  }

  void _register() =>
      _chat?.registerChapters(context, _headings.isEmpty ? null : _contents);
  @override
  void deactivate() {
    _chat?.registerChapters(context, null);
    _chat = null;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    if (!widget.fullscreen) {
      _chat = context.findAncestorStateOfType<FollowChatState>();
    }
    _register();
  }

  void _use(_Document? document) {
    _document = document;
    _visibleBody = null;
    _headings = document?.root?.headings ?? const [];
    while (_anchors.length < _headings.length) {
      _anchors.add(GlobalKey());
    }
    _anchors.length = _headings.length;
    _register();
  }

  @override
  void initState() {
    super.initState();
    _animate = widget.streaming;
    _schedule();
  }

  @override
  void didUpdateWidget(Reply old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text && old.streaming == widget.streaming) return;
    if (!widget.text.startsWith(old.text)) {
      _animate = widget.streaming;
      _use(null);
    }
    if (widget.streaming && !old.streaming) _animate = true;
    _schedule();
  }

  @override
  void dispose() {
    _parser.dispose();
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _schedule() {
    if (!widget.streaming) {
      _timer?.cancel();
      _timer = null;
      final cached = _parsed[widget.text.hashCode]?.target;
      if (cached != null && cached.text == widget.text) {
        _parser.dispose();
        _parser = MarkdownStreamParser();
        _use(cached);
        return;
      }
    }
    if (_busy || widget.text.isEmpty) return;
    // Do not postpone a timer already running. Coalesce more aggressively
    // while the viewport is moving or the previous parse was expensive.
    if (_timer != null) return;
    final length = widget.text.length;
    final scrolling =
        widget.streaming &&
        _document != null &&
        Scrollable.maybeOf(
              context,
              axis: Axis.vertical,
            )?.position.isScrollingNotifier.value ==
            true;
    final delay = !widget.streaming || _document == null
        ? 0
        : scrolling
        ? 175
        : length >= 32000 || _lastParseMs > 60
        ? 140
        : length >= 8000 || _lastParseMs > 30
        ? 105
        : 85;
    _timer = Timer(Duration(milliseconds: delay), _run);
  }

  Future<void> _run() async {
    _timer = null;
    final job = (widget.text, !widget.streaming);
    _busy = true;
    final watch = Stopwatch()..start();
    Node? parsed;
    try {
      parsed = await _parser.parse(job.$1, rich: job.$2);
    } catch (_) {
      // The original Markdown remains selectable if the native parser fails.
    }
    _busy = false;
    _lastParseMs = watch.elapsedMilliseconds;
    if (!mounted) return;
    final changed = job != (widget.text, !widget.streaming);
    if (!changed || (widget.streaming && widget.text.startsWith(job.$1))) {
      final doc = _Document(job.$1, parsed, job.$2);
      if (job.$2 && parsed != null) {
        if (_parsed.length >= 16) _parsed.remove(_parsed.keys.first);
        _parsed[job.$1.hashCode] = WeakReference(doc);
      }
      final added = job.$1.length - (_document?.text.length ?? 0);
      setState(() {
        if (_animate &&
            (added > 1024 ||
                job.$1.length >= 8000 ||
                (parsed?.children.length ?? 0) >= 96)) {
          _animate = false;
        }
        _use(doc);
      });
    }
    if (changed) _schedule();
  }

  Future<void> _contents() async {
    final headings = _headings;
    final selected = await panel<int>(
      context,
      ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        shrinkWrap: true,
        itemCount: headings.length + 1,
        itemBuilder: (c, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text('章节目录', style: c.strong.copyWith(fontSize: 18)),
            );
          }
          final h = headings[i - 1];
          return ListTile(
            contentPadding: EdgeInsetsDirectional.only(
              start: 16 + ((h.value as int) - 1) * 12.0,
              end: 12,
            ),
            leading: Text('$i', style: c.small),
            minLeadingWidth: 16,
            title: Text(
              h.plainText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: h.value == 1 ? c.strong : null,
            ),
            onTap: () => Navigator.pop(c, i - 1),
          );
        },
      ),
    );
    if (!mounted || selected == null || selected >= _headings.length) return;
    final target = _anchors[selected].currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(target, alignment: .03);
    }
  }

  double get _lineHeight =>
      (_height ?? widget.lineHeight ?? (widget.fullscreen ? 1.7 : 1.56)).clamp(
        1.25,
        2.2,
      );

  Future<void> _spacing() async {
    final choice = await pickOne(context, '行距', const [
      '1.35',
      '1.56',
      '1.70',
      '1.85',
      '2.00',
    ], _lineHeight.toStringAsFixed(2));
    if (!mounted || choice == null) return;
    final next = double.parse(choice);
    final (previous, following, progress) = _chapterProgress();
    setState(() => _height = next);
    widget.onLineHeight?.call(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _scroll.position.isScrollingNotifier.value) {
        return;
      }
      final start = _offset(previous) ?? 0;
      final end = _offset(following) ?? _scroll.position.maxScrollExtent;
      _scroll.jumpTo(
        (start + (end - start) * progress).clamp(
          0,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
  }

  double? _offset(GlobalKey? key) {
    final box = key?.currentContext?.findRenderObject();
    if (box == null || !box.attached) return null;
    return RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
  }

  // Reflow the current chapter without losing the reader's progress within it.
  (GlobalKey?, GlobalKey?, double) _chapterProgress() {
    GlobalKey? previous, following;
    final position = _scroll.offset;
    for (final key in _anchors) {
      final top = _offset(key);
      if (top == null) continue;
      if (top > position + 24) {
        following = key;
        break;
      }
      previous = key;
    }
    final start = _offset(previous) ?? 0;
    final end = _offset(following) ?? _scroll.position.maxScrollExtent;
    final progress = end > start ? (position - start) / (end - start) : 0.0;
    return (previous, following, progress);
  }

  MarkdownView _body() {
    // Stream notifications can arrive faster than the parser. Until _use
    // installs a new document, the visible blocks have not changed.
    final streaming =
        widget.streaming ||
        _document?.rich != true ||
        _document?.text != widget.text;
    final previous = _visibleBody;
    if (previous != null &&
        previous.streaming == streaming &&
        previous.animate == _animate &&
        previous.lineHeight == _lineHeight &&
        previous.onQuote == widget.onQuote) {
      return previous;
    }
    final body = MarkdownView(
      root: _document?.root,
      animate: _animate,
      streaming: streaming,
      fallback: _document?.text ?? (_animate ? '' : widget.text),
      onQuote: widget.onQuote,
      lineHeight: _lineHeight,
      headingKeys: {for (final (i, h) in _headings.indexed) h: _anchors[i]},
    );
    // Before the first parse, fallback can depend directly on widget.text.
    if (_document != null) _visibleBody = body;
    return body;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.streaming && widget.text.isEmpty) return const SizedBox.shrink();
    final body = _body();
    if (!widget.fullscreen) {
      if (_chat != null) return body;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_headings.isNotEmpty)
            TextButton.icon(
              onPressed: _contents,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.toc_rounded),
              label: Text('目录 · ${_headings.length}'),
            ),
          body,
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('沉浸阅读', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (_headings.isNotEmpty)
            IconButton(
              tooltip: '章节目录',
              onPressed: _contents,
              icon: const Icon(Icons.toc_rounded),
            ),
          IconButton(
            tooltip: '行距',
            onPressed: _spacing,
            icon: const Icon(Icons.format_line_spacing_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 56),
              child: SizedBox(width: double.infinity, child: body),
            ),
          ),
        ),
      ),
    );
  }
}
