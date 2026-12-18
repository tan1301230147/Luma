import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';

class Providers extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(int) open;
  const Providers(this.read, this.open, {super.key});
  @override
  State<Providers> createState() => _ProvidersState();
}

class _ProvidersState extends State<Providers> {
  Future<void> edit(int i) async {
    await widget.open(i);
    if (mounted) setState(() {});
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
        for (final (i, g) in book.items.indexed)
          ListTile(
            leading: Brand(g.provider),
            title: Text(g.name, style: context.strong),
            subtitle: Text(
              '${Uri.parse(g.url).host} · ${g.ids.length} 个模型',
              style: context.small,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => edit(i),
          ),
      ]),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => edit(book.items.length),
        icon: const Icon(Icons.add_rounded),
        label: const Text('添加供应商'),
      ),
    ]);
  }
}
