import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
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
  final Future<bool> Function(Gateway)? onStart;
  const Settings(this.value, this.ledger, {this.onStart, super.key});
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> with WidgetsBindingObserver {
  bool changed = false;
  bool get first => widget.onStart != null;
  String? catalogError;
  late String boundKey = widget.value.key.trim();
  late String keyAddress = cleanUrl(widget.value.url);
  final manual = TextEditingController();
  bool get manualEntry => first && ids.isEmpty;
  String get model => manualEntry ? manual.text.trim() : selected;

  void markEdited(String _) {
    if (!changed || catalogError != null) {
      setState(() {
        changed = true;
        catalogError = null;
      });
    }
  }

  void editKey(String value) {
    final next = value.trim();
    if (next != boundKey) {
      boundKey = next;
      keyAddress = cleanUrl(
        next == widget.value.key.trim() ? widget.value.url : url.text,
      );
    }
    markEdited(value);
  }

  late final url = TextEditingController(text: widget.value.url),
      nickname = TextEditingController(text: widget.value.label),
      key = TextEditingController(text: widget.value.key);
  late String prompt = widget.value.prompt;
  late String protocol = widget.value.protocol;
  late String openAIProtocol = widget.value.responses ? 'responses' : 'chat';
  bool protocolEdited = false;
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
  String displayName(String name) => name == 'Anthropic' ? 'Claude' : name;

  late String selected = widget.value.defaultId,
      provider = widget.value.provider;
  late final ids = [...widget.value.ids];
  late final reasoning = {...widget.value.reasoning};
  // Keep the displayed fallback stable when adding other levels while
  // the chosen default is unavailable (e.g. persistent outside Responses).
  final fallbackReasoning = <String, String>{};
  late final levels = {...widget.value.levels};
  late final rates = {...widget.value.rates};
  Future<void> changeProvider(String? v) async {
    if (v == null || v == provider) return;
    // Applying assistant defaults rebuilds the initial Gateway. Only skip
    // confirmation when every field still matches the empty placeholder.
    final untouched =
        first &&
        !changed &&
        jsonEncode(widget.value.toJson()) ==
            jsonEncode(const Gateway().toJson());
    if (!untouched &&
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
      boundKey = '';
      manual.clear();
      catalogError = null;
      url.text = services[v]!;
      rates.clear();
      reasoning.clear();
      fallbackReasoning.clear();
      nickname.clear();
      levels.clear();
      hidden = true;
      prompt = '';
      protocol = defaultProtocol(v);
      openAIProtocol = responses ? 'responses' : 'chat';
      protocolEdited = false;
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
    if (value == protocol) return;
    setState(() {
      changed = true;
      catalogError = null;
      protocol = value;
      protocolEdited = true;
      if (value == 'chat' || value == 'responses') openAIProtocol = value;
    });
  }

  void forget(String id) {
    rates.remove(id);
    options.remove(id);
    favorites.remove(id);
    recent.remove(id);
    reasoning.remove(id);
    fallbackReasoning.remove(id);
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
    final before = current;
    final result = await Navigator.push<ModelEdit>(
      context,
      MaterialPageRoute(builder: (_) => ModelEditor(before, id)),
    );
    if (result == null || !mounted) return;
    setState(() {
      changed = true;
      catalogError = null;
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
      applyModel(result, before, retainHidden: protocolEdited && next == id);
    });
  }

  void applyModel(
    ModelEdit edit,
    Gateway before, {
    required bool retainHidden,
  }) {
    final id = edit.id;
    final profile = before.profile(id);
    // An editor only sees choices supported by the current protocol. Merge
    // those choices into the draft without losing suspended ones or their order.
    List<String> merge(
      List<String>? old,
      List<String> shown,
      List<String> selected,
    ) => {
      if (retainHidden && old != null)
        for (final value in old)
          if (!shown.contains(value) || selected.contains(value)) value,
      ...selected,
    }.toList();

    var updated = edit.options;
    final tools = updated.enabledTools;
    if (retainHidden && tools != null) {
      updated = updated.edit({
        'enabledTools': merge(
          options[id]?.enabledTools,
          profile.availableTools,
          tools,
        ),
      });
    }
    if (updated.toJson().isNotEmpty) {
      options[id] = updated;
    } else {
      options.remove(id);
    }
    // A fallback shown in place of a hidden default is not a user edit.
    final sameDefault = retainHidden && edit.effort == before.initial(id);
    if (sameDefault && listEquals(edit.levels, before.choices(id))) {
      return;
    }
    fallbackReasoning.remove(id);
    if (edit.levels.isNotEmpty) {
      final merged = merge(levels[id], profile.supported, edit.levels);
      levels[id] = merged;
      if (sameDefault &&
          merged.contains(reasoning[id]) &&
          reasoning[id] != edit.effort) {
        fallbackReasoning[id] = edit.effort;
      } else {
        reasoning[id] = edit.effort;
      }
    } else {
      levels.remove(id);
      reasoning.remove(id);
    }
  }

  bool get suggestResponses {
    final profile = ModelProfile(provider, model, responses, protocol);
    return !responses && profile.openAI && !profile.searchOnly;
  }

  bool hidden = true, fetching = false, saving = false;
  bool get busy => fetching || saving;
  bool needModel = false, needKey = false;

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
    for (final c in [url, nickname, key, manual]) {
      c.dispose();
    }
    super.dispose();
  }

  Gateway get current {
    // The list, editor, probes and save all see the same compatible choices.
    // Keep the raw draft separate so a temporary switch can be undone.
    final modelOptions = protocolEdited ? {...options} : options;
    final allowedLevels = protocolEdited ? {...levels} : levels;
    final allowedReasoning = protocolEdited ? {...reasoning} : reasoning;
    if (protocolEdited) {
      for (final id in {...options.keys, ...levels.keys, ...reasoning.keys}) {
        final profile = ModelProfile(provider, id, responses, protocol);
        final old = options[id];
        if (old != null && old.enabledTools != null) {
          final available = profile.availableTools;
          modelOptions[id] = old.edit({
            'enabledTools': old.enabledTools!
                .where(available.contains)
                .toList(),
          });
        }
        final saved = levels[id];
        if (saved == null && !reasoning.containsKey(id)) continue;
        final supported = profile.supported;
        if (saved != null) {
          final allowed = saved.where(supported.contains).toList();
          if (allowed.isEmpty) {
            allowedLevels.remove(id);
          } else {
            allowedLevels[id] = allowed;
          }
        }
        if (!supported.contains(reasoning[id])) {
          final fallback = fallbackReasoning[id];
          if (fallback != null &&
              allowedLevels[id]?.contains(fallback) == true) {
            allowedReasoning[id] = fallback;
          } else {
            allowedReasoning.remove(id);
          }
        }
      }
    }
    return Gateway(
      id: widget.value.id,
      protocol: protocol,
      modelOptions: modelOptions,
      favorites: favorites,
      recent: recent,
      url: cleanUrl(url.text),
      model: model,
      models: manualEntry ? [model] : ids,
      provider: provider,
      label: nickname.text.trim(),
      rates: rates,
      reasoning: allowedReasoning,
      key: key.text.trim(),
      prompt: prompt,
      preferred: model,
      levels: allowedLevels,
      responses: responses,
    );
  }

  Future<void> submit({bool discover = false, bool test = false}) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    needModel = !discover;
    needKey = first || test || discover;
    final errors = form.currentState!.validateGranularly();
    if (errors.isNotEmpty) {
      final target = errors.first.context;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (target.mounted) Scrollable.ensureVisible(target, alignment: .25);
      });
      return;
    }
    final g = current;
    if (!discover && g.model.isEmpty) {
      toast(context, '请先添加模型');
      return;
    }
    if (g.key.isNotEmpty && keyAddress != g.url) {
      if (!await confirm(
            context,
            '确认更换供应商',
            '继续后，原密钥将用于 ${g.url}。请确认该地址可信。',
            '确认使用',
          ) ||
          !mounted) {
        return;
      }
    }
    if (!test && !discover) {
      try {
        final validated = parseConfig(Book([g]).toJson()).active;
        final start = widget.onStart;
        if (start == null) {
          Navigator.pop(context, validated);
          return;
        }
        setState(() => saving = true);
        final applied = await start(validated);
        if (!mounted) return;
        if (applied) Navigator.pop(context);
      } on FormatException catch (e) {
        if (mounted) toast(context, e.message);
      } finally {
        if (mounted && saving) setState(() => saving = false);
      }
      return;
    }
    if (test) {
      await panel<void>(context, ProbePanel(g, widget.ledger));
      return;
    }
    setState(() {
      fetching = true;
      catalogError = null;
    });
    try {
      final entries = await catalog.fetch(g);
      if (!mounted) return;
      setState(() => fetching = false);
      final additions = await Navigator.push<Map<String, ModelOptions>>(
        context,
        MaterialPageRoute(builder: (_) => CatalogPage(entries, ids.toSet())),
      );
      if (!mounted || additions == null) return;
      final count = appendModels(ids, options, additions);
      if (count > 0) changed = true;
      if (manual.text.trim().isNotEmpty && count > 0) {
        selected = manual.text.trim();
        if (!ids.contains(selected)) ids.insert(0, selected);
        manual.clear();
      }
      if (selected.isEmpty) selected = ids.firstOrNull ?? '';
      toast(context, '已添加 $count 个模型，保存配置后生效');
    } catch (e) {
      if (mounted) {
        catalogError = e is FormatException ? '请核对接口协议' : describe(e);
      }
    } finally {
      if (mounted) setState(() => fetching = false);
    }
  }

  Widget protocolFamily() {
    final families = {
      'OpenAI': openAIProtocol,
      'Claude': 'anthropic',
      'Gemini': 'gemini',
    };
    return Wrap(
      spacing: 8,
      children: [
        for (final entry in families.entries)
          ChoiceChip(
            label: Text(entry.key),
            selected: protocol == entry.value,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
            onSelected: busy ? null : (_) => changeProtocol(entry.value),
          ),
      ],
    );
  }

  Widget protocolChoice() {
    final allowed = <String>{
      if (provider == 'Anthropic' || provider == 'Gemini')
        defaultProtocol(provider)
      else if (provider != '自定义' || protocol == openAIProtocol) ...[
        'chat',
        if (offersResponses(provider)) 'responses',
      ],
      // An imported protocol can differ from today's preset.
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
    busy: saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('供应商配置')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: form,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 46),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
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
                              '密钥和对话明文保存在本机。普通对话默认保留请求和响应记录 7 天，可在对话选项中关闭。发送时，供应商会收到问题、上下文和附件，可能产生费用。',
                              style: TextStyle(
                                color: context.ink,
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
                    if (!first) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: nickname,
                        onChanged: markEdited,
                        enabled: !busy,
                        decoration: const InputDecoration(
                          hintText: '供应商备注（选填）',
                        ),
                      ),
                    ],
                    label('接口协议'),
                    if (provider == '自定义') ...[
                      protocolFamily(),
                      const SizedBox(height: 8),
                    ],
                    protocolChoice(),
                    if (suggestResponses)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '使用联网搜索或 Astra 持续模式，请切换到 Responses 并确认供应商支持。',
                          style: context.small,
                        ),
                      ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: ValueKey(('url', provider)),
                      controller: url,
                      onChanged: markEdited,
                      enabled: !busy,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      validator: checkUrl,
                      autovalidateMode:
                          AutovalidateMode.onUserInteractionIfError,
                      decoration: const InputDecoration(
                        labelText: '供应商地址 · Base URL',
                        hintText: 'https://example.com/v1',
                        errorMaxLines: 4,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '自动追加 $endpoint，请保留版本路径。',
                        style: context.small,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: ValueKey(('key', provider)),
                      controller: key,
                      onChanged: editKey,
                      enabled: !busy,
                      obscureText: hidden,
                      autocorrect: false,
                      enableSuggestions: false,
                      autovalidateMode:
                          AutovalidateMode.onUserInteractionIfError,
                      validator: (_) {
                        final g = current;
                        if (needKey &&
                            g.url.isNotEmpty &&
                            g.key.isEmpty &&
                            (!g.hasCredentials ||
                                first && legacyServiceUrls.contains(g.url))) {
                          return '请填写 API Key';
                        }
                        return null;
                      },
                      decoration: InputDecoration(
                        labelText: 'API Key',
                        hintText: first && provider != '自定义'
                            ? '填写供应商提供的密钥'
                            : '无需鉴权时可留空',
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
                        Text(
                          '模型',
                          style: context.strong.copyWith(fontSize: 16),
                        ),
                        TextButton.icon(
                          onPressed: busy ? null : () => submit(discover: true),
                          icon: fetching
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.cloud_download_outlined),
                          label: const Text('拉取模型'),
                        ),
                        if (!manualEntry)
                          TextButton.icon(
                            onPressed: busy ? null : () => editModel(),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('添加模型'),
                          ),
                      ],
                    ),
                    if (catalogError != null)
                      Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            '拉取失败，$catalogError。${manualEntry ? '也可手动填写模型 ID。' : '也可点「添加模型」手动填写。'}',
                            style: context.small.copyWith(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                    if (manualEntry)
                      TextFormField(
                        controller: manual,
                        enabled: !busy,
                        autocorrect: false,
                        onChanged: markEdited,
                        autovalidateMode:
                            AutovalidateMode.onUserInteractionIfError,
                        validator: (_) => needModel && model.isEmpty
                            ? '请填写模型 ID 或拉取模型'
                            : null,
                        decoration: const InputDecoration(
                          labelText: '模型 ID',
                          hintText: '填写供应商提供的模型 ID',
                          errorMaxLines: 3,
                        ),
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
                    if (!manualEntry)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          ids.isEmpty ? '请添加至少一个模型' : '点选默认模型，点调节图标编辑模型和工具。',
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
                          onPressed: busy || !first && ids.isEmpty
                              ? null
                              : () => submit(test: true),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 52),
                          ),
                          child: const Text('能力测试'),
                        );
                        final save = FilledButton(
                          onPressed: busy ? null : () => submit(),
                          child: Text(saving ? '正在保存…' : '保存配置'),
                        );
                        return compact
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  test,
                                  const SizedBox(height: 8),
                                  save,
                                ],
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
