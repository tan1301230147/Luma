import 'dart:math' as math;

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
  final scroll = ScrollController(keepScrollOffset: false);
  final _showJump = ValueNotifier(false);
  final _items = <String, GlobalKey>{};
  bool _following = true, _dragging = false, _queued = false;
  bool _moving = false, _towardEnd = false;
  bool _saveAfterLayout = false;
  ReadingAnchor? _target;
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
    _following = _dragging = _saveAfterLayout = false;
    _target = ReadingAnchor(turnId: id, offset: offset);
    setState(() => _centerOn(index));
    widget.onPosition?.call(_target);
    _schedule();
  }

  void resume() {
    final changed = !_following;
    _following = true;
    _saveAfterLayout = false;
    _target = null;
    _showJump.value = false;
    if (changed) {
      final thread = widget.thread;
      if (thread != null) setState(() => _centerOn(thread.turns.length));
      widget.onPosition?.call(null);
    }
    _schedule();
  }

  void _schedule() {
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
      }
      _showJump.value = !_following && p.extentAfter > 1;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _move(double pixels) {
    final p = scroll.position;
    final dest = pixels.clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((p.pixels - dest).abs() < 0.5) return;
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
    for (final item in _layout()) {
      if (item.id == anchor.turnId) {
        final offset = anchor.offset.isFinite ? anchor.offset : 0.0;
        _move(scroll.offset + item.top + offset.clamp(0, item.height - 1));
        return;
      }
      furthest = math.max(furthest, item.top + item.height);
    }
    // A large predecessor may have kept the target off-screen. Advance only
    // through measured turns, never estimate an offset from average heights.
    if (furthest > 0 && scroll.position.extentAfter > 1) {
      _move(scroll.offset + furthest);
      _schedule();
    }
  }

  void _remember() {
    if (widget.onPosition == null) return;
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
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || _moving) {
      return false;
    }
    if (n is ScrollStartNotification) {
      _dragging = n.dragDetails != null;
      _towardEnd = false;
      _saveAfterLayout = false;
      _target = null;
    }
    if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null) _dragging = true;
      final delta = n.scrollDelta ?? 0;
      if (delta != 0) _towardEnd = delta > 0;
      if (delta < 0 && n.metrics.extentAfter > 1) _following = false;
      if (!_following) _showJump.value = n.metrics.extentAfter > 1;
    }
    if (n is ScrollEndNotification) {
      _dragging = false;
      // The last update can precede layout, especially on a quick flick.
      // Measure the visible turn after the new offset has been painted.
      _saveAfterLayout = !_following;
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
      return SizeChangedLayoutNotifier(
        key: _items.putIfAbsent(id, GlobalKey.new),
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
        slivers: [
          if (_start > 0)
            SliverList.builder(
              itemCount: _start,
              itemBuilder: (c, i) => turn(c, _start - 1 - i),
            ),
          SliverList.builder(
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
      Positioned(
        bottom: 4,
        right: 14,
        child: ValueListenableBuilder<bool>(
          valueListenable: _showJump,
          builder: (ctx, visible, _) => visible
              ? Material(
                  elevation: 3,
                  color: ctx.card,
                  shape: CircleBorder(side: BorderSide(color: ctx.line)),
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
