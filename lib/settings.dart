import 'package:material_ui/material_ui.dart';
import 'agent.dart';
import 'action_glyph.dart';
import 'meter.dart';
import 'models.dart';

import 'data.dart';
import 'style.dart';

class Settings extends StatefulWidget {
  final Gateway value;
  final Ledger ledger;
  const Settings(this.value, this.ledger, {super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  late final url = TextEditingController(text: widget.value.url),
      nickname = TextEditingController(text: widget.value.label),
      key = TextEditingController(text: widget.value.key);
  late String prompt = widget.value.prompt;
  late bool responses = widget.value.responses, tools = widget.value.tools;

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
      responses = v == 'OpenAI';
      ids
        ..clear()
        ..addAll(presetModels[v] ?? const []);
      selected = ids.isEmpty ? '' : ids.first;
    });
  }

  void changeProtocol(bool value) {
    setState(() {
      responses = value;
      for (final id in ids) {
        final profile = ModelProfile(provider, id, value);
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
    reasoning.remove(id);
    levels.remove(id);
  }

  Future<void> removeModel(String id) async {
    if (!await confirm(context, '删除模型？', '将移除 $id 的设置和手动价格，历史用量保持不变。', '删除') ||
        !mounted) {
      return;
    }
    setState(() {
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
      final next = result.id;
      if (id == null) {
        ids.add(next);
      } else if (id != next) {
        ids[ids.indexOf(id)] = next;
        final oldPrice = rates[id];
        forget(id);
        if (oldPrice != null) rates[next] = oldPrice;
      }
      if (selected.isEmpty || selected == id) selected = next;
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
  Agent? tester;
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    tester?.stop();
    for (final c in [url, nickname, key]) {
      c.dispose();
    }
    super.dispose();
  }

  Gateway get current => Gateway(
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
  Future<void> submit(bool test) async {
    FocusScope.of(context).unfocus();
    if (busy || !form.currentState!.validate()) return;
    if (ids.isEmpty) {
      toast(context, '请先添加模型');
      return;
    }
    final g = current;
    if (test && !g.ready) {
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
    setState(() => busy = true);
    try {
      if (test) {
        tester = Agent(widget.ledger);
        await tester!.run(
          g,
          [
            {'role': 'user', 'content': 'Reply with OK.'},
          ],
          (_) {},
          (_) {},
          test: true,
        );
        if (mounted) toast(context, '连接成功，已收到模型回复');
      } else {
        if (mounted) Navigator.pop(context, g);
      }
    } catch (e) {
      if (mounted) toast(context, test ? describe(e) : '保存失败，请检查设备存储');
    } finally {
      tester = null;
      if (mounted) setState(() => busy = false);
    }
  }

  Widget label(String s) => Padding(
    padding: const EdgeInsets.only(top: 19, bottom: 8),
    child: Text(s, style: context.strong.copyWith(fontSize: 14)),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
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
                    title: Text(provider),
                    trailing: const Icon(Icons.expand_more_rounded),
                    onTap: busy
                        ? null
                        : () async {
                            final v = await pickOne(
                              context,
                              '模型供应商',
                              services.keys,
                              provider,
                              logos: true,
                            );
                            if (mounted) await changeProvider(v);
                          },
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: nickname,
                  enabled: !busy,
                  decoration: const InputDecoration(hintText: '供应商备注（选填）'),
                ),
                label('接口协议'),
                if (!offersResponses(provider) && !responses)
                  Text('Chat Completions', style: context.small)
                else
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text(
                          'Chat Completions',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      ButtonSegment(value: true, label: Text('Responses')),
                    ],
                    showSelectedIcon: false,
                    selected: {responses},
                    onSelectionChanged: busy
                        ? null
                        : (v) => changeProtocol(v.first),
                  ),
                if (!responses &&
                    ModelProfile(provider, selected, responses).openAI &&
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
                    '自动追加 ${responses ? '/responses' : '/chat/completions'}，请保留版本路径。',
                    style: context.small,
                  ),
                ),
                label('API Key'),
                TextFormField(
                  controller: key,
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '模型',
                        style: context.strong.copyWith(fontSize: 16),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: busy ? null : () => editModel(),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('添加模型'),
                    ),
                  ],
                ),
                if (ids.isNotEmpty)
                  Group([
                    for (final id in ids)
                      Material(
                        color: selected == id
                            ? context.mist
                            : Colors.transparent,
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: busy
                                    ? null
                                    : () => setState(() => selected = id),
                                child: Semantics(
                                  selected: selected == id,
                                  button: true,
                                  label: '设为默认模型',
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      14,
                                      0,
                                      14,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          selected == id
                                              ? Icons.check_circle_rounded
                                              : Icons.circle_outlined,
                                          size: 21,
                                          color: selected == id
                                              ? context.accent
                                              : context.secondary,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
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
                                                  if (selected == id) '默认模型',
                                                  if (current
                                                      .initial(id)
                                                      .isNotEmpty)
                                                    '推理 · ${efforts[current.initial(id)]}'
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
                              onPressed: busy ? null : () => editModel(id),
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(48),
                              ),
                              icon: const Icon(Icons.tune_rounded, size: 21),
                            ),
                            IconButton(
                              tooltip: '删除模型 $id',
                              onPressed: busy ? null : () => removeModel(id),
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(48),
                              ),
                              icon: ActionIcon(
                                ActionGlyph.trash,
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ]),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    ids.isEmpty
                        ? '请添加至少一个模型'
                        : '点选默认模型，用于新对话和测试连接。点调节图标设置推理档位。',
                    style: context.small,
                  ),
                ),
                SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy ? null : () => submit(true),
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(0, 52),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(17),
                          ),
                        ),
                        child: busy
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text('测试连接'),
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: busy ? null : () => submit(false),
                        child: Text('保存配置'),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 10),
                Text(
                  '测试会发出一条简短请求，可能产生 API 费用。',
                  style: context.small,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
