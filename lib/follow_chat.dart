import 'package:material_ui/material_ui.dart';
import 'style.dart';

/// A user's drag takes priority over queued stream and Markdown layout updates.
class FollowChat extends StatefulWidget {
  final Widget Function(ScrollController controller) buildList;
  const FollowChat(this.buildList, {super.key});
  @override
  State<FollowChat> createState() => FollowChatState();
}

class FollowChatState extends State<FollowChat> {
  final scroll = ScrollController(keepScrollOffset: false);
  bool following = true, dragging = false, queued = false;
  final showJump = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    scheduleTail();
  }

  void scheduleTail() {
    if (!following || dragging || queued) return;
    queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      queued = false;
      if (!mounted || !following || dragging || !scroll.hasClients) return;
      final position = scroll.position;
      if (!position.hasContentDimensions ||
          position.isScrollingNotifier.value) {
        return;
      }
      if (position.extentAfter > 0) scroll.jumpTo(position.maxScrollExtent);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void resume() {
    dragging = false;
    following = true;
    showJump.value = false;
    scheduleTail();
  }

  bool movement(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      dragging = true;
    }
    if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null) dragging = true;
      if ((n.scrollDelta ?? 0) < 0 && n.metrics.extentAfter > 1) {
        following = false;
      }
      if (!following) showJump.value = n.metrics.extentAfter > 1;
    }
    if (n is ScrollEndNotification) {
      dragging = false;
      if (n.metrics.extentAfter <= 1) following = true;
      showJump.value = !following;
      if (following) scheduleTail();
    }
    return false;
  }

  @override
  void dispose() {
    scroll.dispose();
    showJump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
            if (!dragging && n.metrics.extentAfter <= 1) {
              resume();
            } else {
              scheduleTail();
            }
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: movement,
          child: widget.buildList(scroll),
        ),
      ),
      Positioned(
        bottom: 4,
        right: 14,
        child: ValueListenableBuilder<bool>(
          valueListenable: showJump,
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
