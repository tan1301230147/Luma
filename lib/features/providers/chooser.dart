import 'package:material_ui/material_ui.dart';
import '../../action_glyph.dart';
import '../../data.dart';
import '../../style.dart';

class Chooser extends StatefulWidget {
  final Book book;
  final Future<void> Function(int index, String id)? onFavorite;
  const Chooser(this.book, {this.onFavorite, super.key});

  @override
  State<Chooser> createState() => _ChooserState();
}

class _ChooserState extends State<Chooser> {
  late final items = [...widget.book.items];
  final search = TextEditingController();
  String query = '', filter = '全部';
  bool saving = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> favorite(int i, String id) async {
    if (widget.onFavorite == null) {
      Navigator.pop(context, (i, 'favorite:$id'));
      return;
    }
    setState(() => saving = true);
    try {
      await widget.onFavorite!(i, id);
      items[i] = items[i].toggleFavorite(id);
    } catch (_) {
      if (mounted) toast(context, '收藏未保存，请检查存储空间');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget header(int i, Gateway g) => Row(
    children: [
      Brand(g.provider),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(g.name, style: context.strong),
            Text(Uri.parse(g.url).host, style: context.small),
          ],
        ),
      ),
      IconButton(
        tooltip: '编辑供应商',
        onPressed: saving ? null : () => Navigator.pop(context, (i, 'edit')),
        icon: const Icon(Icons.tune_rounded),
      ),
      if (items.length > 1)
        IconButton(
          tooltip: '删除供应商',
          onPressed: saving
              ? null
              : () => Navigator.pop(context, (i, 'delete')),
          icon: ActionIcon(
            ActionGlyph.trash,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
    ],
  );

  Widget row(int i, Gateway g, String id) {
    final active = i == widget.book.index && id == g.model;
    final marked = g.favorites.contains(id);
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      selectedTileColor: context.mist,
      selected: active,
      title: Text(id),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active)
            Icon(
              Icons.check_circle_rounded,
              color: context.accent,
              semanticLabel: '当前模型',
              size: 20,
            ),
          IconButton(
            tooltip: '${marked ? '取消收藏' : '收藏'} $id',
            icon: Icon(
              marked ? Icons.star_rounded : Icons.star_outline_rounded,
              color: marked ? context.accent : context.secondary,
            ),
            onPressed: saving ? null : () => favorite(i, id),
          ),
        ],
      ),
      onTap: saving ? null : () => Navigator.pop(context, (i, 'model:$id')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = <(int, String?)>[];
    for (final (i, g) in items.indexed) {
      final models = switch (filter) {
        '收藏' => g.favorites,
        '最近' => g.recent,
        _ => g.ids,
      };
      final all = '${g.name} ${g.provider} ${Uri.parse(g.url).host}'
          .toLowerCase()
          .contains(query);
      final matches = models
          .where((id) => all || id.toLowerCase().contains(query))
          .toList();
      if (matches.isNotEmpty) {
        entries.add((i, null));
        entries.addAll(matches.map((id) => (i, id)));
      }
    }
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          itemCount: entries.length + 1,
          itemBuilder: (context, n) {
            if (n == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '切换模型',
                        style: context.strong.copyWith(fontSize: 20),
                      ),
                      TextButton.icon(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(context, (
                                items.length,
                                'edit',
                              )),
                        icon: const Icon(Icons.add),
                        label: const Text('添加供应商'),
                      ),
                    ],
                  ),
                  TextField(
                    controller: search,
                    decoration: InputDecoration(
                      labelText: '搜索模型或供应商',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                search.clear();
                                setState(() => query = '');
                              },
                            ),
                    ),
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final option in ['全部', '收藏', '最近'])
                        ChoiceChip(
                          label: Text(option),
                          selected: filter == option,
                          onSelected: (_) => setState(() => filter = option),
                        ),
                    ],
                  ),
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        query.isNotEmpty
                            ? '未找到匹配的模型'
                            : filter == '收藏'
                            ? '点模型右侧的星标即可收藏'
                            : '最近切换过的模型会显示在这里',
                        style: context.small,
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              );
            }
            final (i, id) = entries[n - 1];
            final g = items[i];
            return id == null ? header(i, g) : row(i, g, id);
          },
        ),
      ),
    );
  }
}
