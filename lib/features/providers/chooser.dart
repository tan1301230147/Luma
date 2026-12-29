import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';
import '../../luma_icons.dart';
import '../../data.dart';
import '../../style.dart';

class Chooser extends StatefulWidget {
  final Book book;
  final ScrollController? scrollController;
  final Future<void> Function(Book next)? onOrder;
  final (String, String)? assistantDefault;
  const Chooser(
    this.book, {
    this.scrollController,
    this.onOrder,
    this.assistantDefault,
    super.key,
  });

  @override
  State<Chooser> createState() => _ChooserState();
}

class _ChooserState extends State<Chooser> {
  late Book book = widget.book;
  final search = TextEditingController();
  final collapsed = <int>{};
  String query = '';
  bool saving = false;
  bool get chat => widget.assistantDefault == null;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> change(Book next) async {
    if (saving || widget.onOrder == null) return;
    final before = book;
    setState(() {
      saving = true;
      book = next;
    });
    try {
      await widget.onOrder!(next);
    } catch (_) {
      book = before;
      if (mounted) toast(context, '模型列表未保存');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool matches(int i, String id) {
    if (query.isEmpty) return true;
    final g = book.items[i];
    return '${g.name} ${g.provider} ${Uri.tryParse(g.url)?.host} $id'
        .toLowerCase()
        .contains(query);
  }

  void toggle(PickerModel model) {
    final rows = book.orderedFavorites;
    if (!rows.remove(model)) rows.add(model);
    change(book.withFavorites(rows));
  }

  Widget group(List<PickerModel> rows, {int? supplier}) {
    final favorites = supplier == null;
    final reorder =
        chat &&
        query.isEmpty &&
        rows.length > 1 &&
        widget.onOrder != null &&
        !saving;
    void move(int from, int to) {
      if (from == to || !reorder || saving) return;
      final next = [...rows];
      next.insert(to, next.removeAt(from));
      change(
        favorites
            ? book.withFavorites(next)
            : book.withModelOrder(supplier, [for (final row in next) row.$2]),
      );
    }

    return SliverReorderableList(
      itemCount: rows.length,
      onReorderItem: move,
      itemBuilder: (ctx, n) {
        final model = rows[n];
        final (i, id) = model;
        final g = book.items[i];
        final active = chat
            ? i == book.index && g.model == id
            : widget.assistantDefault == (g.id, id);
        final marked = g.favorites.contains(id);
        final title = Text(
          id,
          style: TextStyle(color: active ? context.accent : context.ink),
        );
        return Semantics(
          key: ValueKey((favorites, g.id, id)),
          customSemanticsActions: reorder
              ? {
                  if (n > 0)
                    const CustomSemanticsAction(label: '上移'): () =>
                        move(n, n - 1),
                  if (n < rows.length - 1)
                    const CustomSemanticsAction(label: '下移'): () =>
                        move(n, n + 1),
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: LumaRow(
              contentPadding: const EdgeInsets.only(left: 10),
              selected: active,
              title: reorder && !favorites && !context.compactDesktopControls
                  ? ReorderableDelayedDragStartListener(index: n, child: title)
                  : title,
              subtitle:
                  favorites &&
                      book.items.where((p) => p.ids.contains(id)).length > 1
                  ? Text(g.name, style: context.small)
                  : null,
              trailing: chat
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '${marked ? '取消收藏' : '收藏'} $id',
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(48),
                          ),
                          onPressed: saving ? null : () => toggle(model),
                          icon: marked
                              ? ImageIcon(
                                  LumaIcons.favorited,
                                  size: 21,
                                  color: context.accent,
                                )
                              : Icon(
                                  LumaIcons.favorite,
                                  size: 21,
                                  color: context.secondary,
                                ),
                        ),
                        if ((favorites || context.compactDesktopControls) &&
                            reorder)
                          ReorderableDragStartListener(
                            index: n,
                            child: SizedBox.square(
                              dimension: 48,
                              child: Icon(
                                LumaIcons.modelGrip,
                                size: 20,
                                color: context.secondary,
                                semanticLabel: '拖动排序 $id',
                              ),
                            ),
                          ),
                      ],
                    )
                  : null,
              onTap: saving
                  ? null
                  : () => Navigator.pop(context, (i, chat ? 'model:$id' : id)),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = chat
        ? [
            for (final row in book.orderedFavorites)
              if (matches(row.$1, row.$2)) row,
          ]
        : <PickerModel>[];
    final groups = [
      for (final (i, g) in book.items.indexed)
        [
          for (final id in g.ids)
            if (matches(i, id)) (i, id),
        ],
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: CustomScrollView(
          controller: widget.scrollController,
          shrinkWrap: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            PinnedHeaderSliver(
              child: ColoredBox(
                color: context.card,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                  child: prism.SearchField(
                    controller: search,
                    hintText: '搜索模型或供应商',
                    height: 48,
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                  ),
                ),
              ),
            ),
            if (!chat)
              SliverToBoxAdapter(
                child: LumaRow(
                  title: const Text('跟随当前模型'),
                  selected: widget.assistantDefault == ('', ''),
                  trailing: widget.assistantDefault == ('', '')
                      ? const Icon(LumaIcons.success)
                      : null,
                  onTap: () => Navigator.pop(context, (-1, '')),
                ),
              ),
            if (favorites.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 0, 6),
                  child: Text(
                    '收藏',
                    style: context.strong.copyWith(color: context.accent),
                  ),
                ),
              ),
              group(favorites),
            ],
            for (final (i, rows) in groups.indexed)
              if (rows.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: LumaRow(
                    leading: Brand(book.items[i].provider, size: 20),
                    title: Text(
                      book.items[i].name,
                      style: context.strong.copyWith(fontSize: 15),
                    ),
                    trailing: query.isEmpty
                        ? Icon(
                            collapsed.contains(i)
                                ? LumaIcons.down
                                : LumaIcons.up,
                            size: 18,
                          )
                        : null,
                    onTap: query.isNotEmpty
                        ? null
                        : () => setState(() {
                            if (!collapsed.remove(i)) collapsed.add(i);
                          }),
                  ),
                ),
                if (query.isNotEmpty || !collapsed.contains(i))
                  group(rows, supplier: i),
              ],
            if (groups.every((rows) => rows.isEmpty))
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('未找到匹配的模型', textAlign: TextAlign.center),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }
}
