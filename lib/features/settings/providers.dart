import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../data.dart';
import '../../style.dart';

class Providers extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(int) open;
  final Future<void> Function(Book) commit;
  const Providers(this.read, this.open, this.commit, {super.key});
  @override
  State<Providers> createState() => _ProvidersState();
}

class _ProvidersState extends State<Providers> {
  bool busy = false;

  Future<void> update(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(Gateway g) async {
    if (!await confirm(
          context,
          '删除供应商？',
          '将移除「${g.name}」（${Uri.parse(g.url).authority}）的密钥和模型，历史与用量仍会保留。',
          '删除',
        ) ||
        !mounted) {
      return;
    }
    final book = widget.read();
    final index = book.items.indexWhere((item) => item.id == g.id);
    if (index < 0 || book.items.length < 2) return;
    await update(() => widget.commit(book.remove(index)));
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.read();
    return ReadingPage('供应商', [
      if (!book.items.any((item) => item.ready)) ...[
        Text(
          '点选供应商，填入 API Key 并测试连接。已有 config.json 时可前往「设置 → 配置文件」。',
          style: context.small.copyWith(height: 1.5),
        ),
        const SizedBox(height: 16),
      ],
      Group([
        for (final (i, g) in book.items.indexed) ...[
          if (i > 0) const LumaRowDivider(leadingWidth: 24),
          LumaRow(
            leading: Brand(g.provider),
            title: Text(g.name),
            subtitle: Text(
              '${Uri.parse(g.url).host} · ${g.ids.length} 个模型',
              style: context.small,
            ),
            trailing: book.items.length == 1
                ? const ActionIcon(ActionGlyph.next, size: 18)
                : IconButton(
                    tooltip: '删除供应商',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: busy ? null : () => remove(g),
                    icon: const ActionIcon(ActionGlyph.trash),
                  ),
            onTap: busy ? null : () => update(() => widget.open(i)),
          ),
        ],
      ]),
      const SizedBox(height: 16),
      prism.FilledButton.icon(
        onPressed: busy
            ? null
            : () => update(() => widget.open(book.items.length)),
        icon: const Icon(Icons.add_rounded),
        label: const Text('添加供应商'),
      ),
    ]);
  }
}
