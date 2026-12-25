import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';
import '../../luma_icons.dart';
import '../../data.dart';
import '../../style.dart';

class Chooser extends StatefulWidget {
  final Book book;
  final ScrollController? scrollController;
  final Future<void> Function(int index, String id)? onFavorite;
  final (String, String)? assistantDefault;
  const Chooser(
    this.book, {
    this.scrollController,
    this.onFavorite,
    this.assistantDefault,
    super.key,
  });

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

  Widget filters() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: prism.SegmentedControl<String>(
      segments: const [('全部', '全部'), ('收藏', '收藏'), ('最近', '最近')],
      value: filter,
      onChanged: (v) => setState(() => filter = v),
    ),
  );

  Widget row(int i, Gateway g, String id) {
    final active = widget.assistantDefault == null
        ? i == widget.book.index && id == g.model
        : widget.assistantDefault == (g.id, id);
    final marked = g.favorites.contains(id);
    return LumaRow(
      contentPadding: const EdgeInsets.only(left: 12, right: 4),

      selected: active,
      title: Text(id),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active)
            Icon(
              LumaIcons.success,
              color: context.accent,
              semanticLabel: '当前模型',
              size: 20,
            ),
          if (widget.assistantDefault == null)
            IconButton(
              tooltip: '${marked ? '取消收藏' : '收藏'} $id',
              style: IconButton.styleFrom(minimumSize: const Size.square(48)),
              icon: Icon(
                marked ? LumaIcons.favorited : LumaIcons.favorite,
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
          controller: widget.scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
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
                    prism.SearchField(
                      controller: search,
                      hintText: '搜索模型或供应商',
                      height: 48,
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 8),
                    LumaRow(
                      title: const Text('跟随当前模型'),
                      selected: widget.assistantDefault == ('', ''),
                      trailing: widget.assistantDefault == ('', '')
                          ? const Icon(LumaIcons.success)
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
