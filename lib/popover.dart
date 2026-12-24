import 'package:prism_ui/prism_ui.dart' as prism;
import 'action_glyph.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'style.dart';

/// Position relative to the tapped control, in navigator coordinates.
Future<T?> popover<T>(
  BuildContext anchor,
  Widget content, {
  double width = 174,
  bool hasSubmenu = false,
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
      final inset = _menuInsets(m);
      final scaled = width < 320 ? width + _extraWidth(m) : width;
      // Reserve space before opening so the parent stays under the pointer.
      final available = math.max(0.0, m.size.width - inset.horizontal - _gap);
      final parentWidth = hasSubmenu
          ? math.min(scaled, available * .53)
          : scaled;
      final reserve = hasSubmenu
          ? math.min(available - parentWidth, _submenuWidth + _extraWidth(m)) +
                _gap
          : 0.0;
      final panel = CustomSingleChildLayout(
        delegate: _Placement(
          target,
          parentWidth,
          inset.copyWith(left: inset.left + reserve),
        ),
        child: _panel(c, content),
      );
      if (!hasSubmenu) return panel;
      // Outside taps dismiss the entire menu. Back dismisses one level.
      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () => Navigator.pop(c),
          ),
          panel,
        ],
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

const _gap = 6.0;
const _submenuWidth = 208.0;
const _menuPadding = 6.0;

double _extraWidth(MediaQueryData m) =>
    (m.textScaler.scale(15) - 15).clamp(0, 24) * 5.0;

EdgeInsets _menuInsets(MediaQueryData m) => EdgeInsets.fromLTRB(
  m.padding.left + 16,
  m.padding.top + 8,
  m.padding.right + 16,
  math.max(m.padding.bottom, m.viewInsets.bottom) + 8,
);
Widget _panel(BuildContext c, Widget content, {bool submenu = false}) =>
    Material(
      key: ValueKey(submenu ? 'submenu-popup' : 'usage-popup'),
      elevation: 12,
      shadowColor: Color(c.dark ? 0x99000000 : 0x440e2130),
      color: c.menuSurface,
      surfaceTintColor: Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: content,
    );

class SubmenuRow extends StatefulWidget {
  const SubmenuRow(
    this.label, {
    required this.icon,
    required this.menu,
    super.key,
  });
  final String label;
  final Widget icon;
  final Widget menu;

  @override
  State<SubmenuRow> createState() => _SubmenuRowState();
}

class _SubmenuRowState extends State<SubmenuRow> {
  final portal = OverlayPortalController();

  void toggle() => setState(portal.toggle);

  @override
  Widget build(BuildContext context) => PopScope<Object>(
    canPop: !portal.isShowing,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && portal.isShowing) toggle();
    },
    child: OverlayPortal.overlayChildLayoutBuilder(
      controller: portal,
      overlayChildBuilder: (c, info) {
        final m = MediaQuery.of(c);
        final row = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        final inset = _menuInsets(m);
        final right = row.left - _menuPadding - _gap;
        return CustomSingleChildLayout(
          delegate: _Placement(
            row,
            _submenuWidth + _extraWidth(m),
            inset.copyWith(right: info.overlaySize.width - right),
            side: true,
          ),
          child: _panel(c, widget.menu, submenu: true),
        );
      },
      child: MenuRow(
        widget.label,
        toggle,
        icon: widget.icon,
        branch: true,
        opensLeft: true,
        checked: portal.isShowing,
      ),
    ),
  );
}

class _Placement extends SingleChildLayoutDelegate {
  final Rect target;
  final double width;
  final EdgeInsets inset;
  final bool side;
  _Placement(this.target, this.width, this.inset, {this.side = false});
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
    if (side) {
      return Offset(
        left.toDouble(),
        (target.center.dy - _menuPadding - 24).clamp(
          inset.top,
          math.max(inset.top, bottom - child.height),
        ),
      );
    }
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
      old.side != side ||
      old.target != target ||
      old.width != width ||
      old.inset != inset;
}

