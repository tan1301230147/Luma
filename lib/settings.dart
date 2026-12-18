import 'package:material_ui/material_ui.dart';
import 'agent.dart';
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
      key = TextEditingController(text: widget.value.key),
      prompt = TextEditingController(text: widget.value.prompt);
  late bool responses = widget.value.responses, tools = widget.value.tools;

  late String selected = widget.value.model, provider = widget.value.provider;
  late final ids = [...widget.value.ids];
  late final reasoning = {...widget.value.reasoning};
  late final rates = {...widget.value.rates};
  Future<void> changeProvider(String? v) async {
    if (v == null || v == provider) return;
    if ((key.text.isNotEmpty || rates.isNotEmpty || ids.isNotEmpty) &&
        !await confirm(
          context,
          '更换供应商？',
          '将重设当前表单的地址、密钥和模型列表。返回不保存即可撤销。若需保留多个供应商，请从供应商列表添加网关。',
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
      responses = false;
      ids.clear();
      if (v == 'OpenAI') ids.addAll(const Gateway().ids);
      selected = ids.isEmpty ? '' : ids.first;
    });
  }

  Future<void> editModel([String? id]) async {
    final result = await showDialog<(String, List<double>?)>(
      context: context,
      builder: (_) => ModelDialog(id, rates[id], ids),
    );
    if (result == null || !mounted || id == result.$1) return;
    setState(() {
      if (id == null) {
        ids.add(result.$1);
      } else {
        ids[ids.indexOf(id)] = result.$1;
        rates.remove(id);
        final saved = reasoning.remove(id);
        if (saved != null) reasoning[result.$1] = saved;
      }
      if (id == null || id == selected) selected = result.$1;
      if (result.$2 != null) rates[result.$1] = result.$2!;
    });
  }

  bool hidden = true, busy = false;
  Agent? tester;
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    tester?.stop();
    for (final c in [url, nickname, key, prompt]) {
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
    prompt: prompt.text.trim(),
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
            '确认更换网关',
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
    appBar: AppBar(
      title: Text('供应商配置'),
      actions: [
        TextButton(
          onPressed: busy ? null : () => submit(false),
          child: Text('保存'),
        ),
      ],
    ),
    body: SafeArea(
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
                      '手机直连你指定的网关。密钥与历史记录加密保存在本机。',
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
              decoration: const InputDecoration(hintText: '网关备注（选填）'),
            ),
            label('接口协议'),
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
                  : (v) => setState(() => responses = v.first),
            ),
            label('网关地址 · Base URL'),
            TextFormField(
              controller: url,
              enabled: !busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: checkUrl,
              decoration: InputDecoration(hintText: 'https://example.com/v1'),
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
                hintText: '无鉴权的网关可留空',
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
            if (ids.isEmpty)
              OutlinedButton.icon(
                onPressed: busy ? null : () => editModel(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('添加首个模型'),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('测试模型 · $selected', style: context.small),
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
                            child: CircularProgressIndicator(strokeWidth: 2),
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
  );
}
