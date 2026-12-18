import 'dart:io';
import 'config_page.dart';
import 'theme_page.dart';
import 'package:material_ui/material_ui.dart';
import 'data.dart';
import 'style.dart';
import 'project_links.dart';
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
                    '系统提示词、联网搜索与工具',
                    () => AssistantSettings(widget.read, widget.commit),
                  ),
                ]),
                heading('模型与服务'),
                Group([
                  entry(
                    Icons.dns_rounded,
                    '供应商',
                    '连接与协议 · ${b.items.fold<int>(0, (a, g) => a + g.ids.length)} 个模型',
                    () => Providers(widget.read, widget.configure),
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
                    '版本 1.4.0',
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
        '1.4.0  ·  ${Platform.operatingSystem}',
        style: context.small,
      ),
    ),
    const SizedBox(height: 20),
    Group([
      for (final link in ProjectLink.values)
        ListTile(
          leading: Icon(link.icon),
          title: Text(link.label),
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () => openProject(context, link),
        ),
    ]),
    const SizedBox(height: 20),
    for (final item in [
      ('随身的 AI 助手', '连接你选择的模型服务，随时讨论问题、阅读长文和代码。你可以在对话中切换模型、调整推理强度，并按请求核对用量。'),
      (
        '数据与隐私',
        '密钥、历史和请求明细以明文 JSON 保存在本机，请保护配置文件。对话上下文和工具结果会发送至你配置的供应商。请备份重要数据。',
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
      controller = TextEditingController(text: g.instructions);
  late final enabled = g.apiTools.toSet();
  late bool tools = g.tools;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReadingPage('助手', [
    Text('${g.name}  ·  ${g.model}', style: context.small),
    const SizedBox(height: 12),
    Row(
      children: [
        Expanded(
          child: Text('系统提示词', style: context.strong.copyWith(fontSize: 16)),
        ),
        TextButton(
          onPressed: () => controller.text = defaultPrompt,
          child: const Text('恢复原文'),
        ),
      ],
    ),
    TextField(
      controller: controller,
      minLines: 4,
      maxLines: 10,
      textAlignVertical: TextAlignVertical.top,
      decoration: const InputDecoration(
        hintText: '留空使用 Luma 的系统提示词',
        contentPadding: EdgeInsets.all(16),
      ),
    ),
    const SizedBox(height: 22),
    Text('API 工具', style: context.strong.copyWith(fontSize: 16)),
    const SizedBox(height: 8),
    if (g.active.availableTools.isEmpty)
      Text(
        g.active.openAI && !g.responses
            ? '普通 Chat 模型不支持内置搜索，请在供应商配置中选择 Responses。'
            : '该模型与协议暂无可用的内置工具。',
        style: context.small,
      )
    else ...[
      Group([
        for (final tool in g.active.availableTools)
          SwitchListTile(
            title: Text(toolLabels[tool]!),
            subtitle: Text(switch (tool) {
              'web_search' =>
                g.kimiSearch ? '由模型按需调用 Kimi 搜索 Pro' : '让模型按需查询实时信息',
              'web_fetch' => '由供应商读取网页内容',
              _ => '在供应商的沙箱中运行 Python',
            }, style: context.small),
            value: enabled.contains(tool),
            onChanged: (v) => setState(() {
              if (v) {
                enabled.add(tool);
              } else {
                enabled.remove(tool);
              }
            }),
          ),
      ]),
      const SizedBox(height: 8),
      Text('开关对当前供应商生效，仅列出此模型和协议已适配的工具。调用可能另外收费。', style: context.small),
    ],
    const SizedBox(height: 16),
    Group([
      SwitchListTile(
        title: const Text('允许本地工具'),
        subtitle: Text(
          g.provider == 'DeepSeek' &&
                  g.active.id == 'deepseek-flash' &&
                  enabled.any(g.active.availableTools.contains)
              ? '使用网页工具时暂停本地工具'
              : '计算器和设备时间，结果会返回模型',
          style: context.small,
        ),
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
              'apiTools': enabled.toList(),
            }),
          ),
        );
        if (context.mounted) Navigator.pop(context);
      },
      child: const Text('保存'),
    ),
  ]);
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
        label: const Text('添加供应商'),
      ),
    ]);
  }
}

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
          status ?? '从 GitHub 同步参考价，保留手动价格和历史费用。',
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
                          itemBuilder: (_, i) => ListTile(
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

class EffortPanel extends StatefulWidget {
  final Gateway g;
  final String? selected;
  const EffortPanel(this.g, {this.selected, super.key});
  @override
  State<EffortPanel> createState() => _EffortState();
}

class _EffortState extends State<EffortPanel> {
  late final levels = widget.g.choices(widget.g.model);
  late int index = levels.indexOf(widget.selected ?? widget.g.effort);
  @override
  Widget build(BuildContext context) {
    if (levels.isEmpty) return const SizedBox.shrink();
    final level = levels[index];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('推理强度', style: context.strong.copyWith(fontSize: 20)),
          const SizedBox(height: 4),
          Text(widget.g.model, style: context.small),
          const SizedBox(height: 12),
          if (levels.length > 1)
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 22,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 15),
                activeTrackColor: context.accent,
                inactiveTrackColor: context.line,
              ),
              child: Slider(
                min: 0,
                max: (levels.length - 1).toDouble(),
                divisions: levels.length - 1,
                value: index.toDouble(),
                onChanged: (v) => setState(() => index = v.round()),
                semanticFormatterCallback: (v) => efforts[levels[v.round()]]!,
              ),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 4,
            children: [
              for (final (i, v) in levels.indexed)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: index == i
                        ? context.accent
                        : context.secondary,
                    backgroundColor: index == i ? context.mist : null,
                  ),
                  onPressed: () => setState(() => index = i),
                  child: Text(efforts[v]!),
                ),
            ],
          ),
          if (level == 'persistent')
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '启用服务端时钟，最长 24 小时。请保持连接，可能产生较高费用。',
                style: context.small,
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => setState(
                    () => index = levels.indexOf(
                      widget.g.initial(widget.g.model),
                    ),
                  ),
                  child: const Text('恢复设置'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => Navigator.pop(context, level),
                  child: Text('应用 · ${efforts[level]}'),
                ),
              ),
            ],
          ),
        ],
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
