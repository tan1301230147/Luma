import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show
        ScrollDirection,
        BoxHitTestEntry,
        BoxHitTestResult,
        RenderParagraph,
        RenderProxyBox,
        RenderSliverList,
        SliverGeometry,
        SliverMultiBoxAdaptorParentData;
import 'package:material_ui/material_ui.dart';

import '../../domain/conversation/conversation.dart';
import '../../style.dart';

/// A user's drag takes priority over queued stream and Markdown layout updates.
class FollowChat extends StatefulWidget {
  final Widget Function(ScrollController controller)? buildList;
  final Thread? thread;
  final IndexedWidgetBuilder? itemBuilder;
  final ValueChanged<ReadingAnchor?>? onPosition;

  const FollowChat(this.buildList, {super.key})
    : thread = null,
      itemBuilder = null,
      onPosition = null;

  const FollowChat.turns({
    required Thread this.thread,
    required IndexedWidgetBuilder this.itemBuilder,
    required this.onPosition,
    super.key,
  }) : buildList = null;

  @override
  State<FollowChat> createState() => FollowChatState();
}

class FollowChatState extends State<FollowChat> {
  late final ScrollController scroll = _TurnScrollController(
    () => widget.thread != null && _following,
  );
  final _chapters = <BuildContext, VoidCallback>{};
  final _contents = ValueNotifier<VoidCallback?>(null);
  bool _chaptersQueued = false;

  void registerChapters(BuildContext owner, VoidCallback? open) {
    if (open == null) {
      _chapters.remove(owner);
    } else {
      _chapters[owner] = open;
    }
    _updateChapters();
  }

