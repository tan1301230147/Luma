part of 'view.dart';

// Keep the enclosing chat/reader as the only vertical scroll owner. A group
// occupies its last measured height while away from the vertical viewport,
// even inside a horizontally scrolling table or code block.
class _WindowGroup extends StatefulWidget {
  const _WindowGroup({
    required this.estimate,
    required this.builder,
    this.enabled = true,
  });
  final double estimate;
  final bool enabled;
  final WidgetBuilder builder;

  @override
  State<_WindowGroup> createState() => _WindowGroupState();
}

class _WindowGroupState extends State<_WindowGroup> {
  bool _near = false;
  double? _height;
  ScrollableState? _owner;
  ScrollPosition? _position;
  bool _queued = false;
  // Correct only an above-viewport placeholder being replaced, never an
  // ordinary text update or a user's drag.
  double? _aboveHeight;

  void _measured(double height) {
    final position = _position;
    final old = _aboveHeight;
    _aboveHeight = null;
    _height = height;
    if (old != null &&
        position != null &&
        position.hasContentDimensions &&
        !position.isScrollingNotifier.value &&
        (height - old).abs() > .5) {
      position.correctBy(height - old);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _position?.removeListener(_queue);
    _owner = Scrollable.maybeOf(context, axis: Axis.vertical);
    _position = widget.enabled ? _owner?.position : null;
    _position?.addListener(_queue);
    _queue();
  }

  @override
  void didUpdateWidget(_WindowGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled == widget.enabled) return;
    _position?.removeListener(_queue);
    _position = widget.enabled ? _owner?.position : null;
    _position?.addListener(_queue);
    _near = true;
  }

  void _queue() {
    if (_queued || _owner == null || !widget.enabled) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted || _owner == null) return;
      final box = context.findRenderObject() as RenderBox?;
      final view = _owner!.context.findRenderObject() as RenderBox?;
      if (box == null ||
          view == null ||
          !box.attached ||
          !view.attached ||
          !view.hasSize ||
          !box.hasSize) {
        return;
      }
      final y = box.localToGlobal(Offset.zero, ancestor: view).dy;
      final preload = view.size.height;
      if (_near || !widget.enabled) _height = box.size.height;
      final near = y <= 2 * preload && y + box.size.height >= -preload;
      final atEnd =
          _position != null &&
          _position!.hasContentDimensions &&
          _position!.extentAfter <= 1 &&
          _position!.extentBefore > 1;
      if (!_near &&
          near &&
          (y + box.size.height <= 24 || atEnd) &&
          widget.enabled &&
          !_all) {
        _aboveHeight = box.size.height;
      }
      if (!widget.enabled) {
        _near = near;
      } else if (_near != near && (near || !_holding)) {
        setState(() => _near = near);
      }
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_queue);
    super.dispose();
  }

  bool _holding = false;
  bool _all = false;
  @override
  Widget build(BuildContext context) {
    _queue();
    final mode = _SelectionHold.mode(context);
    _holding = mode != _SelectionMode.none;
    _all = mode == _SelectionMode.all;
    final show = _owner == null || _near || !widget.enabled || _all;
    return _LayoutWatch(
      changed: _queue,
      measured: show ? _measured : null,
      child: show
          ? widget.builder(context)
          : SizedBox(height: _height ?? widget.estimate),
    );
  }
}

class _LayoutWatch extends SingleChildRenderObjectWidget {
  const _LayoutWatch({
    required this.changed,
    required this.measured,
    required super.child,
  });
  final VoidCallback changed;
  final ValueChanged<double>? measured;

  @override
  _LayoutBox createRenderObject(BuildContext context) =>
      _LayoutBox(changed, measured);

  @override
  void updateRenderObject(BuildContext context, _LayoutBox renderObject) {
    renderObject.changed = changed;
    renderObject.measured = measured;
  }
}

class _LayoutBox extends RenderProxyBox {
  _LayoutBox(this.changed, this.measured);
  VoidCallback changed;
  ValueChanged<double>? measured;

  @override
  void performLayout() {
    super.performLayout();
    measured?.call(size.height);
    changed();
  }

  // Siblings may change their height without changing ours or scrolling.
  @override
  void paint(PaintingContext context, Offset offset) {
    changed();
    super.paint(context, offset);
  }
}

enum _SelectionMode { none, range, all }

class _SelectionHold extends InheritedNotifier<ValueNotifier<_SelectionMode>> {
  const _SelectionHold({required super.notifier, required super.child});

  static _SelectionMode mode(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_SelectionHold>()
          ?.notifier
          ?.value ??
      _SelectionMode.none;
}
