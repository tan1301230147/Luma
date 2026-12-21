import 'package:material_ui/material_ui.dart';
import '../../data.dart';
import '../../style.dart';

class Chooser extends StatefulWidget {
  final Book book;
  final Future<void> Function(int index, String id)? onFavorite;
  final (String, String)? assistantDefault;
  const Chooser(this.book, {this.onFavorite, this.assistantDefault, super.key});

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

  Widget header(Gateway g, {required bool first}) => Padding(
    padding: EdgeInsets.fromLTRB(12, first ? 12 : 20, 12, 8),
    child: Row(
      children: [
        Brand(g.provider, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(g.name, style: context.strong.copyWith(fontSize: 15)),
              Text(Uri.parse(g.url).host, style: context.small),
            ],
          ),
        ),
      ],
    ),
  );

  Widget filters() => Row(
    children: [
      for (final option in ['全部', '收藏', '最近'])
        Expanded(
          child: Semantics(
            selected: filter == option,
            child: TextButton(
              onPressed: () => setState(() => filter = option),
              style: TextButton.styleFrom(
                minimumSize: const Size.square(48),
                backgroundColor: filter == option ? context.mist : null,
                foregroundColor: filter == option
                    ? context.accent
                    : context.secondary,
              ),
              child: Text(
                option,
                style: filter == option
                    ? const TextStyle(fontWeight: FontWeight.w700)
                    : null,
              ),
            ),
          ),
        ),
    ],
  );

  Widget row(int i, Gateway g, String id) {
    final active = widget.assistantDefault == null
        ? i == widget.book.index && id == g.model
        : widget.assistantDefault == (g.id, id);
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
          if (widget.assistantDefault == null)
            IconButton(
              tooltip: '${marked ? '取消收藏' : '收藏'} $id',
              style: IconButton.styleFrom(minimumSize: const Size.square(48)),
              icon: Icon(
                marked ? Icons.star_rounded : Icons.star_outline_rounded,
                color: marked ? context.accent : context.secondary,
              ),
              onPressed: saving ? null : () => favorite(i, id),
            ),
        ],
      ),
      onTap: saving
          ? null
          : () => Navigator.pop(context, (
              i,
              widget.assistantDefault == null ? 'model:$id' : id,
            )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = <(int, String?)>[];
    for (final (i, g) in items.indexed) {
      var models = switch (filter) {
        '收藏' => g.favorites,
        '最近' => g.recent,
        _ => g.ids,
      };
      if (query.isNotEmpty &&
          !'${g.name} ${g.provider} ${Uri.parse(g.url).host}'
              .toLowerCase()
              .contains(query)) {
        models = models
            .where((id) => id.toLowerCase().contains(query))
            .toList();
      }
      if (models.isNotEmpty) {
        entries.add((i, null));
        entries.addAll(models.map((id) => (i, id)));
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
                  Text(
                    widget.assistantDefault == null ? '切换模型' : '默认模型',
                    style: context.strong.copyWith(fontSize: 20),
                  ),
                  const SizedBox(height: 12),
                  if (widget.assistantDefault != null) ...[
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
                    ListTile(
                      title: const Text('跟随当前模型'),
                      selected: widget.assistantDefault == ('', ''),
                      trailing: widget.assistantDefault == ('', '')
                          ? const Icon(Icons.check_circle_rounded)
                          : null,
                      onTap: () => Navigator.pop(context, (-1, '')),
                    ),
                  ] else
                    filters(),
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
            return id == null ? header(g, first: n == 1) : row(i, g, id);
          },
        ),
      ),
    );
  }
}
