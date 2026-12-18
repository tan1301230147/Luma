import 'package:material_ui/material_ui.dart';
import '../../agent.dart';
import '../../action_glyph.dart';
import '../../meter.dart';
import 'model_dialog.dart';
import 'catalog_page.dart';
import 'probes.dart';
import '../../domain/provider/catalog.dart';

import '../../data.dart';
import '../../style.dart';
import '../settings/draft_guard.dart';

class Settings extends StatefulWidget {
  final Gateway value;
  final Ledger ledger;
  const Settings(this.value, this.ledger, {super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> with WidgetsBindingObserver {
  bool changed = false;
  void markEdited(String _) {
    if (!changed) setState(() => changed = true);
  }

  late final url = TextEditingController(text: widget.value.url),
      nickname = TextEditingController(text: widget.value.label),
      key = TextEditingController(text: widget.value.key);
  late String prompt = widget.value.prompt;
  late bool tools = widget.value.tools;
  late String protocol = widget.value.protocol;
  bool get responses => protocol == 'responses';
  late final options = {...widget.value.modelOptions};
  late final favorites = [...widget.value.favorites];
  late final recent = [...widget.value.recent];
  final catalog = ModelCatalog();
  String get endpoint => switch (protocol) {
    'anthropic' => '/messages',
    'gemini' => '/models/模型ID:streamGenerateContent',
    'responses' => '/responses',
    _ => '/chat/completions',
  };
  String displayName(String name) => switch (name) {
    'Anthropic' => 'Claude · Anthropic',
    'Gemini' => 'Gemini · Google',
    _ => name,
  };

  late String selected = widget.value.defaultId,
      provider = widget.value.provider;
  late final ids = [...widget.value.ids];
  late final reasoning = {...widget.value.reasoning};
  late final levels = {...widget.value.levels};
  late final apiTools = [...widget.value.apiTools];
  late final rates = {...widget.value.rates};
  Future<void> changeProvider(String? v) async {
    if (v == null || v == provider) return;
    if ((key.text.isNotEmpty || rates.isNotEmpty || ids.isNotEmpty) &&
        !await confirm(
          context,
          '更换供应商？',
          '将重设当前表单的地址、密钥和模型列表。返回不保存即可撤销。如要保留原配置，请返回列表并选择「添加供应商」。',
          '切换',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      changed = true;
      provider = v;
      key.clear();
      url.text = services[v]!;
      rates.clear();
      reasoning.clear();
      nickname.clear();
      levels.clear();
      apiTools
        ..clear()
        ..add('web_search');
      hidden = true;
      tools = true;
      prompt = '';
      protocol = defaultProtocol(v);
      options.clear();
      favorites.clear();
      recent.clear();
      ids
        ..clear()
        ..addAll(presetModels[v] ?? const []);
      selected = ids.isEmpty ? '' : ids.first;
    });
  }

  void changeProtocol(String value) {
    setState(() {
      changed = true;
      protocol = value;
      for (final id in ids) {
        final profile = ModelProfile(provider, id, responses, protocol);
        final old = options[id];
        if (old != null) {
          options[id] = old.edit({
            'availableTools': old.availableTools
                ?.where(profile.availableTools.contains)
                .toList(),
            'enabledTools': old.enabledTools
                ?.where(profile.availableTools.contains)
                .toList(),
          });
        }
        final saved = levels[id];
        if (saved != null) {
          final allowed = profile.supported.where(saved.contains).toList();
          if (allowed.isEmpty) {
            levels.remove(id);
          } else {
            levels[id] = allowed;
          }
        }
        if (!profile.supported.contains(reasoning[id])) reasoning.remove(id);
      }
    });
  }

  void forget(String id) {
    rates.remove(id);
    options.remove(id);
    favorites.remove(id);
    recent.remove(id);
    reasoning.remove(id);
    levels.remove(id);
  }

  Future<void> removeModel(String id) async {
    if (!await confirm(context, '删除模型？', '将移除 $id 的设置和手动价格，历史用量保持不变。', '删除') ||
        !mounted) {
      return;
    }
    setState(() {
      changed = true;
      ids.remove(id);
      forget(id);
      if (selected == id) selected = ids.firstOrNull ?? '';
    });
  }

  Future<void> editModel([String? id]) async {
    final result = await showDialog<ModelEdit>(
      context: context,
      builder: (_) => ModelDialog(current, id),
    );
    if (result == null || !mounted) return;
    setState(() {
      changed = true;
      final next = result.id;
      if (id == null) {
        ids.add(next);
      } else if (id != next) {
        ids[ids.indexOf(id)] = next;
        final oldPrice = rates[id];
        if (favorites.contains(id)) favorites[favorites.indexOf(id)] = next;
        if (recent.contains(id)) recent[recent.indexOf(id)] = next;
        forget(id);
        if (oldPrice != null) rates[next] = oldPrice;
      }
      if (selected.isEmpty || selected == id) selected = next;
      if (result.options.toJson().isNotEmpty) {
        options[next] = result.options;
      } else {
        options.remove(next);
      }
      if (result.levels.isNotEmpty) {
        reasoning[next] = result.effort;
        levels[next] = result.levels;
      } else {
        levels.remove(next);
        reasoning.remove(next);
      }
    });
  }

  bool hidden = true, busy = false;

  final form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!hidden && state != AppLifecycleState.resumed) {
      setState(() => hidden = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    catalog.close();
    for (final c in [url, nickname, key]) {
      c.dispose();
    }
    super.dispose();
  }

  Gateway get current => Gateway(
    id: widget.value.id,
    protocol: protocol,
    modelOptions: options,
    favorites: favorites,
    recent: recent,
    url: cleanUrl(url.text),
    model: selected,
    models: ids,
    provider: provider,
    label: nickname.text.trim(),
    rates: rates,
    reasoning: reasoning,
    key: key.text.trim(),
    prompt: prompt,
    preferred: selected,
    levels: levels,
    apiTools: apiTools,
    responses: responses,
    tools: tools,
  );
  Future<void> submit({bool discover = false, bool test = false}) async {
    FocusScope.of(context).unfocus();
    if (busy || !form.currentState!.validate()) return;
    final g = current;
    final invalid = checkUrl(g.url);
    if (invalid != null) {
      toast(context, invalid);
      return;
    }
    if (!discover && ids.isEmpty) {
      toast(context, '请先添加模型');
      return;
    }
    if ((test || discover) && !g.hasCredentials) {
      toast(context, '请填写 API Key');
      return;
    }
    if (widget.value.key.isNotEmpty &&
        g.key == widget.value.key &&
        widget.value.url != g.url) {
      if (!await confirm(
            context,
            '确认更换供应商',
            '将把原来的密钥发送到 ${g.url}，请确认该地址可信。',
            '确认使用',
          ) ||
          !mounted) {
        return;
      }
    }
    if (!test && !discover) {
      Navigator.pop(context, g);
      return;
    }
    if (test) {
      await panel<void>(context, ProbePanel(g, widget.ledger));
      return;
    }
    setState(() => busy = true);
    try {
      final entries = await catalog.fetch(g);
      if (!mounted) return;
      setState(() => busy = false);
      final additions = await Navigator.push<Map<String, ModelOptions>>(
        context,
        MaterialPageRoute(builder: (_) => CatalogPage(entries, ids.toSet())),
      );
      if (!mounted || additions == null) return;
      final count = appendModels(ids, options, additions);
      if (count > 0) changed = true;
      if (selected.isEmpty) selected = ids.firstOrNull ?? '';
      toast(context, '已添加 $count 个模型，保存配置后生效');
    } catch (e) {
      if (mounted) {
        toast(
          context,
          e is FormatException ? '未能读取模型列表，请核对协议或手动添加模型' : describe(e),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget protocolChoice() {
    final allowed = <String>{
      if (provider == '自定义')
        ...protocolNames.keys
      else if (provider == 'Anthropic' || provider == 'Gemini')
        defaultProtocol(provider)
      else ...[
        'chat',
        if (offersResponses(provider)) 'responses',
      ],
      protocol,
    };
    if (allowed.length == 1) {
      return Text(protocolNames[protocol]!, style: context.strong);
    }
    return Material(
      color: context.card,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        title: Text(protocolNames[protocol]!),
        trailing: const Icon(Icons.expand_more_rounded),
        onTap: busy
            ? null
            : () async {
                final selected = await pickOne(
                  context,
                  '接口协议',
                  allowed.map((id) => protocolNames[id]!),
                  protocolNames[protocol]!,
                );
                if (selected != null && mounted) {
                  changeProtocol(
                    allowed.firstWhere((id) => protocolNames[id] == selected),
                  );
                }
              },
      ),
    );
  }

  Widget label(String s) => Padding(
    padding: const EdgeInsets.only(top: 19, bottom: 8),
    child: Text(s, style: context.strong.copyWith(fontSize: 14)),
  );
  @override
  Widget build(BuildContext context) => DraftGuard(
    changed: changed,
    busy: false,
    child: Scaffold(
      appBar: AppBar(title: const Text('供应商配置')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 46),
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: context.mist,
                      borderRadius: BorderRadius.circular(19),
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, color: context.accent),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '密钥和对话以明文保存在本机。请只连接可信的供应商。',
                            style: TextStyle(
                              color: context.accent,
                              height: 1.55,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  label('模型供应商'),
                  Material(
                    color: context.card,
                    borderRadius: BorderRadius.circular(16),
                    child: ListTile(
                      leading: Brand(provider),
                      title: Text(displayName(provider)),
                      trailing: const Icon(Icons.expand_more_rounded),
                      onTap: busy
                          ? null
                          : () async {
                              final v = await pickOne(
                                context,
                                '模型供应商',
                                services.keys.map(displayName),
                                displayName(provider),
                                logos: true,
                              );
                              if (mounted && v != null) {
                                await changeProvider(
                                  services.keys.firstWhere(
                                    (id) => displayName(id) == v,
                                  ),
                                );
                              }
                            },
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: nickname,
                    onChanged: markEdited,
                    enabled: !busy,
                    decoration: const InputDecoration(hintText: '供应商备注（选填）'),
                  ),
                  label('接口协议'),
                  protocolChoice(),
                  if (!responses &&
                      current.active.openAI &&
                      !current.active.searchOnly)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        '使用联网搜索或 Astra 持续模式，请切换到 Responses 并确认供应商支持。',
                        style: context.small,
                      ),
                    ),
                  label('供应商地址 · Base URL'),
                  TextFormField(
                    controller: url,
                    onChanged: markEdited,
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    validator: checkUrl,
                    decoration: InputDecoration(
                      hintText: 'https://example.com/v1',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '自动追加 $endpoint，请保留版本路径。',
                      style: context.small,
                    ),
                  ),
                  label('API Key'),
                  TextFormField(
                    controller: key,
                    onChanged: markEdited,
                    enabled: !busy,
                    obscureText: hidden,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      hintText: '无鉴权的供应商可留空',
                      suffixIcon: IconButton(
                        tooltip: hidden ? '显示密钥' : '隐藏密钥',
                        icon: Icon(
                          hidden
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(() => hidden = !hidden),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('模型', style: context.strong.copyWith(fontSize: 16)),
                      TextButton.icon(
                        onPressed: busy ? null : () => submit(discover: true),
                        icon: busy
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_download_outlined),
                        label: const Text('拉取模型'),
                      ),
                      TextButton.icon(
                        onPressed: busy ? null : () => editModel(),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('添加模型'),
                      ),
                    ],
                  ),
                  if (ids.isNotEmpty)
                    _ModelList(
                      key: ValueKey(provider),
                      value: current,
                      busy: busy,
                      onSelect: (id) => setState(() {
                        if (id != selected) changed = true;
                        selected = id;
                      }),
                      onEdit: editModel,
                      onDelete: removeModel,
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      ids.isEmpty
                          ? '请添加至少一个模型'
                          : '点选默认模型，用于新对话和测试。点调节图标设置预算、推理和工具。',
                      style: context.small,
                    ),
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact =
                          MediaQuery.textScalerOf(context).scale(260) >
                          constraints.maxWidth;
                      final test = OutlinedButton(
                        onPressed: busy || ids.isEmpty
                            ? null
                            : () => submit(test: true),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 52),
                        ),
                        child: const Text('能力测试'),
                      );
                      final save = FilledButton(
                        onPressed: busy ? null : () => submit(),
                        child: const Text('保存配置'),
                      );
                      return compact
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [test, const SizedBox(height: 8), save],
                            )
                          : Row(
                              children: [
                                Expanded(child: test),
                                const SizedBox(width: 12),
                                Expanded(child: save),
                              ],
                            );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ModelList extends StatefulWidget {
  final Gateway value;
  final bool busy;
  final ValueChanged<String> onSelect, onEdit, onDelete;
  const _ModelList({
    super.key,
    required this.value,
    required this.busy,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  static const pageSize = 15;
  int visible = pageSize;
  String query = '';

  Widget row(String id) {
    final g = widget.value;
    final active = g.defaultId == id;
    final effort = g.initial(id);
    return Material(
      color: active ? context.mist : Colors.transparent,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              selected: active,
              label: '设为默认模型',
              child: InkWell(
                onTap: widget.busy ? null : () => widget.onSelect(id),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 0, 14),
                  child: Row(
                    children: [
                      Icon(
                        active
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        size: 21,
                        color: active ? context.accent : context.secondary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              id,
                              style: context.strong,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (active) '默认模型',
                                if (effort.isNotEmpty)
                                  '推理 · ${efforts[effort]}'
                                else
                                  '未设置推理',
                              ].join('  ·  '),
                              style: context.small,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '编辑模型 $id',
            onPressed: widget.busy ? null : () => widget.onEdit(id),
            icon: const Icon(Icons.tune_rounded, size: 21),
          ),
          IconButton(
            tooltip: '删除模型 $id',
            onPressed: widget.busy ? null : () => widget.onDelete(id),
            icon: ActionIcon(
              ActionGlyph.trash,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ids = widget.value.ids;
    final search = ids.length > pageSize;
    final matches = search
        ? ids.where((id) => id.toLowerCase().contains(query)).toList()
        : ids;
    return Group([
      if (search)
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            enabled: !widget.busy,
            decoration: InputDecoration(
              labelText: '查找已添加的 ${ids.length} 个模型',
              prefixIcon: const Icon(Icons.search_rounded),
            ),
            onChanged: (v) => setState(() {
              query = v.trim().toLowerCase();
              visible = pageSize;
            }),
          ),
        ),
      if (matches.isEmpty)
        const Padding(padding: EdgeInsets.all(16), child: Text('未找到匹配的模型')),
      for (final id in matches.take(visible)) row(id),
      if (matches.length > visible)
        TextButton(
          onPressed: () => setState(() => visible += pageSize),
          child: Text('显示更多（还有 ${matches.length - visible} 个）'),
        ),
    ]);
  }
}