  void _updateChapters() {
    if (_chaptersQueued || (_chapters.isEmpty && _contents.value == null)) {
      return;
    }
    _chaptersQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chaptersQueued = false;
      if (!mounted) return;
      final view = context.findRenderObject() as RenderBox;
      if (!view.attached || !view.hasSize) return;
      double largest = 0;
      VoidCallback? visible;
      for (final e in _chapters.entries) {
        if (!e.key.mounted) continue;
        final box = e.key.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) continue;
        final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
        final overlap =
            math.min(view.size.height, top + box.size.height) -
            math.max(0.0, top);
        if (overlap > largest) {
          largest = overlap;
          visible = e.value;
        }
      }
      _contents.value = visible;
    });
  }

  final _showJump = ValueNotifier(false);
  final _items = <String, GlobalKey>{};
  bool _following = true, _dragging = false, _queued = false;
  bool _moving = false, _towardEnd = false, _rebounding = false;
  bool _saveAfterLayout = false;
  ReadingAnchor? _target;
  ({RenderParagraph paragraph, TextPosition caret, double top})? _readingLine;
  int _start = 0;
  int _turnCount = 0;
  Key _listKey = UniqueKey();
  String? _threadId;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreThread();
  }

  @override
  void didUpdateWidget(FollowChat oldWidget) {
    super.didUpdateWidget(oldWidget);
    _restoreThread();
  }

  void _restoreThread() {
    final thread = widget.thread;
    if (thread == null) return;
    final shrank = thread.turns.length < _turnCount;
    _turnCount = thread.turns.length;
    if (thread.id == _threadId && !shrank) return;
    _threadId = thread.id;
    _readingLine = null;
    _dragging = _towardEnd = _saveAfterLayout = false;
    final anchor = thread.anchor;
    final index = thread.turns.indexWhere((t) => t.id == anchor?.turnId);
    _target = index >= 0 ? anchor : null;
    _following = _target == null;
    _showJump.value = false;
    _centerOn(_following ? thread.turns.length : index);
    _schedule();
  }

  // Place a lazy sliver boundary at the requested turn. The last viewport
  // stays in the forward sliver so short final turns have no gap below them.
  void _centerOn(int index) {
    final length = widget.thread!.turns.length;
    final page = (MediaQuery.sizeOf(context).height / _minimumTurnHeight)
        .ceil();
    _start = math.max(0, math.min(index, length - page));
    _listKey = UniqueKey();
    _items.clear();
  }

  void jumpToTurn(String id, {double offset = 0}) {
    final index = widget.thread?.turns.indexWhere((t) => t.id == id) ?? -1;
    if (index < 0) return;
    _readingLine = null;
    _following = _dragging = _saveAfterLayout = false;
    _target = ReadingAnchor(turnId: id, offset: offset);
    setState(() => _centerOn(index));
    widget.onPosition?.call(_target);
    _schedule();
  }

  void resume() {
    _readingLine = null;
    final changed = !_following;
    final turns = widget.thread?.turns;
    // Keep a mounted reply (and its expanded sections) in place. Only a
    // distant, unmeasured tail needs a new lazy sliver boundary.
    final rebuild =
        changed &&
        turns != null &&
        turns.isNotEmpty &&
        _items[turns.last.id]?.currentContext == null;
    // A drag can still be active when another pointer taps the button. End
    // that activity before replacing its list, which would drop ScrollEnd.
    if (scroll.hasClients && scroll.position.hasContentDimensions) {
      _move(rebuild ? scroll.offset : scroll.position.maxScrollExtent);
    }
    _following = true;
    _dragging = _towardEnd = _saveAfterLayout = false;
    _target = null;
    _showJump.value = false;
    if (changed) {
      if (rebuild) setState(() => _centerOn(turns.length));
      widget.onPosition?.call(null);
    }
    _schedule();
  }

  void _schedule() {
    _updateChapters();
    if (_dragging || _queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted || _dragging || !scroll.hasClients) return;
      final p = scroll.position;
      if (!p.hasContentDimensions || p.isScrollingNotifier.value) return;
      final anchor = _target;
      if (_saveAfterLayout) {
        _saveAfterLayout = false;
        if (_following) {
          widget.onPosition?.call(null);
        } else {
          _remember();
        }
      }
      if (_following) {
        _move(p.maxScrollExtent);
      } else if (anchor != null) {
        _align(anchor);
      } else if (_readingLine != null) {
        _restoreLine();
      }
      _showJump.value = !_following && p.extentAfter > 1;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _move(double pixels) {
    final p = scroll.position;
    final dest = pixels.clamp(p.minScrollExtent, p.maxScrollExtent);
    if (!p.isScrollingNotifier.value && (p.pixels - dest).abs() < 0.5) return;
    _moving = true;
    try {
      scroll.jumpTo(dest);
    } finally {
      _moving = false;
    }
  }

  Iterable<({String id, double top, double height})> _layout() sync* {
    final parent = context.findRenderObject();
    for (final entry in _items.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: parent).dy;
      if (top.isFinite) {
        yield (id: entry.key, top: top, height: box.size.height);
      }
    }
  }

  void _align(ReadingAnchor anchor) {
    double furthest = 0;
    ({String id, double top, double height})? earliest;
    for (final item in _layout()) {
      if (earliest == null || item.top < earliest.top) earliest = item;
      if (item.id == anchor.turnId) {
        final offset = anchor.offset.isFinite ? anchor.offset : 0.0;
        _move(scroll.offset + item.top + offset.clamp(0, item.height - 1));
        return;
      }
      furthest = math.max(furthest, item.top + item.height);
    }
    // A shorter Markdown layout can leave only later turns mounted.
    // Move back to the first measured turn before locating the target.
    if (earliest != null &&
        earliest.top < -1 &&
        scroll.position.extentBefore > 1) {
      final firstId = earliest.id;
      final first = widget.thread!.turns.indexWhere(
        (turn) => turn.id == anchor.turnId || turn.id == firstId,
      );
      if (first >= 0 && widget.thread!.turns[first].id == anchor.turnId) {
        _move(scroll.offset + earliest.top);
        _schedule();
        return;
      }
    }
    // A large predecessor may have kept the target off-screen. Advance only
    // through measured turns, never estimate an offset from average heights.
    if (furthest > 0 && scroll.position.extentAfter > 1) {
      _move(scroll.offset + furthest);
      _schedule();
    }
  }

  // Tool updates above the reading line and changes to the column width
  // both move text even when the pixel offset within a turn is unchanged.
  // Capture one visible character after scrolling settles. Do not hit-test on
  // stream updates or keep a stale selection after switching conversations.
  void _rememberLine() {
    _readingLine = null;
    final view = context.findRenderObject() as RenderBox;
    final size = view.size;
    for (final fraction in const [.16, .08, .24, .36]) {
      final hits = BoxHitTestResult();
      view.hitTest(
        hits,
        position: Offset(size.width / 2, size.height * fraction),
      );
      for (final hit in hits.path) {
        final paragraph = hit.target;
        if (paragraph is! RenderParagraph || hit is! BoxHitTestEntry) continue;
        final caret = paragraph.getPositionForOffset(hit.localPosition);
        final point = paragraph.getOffsetForCaret(caret, Rect.zero);
        final top = paragraph.localToGlobal(point, ancestor: view).dy;
        if (!top.isFinite) continue;
        _readingLine = (paragraph: paragraph, caret: caret, top: top);
        return;
      }
    }
  }

  void _restoreLine() {
    final line = _readingLine!;
    final view = context.findRenderObject() as RenderBox;
    final text = line.paragraph;
    if (!text.attached) {
      _readingLine = null;
      return;
    }
    if (line.caret.offset >
        text.text.toPlainText(includeSemanticsLabels: false).length) {
      _readingLine = null;
      return;
    }
    final point = text.getOffsetForCaret(line.caret, Rect.zero);
    final top = text.localToGlobal(point, ancestor: view).dy;
    if (!top.isFinite || (top - line.top).abs() < .5) return;
    _readingLine = null;
    _move(scroll.offset + top - line.top);
    _saveAfterLayout = true;
    _schedule();
  }

  void _remember() {
    if (widget.onPosition == null) return;
    _rememberLine();
    for (final item in _layout()) {
      if (item.top <= 0.5 && item.top + item.height > 0.5) {
        final anchor = ReadingAnchor(
          turnId: item.id,
          offset: math.max(0, -item.top),
        );
        widget.onPosition!(anchor);
        return;
      }
    }
  }

  bool _movement(ScrollNotification n) {
    _updateChapters();
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || _moving) {
      return false;
    }
    if (n is ScrollStartNotification) {
      _readingLine = null;
      _dragging = n.dragDetails != null;
      _towardEnd = false;
      _saveAfterLayout = false;
      // Layout-induced overscroll starts a ballistic correction without a
      // gesture. Preserve the requested turn until the viewport settles.
      _rebounding = n.dragDetails == null && n.metrics.outOfRange;
      if (!_rebounding) _target = null;
    }
    if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null) {
        _dragging = true;
        _rebounding = false;
        _target = null;
      }
      final delta = n.scrollDelta ?? 0;
      // Ballistic rebounds and programmatic corrections have no new user intent.
      if (delta < 0) _towardEnd = false;
      if (delta > 0 &&
          (n.dragDetails != null ||
              scroll.position.userScrollDirection == ScrollDirection.reverse)) {
        _towardEnd = true;
      }
      // The next chunk can increase the extent before a rebound stops.
      if (delta < 0 && n.metrics.extentAfter > 0 && !_rebounding) {
        _following = false;
      }
      if (!_following) _showJump.value = n.metrics.extentAfter > 1;
    }
    if (n is ScrollEndNotification) {
      _rebounding = false;
      _dragging = false;
      // The last update can precede layout, especially on a quick flick.
      // Measure the visible turn after the new offset has been painted.
      _saveAfterLayout = !_following && _target == null;
      if (_towardEnd && n.metrics.extentAfter <= 1) _following = true;
      _schedule();
    }
    return false;
  }

  static const _minimumTurnHeight = 96.0;
  static const _center = ValueKey('current');
  Widget _turnList(Thread thread) {
    Widget turn(BuildContext context, int index) {
      final id = thread.turns[index].id;
      return _TurnLayout(
        key: _items.putIfAbsent(id, GlobalKey.new),
        reverse: index < _start,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minimumTurnHeight),
          child: widget.itemBuilder!(context, index),
        ),
      );
    }

    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _schedule();
        return false;
      },
      child: CustomScrollView(
        key: _listKey,
        controller: scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        center: _center,
        // Give the adjacent reply time to parse before it scrolls into view.
        scrollCacheExtent: const ScrollCacheExtent.viewport(1),
        slivers: [
          if (_start > 0)
            _TurnList(
              itemCount: _start,
              itemBuilder: (c, i) => turn(c, _start - 1 - i),
            ),
          _TurnList(
            key: _center,
            itemCount: thread.turns.length - _start,
            itemBuilder: (c, i) => turn(c, _start + i),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    scroll.dispose();
    _contents.dispose();
    _showJump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.metrics.axis == Axis.vertical) _schedule();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _movement,
          child: widget.buildList?.call(scroll) ?? _turnList(widget.thread!),
        ),
      ),
      // Keep the chapter control stable above both the jump button and
      // the two-line reply footer, including at larger system font sizes.
      Positioned(
        bottom: math.min(
          MediaQuery.sizeOf(context).height * .25,
          72.0 +
              math.max(0.0, MediaQuery.textScalerOf(context).scale(14) - 14) *
                  3,
        ),
        right: 14,
        child: ValueListenableBuilder<VoidCallback?>(
          valueListenable: _contents,
          builder: (ctx, open, _) => open == null
              ? const SizedBox.shrink()
              : Material(
                  elevation: 3,
                  color: ctx.card,
                  shape: CircleBorder(side: BorderSide(color: ctx.line)),
                  child: IconButton(
                    tooltip: '章节目录',
                    onPressed: open,
                    icon: Icon(Icons.toc_rounded, color: ctx.accent, size: 22),
                  ),
                ),
        ),
      ),
      Positioned(
        bottom: 4,
        right: 14,
        child: ValueListenableBuilder<bool>(
          valueListenable: _showJump,
          builder: (ctx, visible, _) => visible
              ? LumaGlass(
                  radius: 24,
                  child: IconButton(
                    tooltip: '回到最新消息',
                    onPressed: resume,
                    icon: Icon(
                      Icons.arrow_downward_rounded,
                      color: ctx.accent,
                      size: 21,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    ],
  );
}

class _TurnList extends SliverList {
  _TurnList({super.key, required super.itemCount, required super.itemBuilder})
    : super.builder();

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _TurnSliver(childManager: context as SliverMultiBoxAdaptorElement);
}

class _TurnSliver extends RenderSliverList {
  _TurnSliver({required super.childManager});

  @override
  void performLayout() {
    super.performLayout();
    final first = firstChild;
    if (first == null ||
        indexOf(first) != 0 ||
        geometry!.scrollOffsetCorrection != null) {
      return;
    }
    // A rebuilt, shorter first turn can leave a gap before index zero.
    // Close only that gap before the next drag reaches it. Waiting until the
    // list runs out of earlier items would reset the entire scroll offset.
    final data = first.parentData! as SliverMultiBoxAdaptorParentData;
    final gap = data.layoutOffset ?? 0;
    if (gap > .5) {
      data.layoutOffset = 0;
      geometry = SliverGeometry(scrollOffsetCorrection: -gap);
    }
  }
}

class _TurnLayout extends SingleChildRenderObjectWidget {
  const _TurnLayout({super.key, required this.reverse, required super.child});
  final bool reverse;

  @override
  _TurnBox createRenderObject(BuildContext context) =>
      _TurnBox(Scrollable.of(context).position, reverse, () {
        const SizeChangedLayoutNotification().dispatch(context);
      });

  @override
  void updateRenderObject(BuildContext context, _TurnBox renderObject) {
    renderObject.position = Scrollable.of(context).position;
    renderObject.reverse = reverse;
  }
}

class _TurnBox extends RenderProxyBox {
  _TurnBox(this.position, this.reverse, this.changed);
  ScrollPosition position;
  bool reverse;
  final VoidCallback changed;

  @override
  void performLayout() {
    final old = hasSize ? size : null;
    final before = position.pixels;
    super.performLayout();
    if (old == null || old == size) return;
    changed();
    if (!position.hasContentDimensions || old.height == size.height) return;
    // Find the previous sliver offset across Flutter's repaint and semantics
    // wrappers. A newly mounted item has no previous offset to preserve.
    RenderObject? item = this;
    while (item != null &&
        item.parentData is! SliverMultiBoxAdaptorParentData) {
      item = item.parent;
    }
    final start =
        (item?.parentData as SliverMultiBoxAdaptorParentData?)?.layoutOffset;
    if (start == null) return;
    // If an entire preceding turn was reparsed, use the net change, including
    // any corrections already applied by placeholders within that turn.
    final change = size.height - old.height;
    final nested = position.pixels - before;
    final correction = reverse
        ? (-start <= before ? -nested : -change)
        : (start + old.height <= before ? change - nested : 0.0);
    if (correction.abs() > .5) position.correctBy(correction);
  }
}

class _TurnScrollController extends ScrollController {
  final bool Function() startAtEnd;
  _TurnScrollController(this.startAtEnd) : super(keepScrollOffset: false);

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _TurnPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    startAtEnd: oldPosition == null && startAtEnd(),
  );
}

class _TurnPosition extends ScrollPositionWithSingleContext {
  _TurnPosition({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required bool startAtEnd,
  }) : _correctionsLeft = startAtEnd ? 4 : 0,
       super(keepScrollOffset: false);

  int _correctionsLeft;
  bool _relayout = false;

  @override
  void correctBy(double correction) {
    super.correctBy(correction);
    _relayout = true;
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    // Markdown placeholders may have changed the offset while laying out
    // this frame. Recompute the sliver positions before painting.
    if (_relayout) {
      _relayout = false;
      return false;
    }
    // Resolve lazy height estimates before painting offset zero. Bound the
    // retries below the viewport's layout limit. The usual post-frame check
    // handles any further changes, including delayed Markdown layout.
    if (!haveDimensions &&
        _correctionsLeft > 0 &&
        maxScrollExtent.isFinite &&
        (maxScrollExtent - pixels).abs() > 0.5) {
      _correctionsLeft--;
      correctPixels(maxScrollExtent);
      return false;
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}
