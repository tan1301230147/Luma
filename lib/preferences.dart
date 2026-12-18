import 'dart:io';
import 'config_page.dart';
import 'theme_page.dart';
import 'package:material_ui/material_ui.dart';
import 'data.dart';
import 'style.dart';
import 'pricing.dart';
import 'models.dart';

class Preferences extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(int) configure;
  final Future<void> Function(Book) commit;
  final Vault vault;
  const Preferences(
    this.read,
    this.configure,
    this.commit,
    this.vault, {
    super.key,
  });
  @override
  State<Preferences> createState() => _PreferencesState();
}

const modes = {
  ThemeMode.system: '跟随系统',
  ThemeMode.light: '浅色',
  ThemeMode.dark: '深色',
};

class _PreferencesState extends State<Preferences> {
  @override
  Widget build(BuildContext context) {
    final b = widget.read();
    final useFilePicker = Platform.isAndroid;
    Widget entry(
      IconData icon,
      String label,
      String info,
      Widget Function() screen,
    ) => ListTile(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: context.mist,
        child: Icon(icon, color: context.accent, size: 21),
      ),
      title: Text(label, style: context.strong),
      subtitle: Text(info, style: context.small),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => screen()),
        );
        if (mounted) setState(() {});
      },
    );
    Widget heading(String name) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 22, 0, 10),
      child: Text(
        name,
        style: context.strong.copyWith(color: context.accent, fontSize: 14),
      ),
    );
    Widget div() => Divider(height: 1, indent: 70, color: context.line);
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton.filledTonal(
                    tooltip: '返回',
                    style: IconButton.styleFrom(
                      backgroundColor: context.card,
                      foregroundColor: context.ink,
                    ),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 0, 0),
                  child: Text(
                    '设置',
                    style: context.strong.copyWith(
                      fontSize: 31,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                heading('通用设置'),
                Group([
                  entry(
                    Icons.contrast_rounded,
                    '主题外观',
                    modes[Appearance.of(context).mode]!,
                    () => const ThemePage(),
                  ),
                  div(),
                  entry(
                    Icons.face_rounded,
                    '助手',
                    '系统指令与本地工具',
                    () => AssistantSettings(widget.read, widget.commit),
                  ),
                ]),
                heading('模型与服务'),
                Group([
                  entry(
                    Icons.dns_rounded,
                    '供应商',
                    '网关地址、密钥与协议',
                    () => Providers(widget.read, widget.configure),
                  ),
                  div(),
                  entry(
                    Icons.layers_rounded,
                    '模型配置',
                    '管理 ${b.items.fold<int>(0, (a, g) => a + g.ids.length)} 个模型与默认选择',
                    () => ManageModels(widget.read, widget.commit),
                  ),
                  div(),
                  entry(
                    Icons.sell_rounded,
                    '模型价格',
                    '${Prices.instance.values.length} 条参考价 · CC Switch',
                    () => PricingPage(widget.read, widget.commit, widget.vault),
                  ),
                  div(),
                  entry(
                    Icons.description_outlined,
                    '配置文件',
                    useFilePicker ? '导入或导出 config.json' : '查看路径与重新加载',
                    () => ConfigPage(
                      widget.read,
                      widget.commit,
                      widget.vault,
                      useFilePicker: useFilePicker,
                    ),
                  ),
                ]),
                heading('应用信息'),
                Group([
                  entry(
                    Icons.info_rounded,
                    '关于 Luma',
                    '版本 1.3.0',
                    () => const AboutLuma(),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AboutLuma extends StatelessWidget {
  const AboutLuma({super.key});
  @override
  Widget build(BuildContext context) => ReadingPage('关于 Luma', [
    const SizedBox(height: 24),
    const Center(child: Mark(76)),
    const SizedBox(height: 14),
    Center(
      child: Text(
        'Luma',
        style: context.strong.copyWith(
          fontSize: 28,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
    Center(
      child: Text(
        '1.3.0  ·  ${Platform.operatingSystem}',
        style: context.small,
      ),
    ),
    const SizedBox(height: 26),
    for (final item in [
      ('随身的 AI 助手', '连接你选择的模型服务，随时讨论问题、阅读长文和代码。你可以在对话中切换模型、调整推理强度，并按请求核对用量。'),
      (
        '数据与隐私',
        '密钥、历史和请求明细以明文 JSON 保存在本机，请保护配置文件。对话上下文和工具结果会发送至你配置的网关。请备份重要数据。',
      ),
      (
        '价格与技术',
        '参考价来自 CC Switch，估算金额以供应商账单为准。Luma 使用 Flutter、Rust 和 AIMux，Markdown 与代码高亮在本机处理。',
      ),
    ])
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.$1, style: context.strong.copyWith(fontSize: 16)),
            const SizedBox(height: 6),
            Text(
              item.$2,
              style: TextStyle(
                color: context.secondary,
                height: 1.6,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
  ]);
}

class AssistantSettings extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(Book) commit;
  const AssistantSettings(this.read, this.commit, {super.key});
  @override
  State<AssistantSettings> createState() => _AssistantState();
}

class _AssistantState extends State<AssistantSettings> {
  late final book = widget.read(),
      g = book.active,
      controller = TextEditingController(text: g.prompt);
  late bool tools = g.tools;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReadingPage('助手', [
    Text('应用于当前网关 · ${g.name}', style: context.small),
    const SizedBox(height: 18),
    TextField(
      controller: controller,
      minLines: 4,
      maxLines: 10,
      decoration: const InputDecoration(
        labelText: '系统指令',
        hintText: '设定角色、回答风格和偏好',
      ),
    ),
    const SizedBox(height: 16),
    Group([
      SwitchListTile(
        title: const Text('允许本地工具'),
        subtitle: Text('计算器和设备时间，结果会返回模型', style: context.small),
        value: tools,
        onChanged: (v) => setState(() => tools = v),
      ),
    ]),
    const SizedBox(height: 20),
    FilledButton(
      onPressed: () async {
        await widget.commit(
          book.put(
            book.index,
            Gateway.from({
              ...g.toJson(),
              'prompt': controller.text.trim(),
              'tools': tools,
            }),
          ),
        );
        if (context.mounted) Navigator.pop(context);
      },
      child: const Text('保存'),
    ),
  ]);
}

class ManageModels extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(Book) commit;
  const ManageModels(this.read, this.commit, {super.key});
  @override
  State<ManageModels> createState() => _ManageState();
}

class _ManageState extends State<ManageModels> {
  Future<void> modify(
    int i,
    String? id, {
    bool remove = false,
    bool choose = false,
  }) async {
    final b = widget.read(), g = b.items[i];
    final ids = [...g.ids], rates = {...g.rates}, effort = {...g.reasoning};
    var model = g.model;
    if (choose) {
      model = id!;
    } else if (remove) {
      if (!await confirm(context, '移除模型？', id!, '移除')) return;
      ids.remove(id);
      rates.remove(id);
      effort.remove(id);
      if (model == id) model = ids.first;
    } else {
      final result = await showDialog<(String, List<double>?)>(
        context: context,
        builder: (_) => ModelDialog(id, null, ids),
      );
      if (result == null || result.$1 == id) return;
      if (id == null) {
        ids.add(result.$1);
      } else {
        ids[ids.indexOf(id)] = result.$1;
        rates.remove(id);
        effort.remove(id);
      }
      if (id == null || id == model) model = result.$1;
    }
    final items = [...b.items];
    items[i] = Gateway.from({
      ...g.toJson(),
      'models': ids,
      'rates': rates,
      'model': model,
      'reasoning': effort,
    });
    await widget.commit(Book(items, choose ? i : b.index));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.read();
    return ReadingPage('模型配置', [
      Text('点选要使用的模型。同一网关共用地址与密钥。', style: context.small),
      for (final (i, g) in b.items.indexed) ...[
        Row(
          children: [
            Brand(g.provider, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(g.name, style: context.strong)),
            IconButton(
              tooltip: '添加模型',
              onPressed: () => modify(i, null),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        Group([
          for (final id in g.ids)
            ListTile(
              contentPadding: const EdgeInsets.only(left: 12, right: 6),
              selected: i == b.index && id == g.model,
              selectedTileColor: context.mist,
              leading: Icon(
                i == b.index && id == g.model
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
                size: 20,
              ),
              title: Text(id, style: const TextStyle(fontSize: 15)),
              onTap: () => modify(i, id, choose: true),
              trailing: IconButton(
                tooltip: '管理模型',
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: () async {
                  final op = await pickOne(context, id, [
                    '编辑模型',
                    if (g.ids.length > 1) '移除模型',
                  ], '');
                  if (op != null && mounted) {
                    await modify(i, id, remove: op == '移除模型');
                  }
                },
              ),
            ),
        ]),
      ],
    ]);
  }
}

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
        label: const Text('添加网关'),
      ),
    ]);
  }
}

String pricesLine(List<double>? values) => values == null
    ? '暂无参考价'
    : values
          .map((v) => v.toString().replaceFirst(RegExp(r'\.0$'), ''))
          .join('   /   ');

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
      builder: (_) =>
          ModelDialog(id, g.rates[id] ?? p.find(id), g.ids, priceOnly: true),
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
        ListTile(
          title: Text('CC Switch 参考价', style: context.strong),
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
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.speed_rounded),
          title: const Text('下载加速地址'),
          subtitle: Text(p.prefix, style: context.small),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: syncing ? null : source,
        ),
        ListTile(
          leading: const Icon(Icons.search_rounded),
          title: const Text('查找全部参考价'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PriceSearch()),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
        child: Text(
          status ?? '点同步图标从 GitHub 更新，优先使用上方加速地址。手动价格和历史费用保持不变。',
          style: context.small,
        ),
      ),
      const SizedBox(height: 22),
      Text('我的模型', style: context.strong.copyWith(fontSize: 18)),
      const SizedBox(height: 6),
      Text('美元 / 百万 Tokens · 输入 / 输出 / 缓存读 / 写', style: context.small),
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
        Group([
          for (final id in g.ids)
            ListTile(
              onTap: () => edit(i, id),
              title: Text(id, style: context.strong),
              subtitle: Text(
                '${g.rates.containsKey(id) ? '手动' : '自动'} · ${pricesLine(g.rates[id] ?? p.find(id))}',
                style: context.small,
              ),
              trailing: const Icon(Icons.edit_rounded, size: 20),
            ),
        ]),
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
                Text(
                  '美元 / 百万 Tokens · 输入 / 输出 / 缓存读 / 写',
                  style: context.small,
                ),
                Expanded(
                  child: ids.isEmpty
                      ? const Center(child: Text('未找到该模型'))
                      : ListView.builder(
                          itemCount: ids.length,
                          itemBuilder: (_, i) => ListTile(
                            title: Text(ids[i]),
                            subtitle: Text(
                              pricesLine(data[ids[i]]),
                              style: context.small,
                            ),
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

class EffortPanel extends StatefulWidget {
  final Gateway g;
  const EffortPanel(this.g, {super.key});
  @override
  State<EffortPanel> createState() => _EffortState();
}

class _EffortState extends State<EffortPanel> {
  final levels = efforts.keys.toList();
  late int index = levels.indexOf(widget.g.effort);
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '恢复默认',
              onPressed: () => setState(() => index = 0),
              icon: const Icon(Icons.restart_alt_rounded),
            ),
            Expanded(
              child: Column(
                children: [
                  Text(
                    '推理强度 · ${efforts[levels[index]]}',
                    style: context.strong.copyWith(
                      fontSize: 18,
                      color: context.accent,
                    ),
                  ),
                  Text(
                    widget.g.model,
                    style: context.small,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton.filled(
              tooltip: '应用推理强度',
              onPressed: () => Navigator.pop(context, levels[index]),
              icon: const Icon(Icons.check_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 14,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 13),
            activeTrackColor: context.accent,
            inactiveTrackColor: context.line,
          ),
          child: Slider(
            min: 0,
            max: 6,
            divisions: 6,
            value: index.toDouble(),
            onChanged: (v) => setState(() => index = v.round()),
            semanticFormatterCallback: (v) => efforts[levels[v.round()]]!,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('默认', style: context.small),
              Text('超高', style: context.small),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text('拖动或点按选择，点右上角确认', style: context.small),
      ],
    ),
  );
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
      FilledButton(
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