/// Preserve Flutter selection actions and dismissal, but anchor the desktop
/// menu outside the selected lines instead of over the right-clicked glyph.
Widget questionSelectionToolbar(BuildContext c, EditableTextState state) {
  final render = state.renderEditable;
  final pointer = render.lastSecondaryTapDownPosition;
  if (!c.compactDesktopControls || pointer == null) {
    return editingToolbar(c, state);
  }
  final items = state.contextMenuButtonItems;
  if (items.isEmpty) return const SizedBox.shrink();
  final boxes = render.getBoxesForSelection(state.textEditingValue.selection);
  final area = boxes.isEmpty
      ? Offset.zero & render.size
      : boxes.map((b) => b.toRect()).reduce((a, b) => a.expandToInclude(b));
  final media = MediaQuery.of(c);
  final width = 108 + _extraWidth(media);
  final top = render.localToGlobal(area.topLeft).dy;
  final bottom = render.localToGlobal(area.bottomRight).dy;
  final longSelection = bottom - top > media.size.height / 2;
  final line = render.preferredLineHeight;
  // Leave the trailing timestamp and copy action reachable below the bubble.
  final right = render.localToGlobal(render.size.centerRight(Offset.zero)).dx;
  final menuRight = math.min(
    pointer.dx + width / 2,
    right - 30 - media.textScaler.scale(42),
  );
  final target = Rect.fromLTRB(
    menuRight - width,
    longSelection ? pointer.dy - line : top - 8,
    menuRight,
    longSelection ? pointer.dy + line : bottom + 8,
  );
  return CustomSingleChildLayout(
    delegate: _Placement(target, width, _menuInsets(media)),
    child: TextFieldTapRegion(
      child: Material(
        key: const ValueKey('question-selection-menu'),
        elevation: 8,
        shadowColor: c.dark ? Colors.black54 : Colors.black26,
        color: c.menuSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: c.menuInk.withValues(alpha: .13)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in items)
                InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: item.onPressed,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        if (item.kind == ContextMenuButtonKind.copy)
                          ActionIcon(
                            ActionGlyph.copy,
                            color: c.menuInk,
                            size: 18,
                          )
                        else if (item.kind == ContextMenuButtonKind.selectAll)
                          Icon(
                            Icons.select_all_rounded,
                            color: c.menuInk,
                            size: 18,
                          ),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text(
                            AdaptiveTextSelectionToolbar.getButtonLabel(
                              c,
                              localizedTextAction(item),
                            ),
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.35,
                              color: c.menuInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class MenuRow extends StatelessWidget {
  final String label;
  final Widget? icon;
  final bool checked;
  final bool branch;
  final bool opensLeft;
  final VoidCallback? onTap;
  final Color? tint;
  const MenuRow(
    this.label,
    this.onTap, {
    this.icon,
    this.checked = false,
    this.branch = false,
    this.opensLeft = false,
    this.tint,
    super.key,
  });
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 158;
        final color = onTap == null
            ? Theme.of(context).disabledColor
            : tint ?? (checked ? context.accent : context.menuInk);
        return Semantics(
          selected: checked && !opensLeft,
          expanded: opensLeft ? checked : null,
          button: true,
          child: prism.PressSurface(
            onPressed: onTap,
            shape: prism.AppShape.all(17),
            fill: opensLeft && checked
                ? context.menuInk.withValues(alpha: .07)
                : checked
                ? context.accent.withValues(alpha: context.dark ? .12 : .08)
                : Colors.transparent,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: compact
                    ? const EdgeInsets.symmetric(horizontal: 6, vertical: 8)
                    : const EdgeInsets.fromLTRB(14, 8, 12, 8),
                child: IconTheme(
                  data: IconThemeData(size: 20, color: color),
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        SizedBox.square(
                          dimension: 20,
                          child: Center(child: icon),
                        ),
                        SizedBox(width: compact ? 6 : 14),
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
                          opensLeft
                              ? ActionGlyph.previous
                              : branch
                              ? ActionGlyph.next
                              : ActionGlyph.done,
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
      },
    );
  }
}

class MenuList extends StatelessWidget {
  final List<Widget> items;
  const MenuList(this.items, {super.key});
  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.all(_menuPadding),
    children: items,
  );
}
