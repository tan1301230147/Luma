import 'action_glyph.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'style.dart';

/// Position relative to the tapped control, in navigator coordinates.
Future<T?> popover<T>(
  BuildContext anchor,
  Widget content, {
  double width = 174,
}) {
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
  final box = anchor.findRenderObject() as RenderBox;
  final target = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  return showGeneralDialog<T>(
    context: anchor,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: Duration(
      milliseconds: MediaQuery.disableAnimationsOf(anchor) ? 0 : 145,
    ),
    pageBuilder: (c, _, _) {
      final m = MediaQuery.of(c);
      final inset = EdgeInsets.fromLTRB(
        m.padding.left + 16,
        m.padding.top + 8,
        m.padding.right + 16,
        math.max(m.padding.bottom, m.viewInsets.bottom) + 8,
      );
      return CustomSingleChildLayout(
        delegate: _Placement(
          target,
          width < 320
              ? width + (m.textScaler.scale(15) - 15).clamp(0, 24) * 5
              : width,
          inset,
        ),
        child: Material(
          key: const ValueKey('usage-popup'),
          elevation: 12,
          shadowColor: Color(c.dark ? 0x99000000 : 0x440e2130),
          color: c.menuSurface,
          surfaceTintColor: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      );
    },
    transitionBuilder: (c, a, _, child) {
      final curve = a.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          scale: Tween(begin: .955, end: 1.0).animate(curve),
          alignment: Alignment(
            (target.center.dx / overlay.size.width * 2 - 1).clamp(-1.0, 1.0),
            target.center.dy < overlay.size.height * .6 ? -1 : 1,
          ),
          child: child,
        ),
      );
    },
  );
}

class _Placement extends SingleChildLayoutDelegate {
  final Rect target;
  final double width;
  final EdgeInsets inset;
  _Placement(this.target, this.width, this.inset);
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints parent) {
    final w = math.min(
      width,
      math.max(0.0, parent.maxWidth - inset.horizontal),
    );
    return BoxConstraints(
      minWidth: w,
      maxWidth: w,
      maxHeight: math.max(0, parent.maxHeight - inset.vertical),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final left = target.left.clamp(
      inset.left,
      math.max(inset.left, size.width - inset.right - child.width),
    );
    final bottom = size.height - inset.bottom;
    final below = target.bottom + 6;
    final above = target.top - 6 - child.height;
    final top = below + child.height <= bottom
        ? below
        : above >= inset.top
        ? above
        : bottom - child.height;
    return Offset(left.toDouble(), math.max(inset.top, top));
  }

  @override
  bool shouldRelayout(_Placement old) =>
      old.target != target || old.width != width || old.inset != inset;
}

class MenuRow extends StatelessWidget {
  final String label;
  final Widget? icon;
  final bool checked;
  final bool branch;
  final VoidCallback? onTap;
  final Color? tint;
  const MenuRow(
    this.label,
    this.onTap, {
    this.icon,
    this.checked = false,
    this.branch = false,
    this.tint,
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? Theme.of(context).disabledColor
        : tint ?? (checked ? context.accent : context.menuInk);
    return Semantics(
      selected: checked,
      button: true,
      child: Material(
        borderRadius: BorderRadius.circular(17),
        color: checked
            ? context.accent.withValues(alpha: context.dark ? .12 : .08)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(17),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
            child: IconTheme(
              data: IconThemeData(size: 20, color: color),
              child: Row(
                children: [
                  if (icon != null) ...[
                    SizedBox.square(dimension: 20, child: Center(child: icon)),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  if (branch || checked) ...[
                    const SizedBox(width: 4),
                    ActionIcon(
                      branch ? ActionGlyph.next : ActionGlyph.done,
                      size: 17,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MenuList extends StatelessWidget {
  final List<Widget> items;
  const MenuList(this.items, {super.key});
  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.all(6),
    children: items,
  );
}
