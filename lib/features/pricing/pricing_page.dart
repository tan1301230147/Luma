import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../data.dart';
import '../../style.dart';

import '../../models.dart';
import '../../pricing.dart';

class _PriceGrid extends StatelessWidget {
  final List<double>? values;
  const _PriceGrid(this.values);
  @override
  Widget build(BuildContext context) {
    final rates = values;
    if (rates == null) return Text('暂无参考价', style: context.small);
    const labels = ['输入', '输出', '缓存读取', '缓存写入'];
    return LayoutBuilder(
      builder: (context, box) {
        final columns =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(240) ? 2 : 1;
        return Wrap(
          runSpacing: 8,
          children: [
            for (final (i, price) in rates.indexed)
              SizedBox(
                width: box.maxWidth / columns,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(labels[i], style: context.small),
                    Text(
                      '\$${price.toString().replaceFirst(RegExp(r'\.0$'), '')}',
                      style: context.strong.copyWith(fontSize: 15),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class PricingPage extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(Book) commit;
  final Vault vault;
  const PricingPage(this.read, this.commit, this.vault, {super.key});
  @override
  State<PricingPage> createState() => _PricingPageState();
}

class _PricingPageState extends State<PricingPage> {
  final p = Prices.instance;
  bool syncing = false;
  String? status;
  Future<void> source() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => SourceDialog(p.prefix),
    );
    if (result == null || !mounted) return;
    try {
      await widget.vault.save('priceSource', result);
      p.prefix = result;
      if (mounted) setState(() => status = null);
    } catch (_) {
      if (mounted) toast(context, '加速地址未能保存');
    }
  }

  Future<void> refresh() async {
    if (syncing) return;
    setState(() {
      syncing = true;
      status = null;
    });
    try {
      await p.sync(widget.vault.save);
      status = '已更新 ${p.values.length} 条参考价 · ${p.origin}';
    } catch (_) {
      status = '更新失败，已保留原价格。请检查网络后重试。';
    } finally {
      if (mounted) setState(() => syncing = false);
    }
  }

  Future<void> edit(int i, String id) async {
    final book = widget.read(), g = book.items[i];
    final result = await showDialog<(String, List<double>?)>(
      context: context,
      builder: (_) => PriceDialog(id, g.rates[id] ?? p.find(id)),
    );
    if (result == null || !mounted) return;
    final custom = {...g.rates};
    if (result.$2 == null) {
      custom.remove(id);
    } else {
      custom[id] = result.$2!;
    }
    final items = [...book.items];
    items[i] = Gateway.from({...g.toJson(), 'rates': custom});
    await widget.commit(Book(items, book.index));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.read();
    return ReadingPage('模型价格', [
      Group([
        LumaRow(
          leading: const Icon(Icons.sell_outlined, size: 20),
          title: const Text('CC Switch 参考价'),
          subtitle: Text(
            '${p.values.length} 个模型 · ${p.updated == null ? '内置数据' : p.updated.toString().substring(0, 16)}',
            style: context.small,
          ),
          trailing: IconButton(
            tooltip: '更新价格',
            onPressed: syncing ? null : refresh,
            icon: syncing
                ? const SizedBox.square(
                    dimension: 22,
                    child: prism.ActivityIndicator(size: 18),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        ),
        const LumaRowDivider(leadingWidth: 20),
        LumaRow(
          leading: const Icon(Icons.speed_outlined, size: 20),
          title: const Text('下载加速地址'),
          subtitle: Text(p.prefix, style: context.small),
          trailing: const ActionIcon(ActionGlyph.next, size: 18),
          onTap: syncing ? null : source,
        ),
        const LumaRowDivider(leadingWidth: 20),
        LumaRow(
          leading: const Icon(Icons.search_rounded, size: 20),
          title: const Text('查找全部参考价'),
          trailing: const ActionIcon(ActionGlyph.next, size: 18),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PriceSearch()),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
        child: Text(
          status ?? '同步 GitHub 参考价后，历史估算会随之更新。手动价格优先。',
          style: context.small,
        ),
      ),
      const SizedBox(height: 22),
      Text('我的模型', style: context.strong.copyWith(fontSize: 18)),

      for (final (i, g) in book.items.indexed) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Row(
            children: [
              Brand(g.provider, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(g.name, style: context.strong)),
            ],
          ),
        ),
        for (final id in g.ids)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Group([
              InkWell(
                onTap: () => edit(i, id),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              id,
                              style: context.strong.copyWith(fontSize: 16),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            g.rates.containsKey(id) ? '手动' : '自动',
                            style: context.small.copyWith(
                              color: context.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.edit_outlined,
                            size: 18,
                            color: context.secondary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('美元 / 百万 Tokens', style: context.small),
                      const Divider(height: 22),
                      _PriceGrid(g.rates[id] ?? p.find(id)),
                    ],
                  ),
                ),
              ),
            ]),
          ),
      ],
    ]);
  }
}

class PriceSearch extends StatefulWidget {
  const PriceSearch({super.key});
  @override
  State<PriceSearch> createState() => _PriceSearchState();
}

class _PriceSearchState extends State<PriceSearch> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final data = Prices.instance.values;
    final ids = data.keys.where((k) => k.contains(query)).toList()..sort();
    return Scaffold(
      appBar: AppBar(title: const Text('参考价目录')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    onChanged: (v) =>
                        setState(() => query = v.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      labelText: '查找模型 ID',
                    ),
                  ),
                ),
                Text('美元 / 百万 Tokens', style: context.small),
                Expanded(
                  child: ids.isEmpty
                      ? const Center(child: Text('未找到该模型'))
                      : ListView.builder(
                          itemCount: ids.length,
                          itemBuilder: (_, i) => LumaRow(
                            title: Text(ids[i]),
                            subtitle: _PriceGrid(data[ids[i]]),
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
}

class SourceDialog extends StatefulWidget {
  final String prefix;
  const SourceDialog(this.prefix, {super.key});
  @override
  State<SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<SourceDialog> {
  late final controller = TextEditingController(text: widget.prefix);
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('下载加速地址'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '仅填写可信的 HTTPS 加速前缀。应用会在其后拼接 GitHub 原始文件地址，失败时尝试 GitHub 直连。',
            style: context.small,
          ),
          const SizedBox(height: 18),
          TextField(
            controller: controller,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: '加速前缀',
              errorText: error,
              hintText: Prices.defaultPrefix,
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(Prices.raw, style: context.small),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => setState(() {
          controller.text = Prices.defaultPrefix;
          error = null;
        }),
        child: const Text('恢复默认'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      prism.FilledButton(
        onPressed: () {
          final prefix = Prices.normalize(controller.text);
          if (prefix == null) {
            setState(() => error = '请输入 HTTPS 地址，不含密钥或参数');
            return;
          }
          Navigator.pop(context, prefix);
        },
        child: const Text('保存'),
      ),
    ],
  );
}
