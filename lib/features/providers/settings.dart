import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import '../../luma_icons.dart';
import '../../agent.dart';
import '../../meter.dart';
import 'model_dialog.dart';
import 'catalog_page.dart';
import 'probes.dart';
import '../../domain/provider/catalog.dart';

import '../../data.dart';
import '../../style.dart';
import 'provider_edits.dart';

class Settings extends StatefulWidget {
  final Gateway value;
  final Ledger ledger;
  final Future<bool> Function(Gateway)? onSave;
  final bool first, confirmReplacement;
  final ProviderEdits? edits;
  const Settings(
    this.value,
    this.ledger, {
    this.onSave,
    this.edits,
    this.first = false,
    this.confirmReplacement = false,
    super.key,
  });
  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> with WidgetsBindingObserver {
  bool changed = false;
  bool get first => widget.first;
  Timer? delay;
  Future<void>? writing;
  int revision = 0, written = 0;
  bool leaving = false, failed = false, pending = false;
  bool draftStored = false;
  late bool replacement = widget.confirmReplacement;
  final modelDrafts = <String, dynamic>{};
  String? catalogError;
  late String boundKey = widget.value.key.trim();
  late String keyAddress = cleanUrl(widget.value.url);
  late bool cnyEnabled = widget.value.cnyEnabled;
  late final cnyRate = TextEditingController(
    text: widget.value.cnyExchangeRate?.toString() ?? '',
  );
  late final multiplier = TextEditingController(
    text: widget.value.paymentMultiplier?.toString() ?? '',
  );
  double? paymentNumber(TextEditingController field) {
    final value = double.tryParse(field.text.trim());
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  late final connectionFields = [
    for (final (label, value, low, high) in [
      ('流式空闲超时（秒）', widget.value.streamIdleTimeoutSeconds, 30, 1800),
      ('连接失败重试（次）', widget.value.requestMaxRetries, 0, 10),
      ('流式中断重试（次）', widget.value.streamMaxRetries, 0, 10),
    ])
      (
        label: label,
        controller: TextEditingController(text: '$value'),
        low: low,
        high: high,
        fallback: value,
      ),
  ];
  int connectionValue(int index) =>
      int.tryParse(connectionFields[index].controller.text, radix: 10) ??
      connectionFields[index].fallback;
  final manual = TextEditingController();
  bool get manualEntry => ids.isEmpty;
  String get model => manualEntry ? manual.text.trim() : selected;

  void schedule() {
    changed = true;
    revision++;
    delay?.cancel();
    delay = Timer(const Duration(milliseconds: 350), flush);
  }

  void markEdited(String _) {
    schedule();
    if (catalogError != null || failed) setState(() => catalogError = null);
  }

  void editKey(String value) {
    final next = value.trim();
    if (next != boundKey) {
      boundKey = next;
      keyAddress = cleanUrl(
        next == widget.edits?.base.key.trim()
            ? widget.edits!.base.url
            : next == widget.value.key.trim()
            ? widget.value.url
            : url.text,
      );
    }
    markEdited(value);
  }

  late final url = TextEditingController(text: widget.value.url),
      nickname = TextEditingController(text: widget.value.label),
      key = MaskedTextController(text: widget.value.key);
  late String prompt = widget.value.prompt;
  late String protocol = widget.value.protocol;
  late String openAIProtocol = widget.value.responses ? 'responses' : 'chat';
  bool protocolEdited = false;
  bool get responses => protocol == 'responses';
  late final options = {...widget.value.modelOptions};
  late final favoriteRanks = {...widget.value.favoriteRanks};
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
          '将重设当前表单的地址、密钥和模型列表。修改会自动保存。如要保留原配置，请返回列表并选择「添加供应商」。',
          '切换',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      schedule();
      modelDrafts.clear();
      provider = v;
      cnyEnabled = false;
      cnyRate.clear();
      multiplier.clear();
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
      key.hidden = true;
      prompt = '';
      protocol = defaultProtocol(v);
      openAIProtocol = responses ? 'responses' : 'chat';
      protocolEdited = false;
      options.clear();
      favoriteRanks.clear();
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
      schedule();
      catalogError = null;
      protocol = value;
      protocolEdited = true;
      if (value == 'chat' || value == 'responses') openAIProtocol = value;
    });
  }

  void forget(String id) {
    rates.remove(id);
    options.remove(id);
    favoriteRanks.remove(id);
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
      schedule();
      modelDrafts.remove(id);
      ids.remove(id);
      forget(id);
      if (selected == id) selected = ids.firstOrNull ?? '';
    });
  }

  Future<void> editModel([String? id]) async {
    final before = Gateway.from(current.toJson());
    var activeId = id;
    void update(ModelEdit? result, Json? incomplete) {
      if (!mounted) return;
      final id = activeId;
      setState(() {
        schedule();
        if (incomplete != null) {
          modelDrafts[id ?? ''] = incomplete;
          return;
        }
        modelDrafts.remove(id ?? '');
        catalogError = null;
        final next = result!.id;
        if (id == null) {
          ids.add(next);
        } else if (id != next) {
          ids[ids.indexOf(id)] = next;
          final oldPrice = rates[id];
          if (favoriteRanks[id] case final rank?) favoriteRanks[next] = rank;
          if (favorites.contains(id)) favorites[favorites.indexOf(id)] = next;
          if (recent.contains(id)) recent[recent.indexOf(id)] = next;
          forget(id);
          if (oldPrice != null) rates[next] = oldPrice;
        }
        if (selected.isEmpty || selected == id) selected = next;
        applyModel(result, before, retainHidden: protocolEdited && next == id);
        activeId = next;
      });
    }

    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ModelEditor(
          before,
          id,
          draft: modelDrafts[id ?? ''],
          onChanged: update,
        ),
      ),
    );
    if (mounted) await flush();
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

  bool fetching = false;
  bool get busy => fetching || leaving;
  bool needModel = false, needKey = false;

  final form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final saved = widget.edits?.pending;
    if (saved == null) return;
    modelDrafts.addAll(saved['models'] as Json? ?? {});
    if (saved['form'] == null) return;
    pending = changed = true;
    keyAddress = saved['keyAddress'] as String;
    url.text = saved['url'] as String;
    selected = saved['selected'] as String;
    ids
      ..clear()
      ..addAll(List<String>.from(saved['ids']));
    manual.text = saved['manual'] as String;
    cnyRate.text = saved['rate'] as String;
    multiplier.text = saved['multiplier'] as String;
    for (final (i, field) in connectionFields.indexed) {
      field.controller.text = saved['connection'][i];
    }
    if (key.text.isNotEmpty && cleanUrl(url.text) != keyAddress ||
        replacement) {
      revision++;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    unawaited(flush());
    if (!key.hidden) {
      setState(() => key.hidden = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    delay?.cancel();
    catalog.close();
    for (final c in [
      url,
      nickname,
      key,
      manual,
      cnyRate,
      multiplier,
      for (final field in connectionFields) field.controller,
    ]) {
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
      cnyEnabled: cnyEnabled,
      cnyExchangeRate: paymentNumber(cnyRate),
      paymentMultiplier: paymentNumber(multiplier),
      streamIdleTimeoutSeconds: connectionValue(0),
      requestMaxRetries: connectionValue(1),
      streamMaxRetries: connectionValue(2),

      protocol: protocol,
      modelOptions: modelOptions,
      favorites: favorites,
      favoriteRanks: favoriteRanks,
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

  // Serialize writes and coalesce edits that arrive while the vault is busy.
  Future<void> flush() async {
    delay?.cancel();
    while (mounted && written != revision) {
      final active = writing;
      if (active != null) {
        await active;
        if (failed) return;
        continue;
      }
      final version = revision;
      final task = persist();
      writing = task;
      await task;
      writing = null;
      if (!mounted || failed) return;
      written = version;
    }
  }

  Json snapshot(Gateway value) {
    final form = value.toJson();
    if (widget.edits?.base.key == value.key) form.remove('key');
    return {
      'form': form,
      'url': url.text,
      'keyAddress': keyAddress,
      'selected': selected,
      'ids': [...ids],
      'manual': manual.text,
      'rate': cnyRate.text,
      'multiplier': multiplier.text,
      'connection': [for (final f in connectionFields) f.controller.text],
    };
  }

  Future<void> persist() async {
    final save = widget.onSave;
    if (save == null) return;
    final value = current;
    needKey = first;
    needModel = true;
    final valid = form.currentState!.validate() && model.isNotEmpty;
    final needsTrust = value.key.isNotEmpty && keyAddress != value.url;
    final models = <String, dynamic>{
      if (modelDrafts.isNotEmpty) 'models': {...modelDrafts},
    };
    Gateway? candidate;
    if (valid) {
      try {
        candidate = parseConfig(Book([value]).toJson()).active;
      } on FormatException catch (error) {
        if (leaving) toast(context, error.message);
      }
    }
    final edits = widget.edits;
    final draft = snapshot(value);
    draftStored = false;
    var ok = true;
    var incomplete = candidate == null;
    try {
      if (candidate != null && (needsTrust || replacement) && !leaving) {
        incomplete = true;
      } else if (candidate != null && needsTrust) {
        final approved = await confirmAddress(value.url);
        if (!mounted) return;
        if (approved) {
          keyAddress = value.url;
        } else {
          incomplete = true;
        }
      }
      if (!incomplete && candidate != null) {
        ok = await save(candidate);
        if (ok) replacement = false;
      }
      if (incomplete || !ok) {
        await edits?.write({...draft, ...models});
        draftStored = edits != null;
      } else {
        await edits?.write(models.isEmpty ? null : models, applied: candidate);
      }
    } catch (_) {
      ok = false;
      if (mounted) toast(context, '填写内容保存失败，请检查本机存储');
    }
    if (mounted) {
      setState(() {
        failed = !ok;
        pending = incomplete;
      });
    }
  }

  Future<void> leave() async {
    if (leaving) return;
    setState(() => leaving = true);
    if (pending || writing != null) revision++;
    await flush();
    if (!mounted) return;
    if (failed && !draftStored) {
      setState(() => leaving = false);
      return;
    }
    Navigator.pop(context);
  }

  Future<bool> confirmAddress(String address) =>
      confirm(context, '确认更换供应商', '继续后，原密钥将用于 $address。请确认该地址可信。', '确认使用');

  Future<void> runProviderAction({required bool discover}) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    needModel = !discover;
    needKey = true;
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
      if (!await confirmAddress(g.url) || !mounted) return;
    }
    if (!discover) {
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
      if (count > 0) schedule();
      if (manual.text.trim().isNotEmpty && count > 0) {
        selected = manual.text.trim();
        if (!ids.contains(selected)) ids.insert(0, selected);
        manual.clear();
      }
      if (selected.isEmpty) selected = ids.firstOrNull ?? '';
      toast(context, '已添加 $count 个模型');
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
          LumaChoice(
            label: entry.key,
            selected: protocol == entry.value,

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
      child: LumaRow(
        title: Text(protocolNames[protocol]!),
        trailing: const Icon(LumaIcons.down),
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
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(leave());
    },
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
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LumaIcons.security,
                          color: context.secondary,
                          size: 17,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '密钥和普通会话日志明文保存在本机。发送时，供应商会收到问题、上下文和附件，可能产生费用。',
                            style: context.small.copyWith(height: 1.4),
                          ),
                        ),
                      ],
                    ),
                    if (failed || pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          failed
                              ? draftStored
                                    ? '配置未生效，已保留填写内容。返回时重试。'
                                    : '自动保存失败，请检查存储空间后重试'
                              : '已保留填写内容，补全并通过校验后生效',
                          style: context.small,
                        ),
                      ),
                    label('模型供应商'),
                    Material(
                      color: context.card,
                      borderRadius: BorderRadius.circular(16),
                      child: LumaRow(
                        leading: Brand(provider),
                        title: Text(displayName(provider)),
                        trailing: const Icon(LumaIcons.down),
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
                      LumaField(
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
                    LumaField(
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
                    LumaField(
                      key: ValueKey(('key', provider)),
                      controller: key,
                      onChanged: editKey,
                      enabled: !busy,
                      autocorrect: false,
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
                          tooltip: key.hidden ? '显示密钥' : '隐藏密钥',
                          icon: Icon(
                            key.hidden ? LumaIcons.show : LumaIcons.hide,
                          ),
                          onPressed: () =>
                              setState(() => key.hidden = !key.hidden),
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
                          onPressed: busy
                              ? null
                              : () => runProviderAction(discover: true),
                          icon: fetching
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: prism.ActivityIndicator(size: 18),
                                )
                              : const Icon(LumaIcons.cloudDownload),
                          label: const Text('拉取模型'),
                        ),
                        if (!manualEntry)
                          TextButton.icon(
                            onPressed: busy ? null : () => editModel(),
                            icon: const Icon(LumaIcons.add),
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
                      LumaField(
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
                          if (id != selected) schedule();
                          selected = id;
                        }),
                        onEdit: editModel,
                        onDelete: removeModel,
                      ),
                    const SizedBox(height: 16),
                    label('实际支付'),
                    LumaSwitchRow(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('启用人民币换算'),
                      value: cnyEnabled,
                      onChanged: busy
                          ? null
                          : (value) => setState(() {
                              schedule();
                              cnyEnabled = value;
                            }),
                    ),
                    if (cnyEnabled) ...[
                      for (final (field, name, hint) in [
                        (cnyRate, '美元兑人民币汇率', '例如 1'),
                        (multiplier, '折扣倍率', '例如 0.11，无折扣填 1'),
                      ]) ...[
                        const SizedBox(height: 12),
                        LumaField(
                          controller: field,
                          enabled: !busy,
                          onChanged: (value) => setState(() {
                            schedule();
                            catalogError = null;
                          }),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          autovalidateMode:
                              AutovalidateMode.onUserInteractionIfError,
                          validator: (_) => paymentNumber(field) == null
                              ? '请输入大于 0 的$name'
                              : null,
                          decoration: InputDecoration(
                            labelText: name,
                            hintText: hint,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(switch ((
                        paymentNumber(cnyRate),
                        paymentNumber(multiplier),
                      )) {
                        (final rate?, final discount?) =>
                          '每 1 美元额度实际支付 ${yuan(rate * discount)}',
                        _ => '人民币费用 = 美元金额 × 汇率 × 折扣倍率',
                      }, style: context.small),
                      Text('仅影响新请求，预算仍按美元计算。', style: context.small),
                    ],
                    const SizedBox(height: 16),
                    label('连接与重试'),
                    for (final field in connectionFields)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: LumaField(
                          controller: field.controller,
                          enabled: !busy,
                          onChanged: markEdited,
                          keyboardType: TextInputType.number,
                          autovalidateMode:
                              AutovalidateMode.onUserInteractionIfError,
                          validator: (text) {
                            final value = int.tryParse(text ?? '', radix: 10);
                            return value != null &&
                                    value >= field.low &&
                                    value <= field.high
                                ? null
                                : '请输入 ${field.low}～${field.high} 的整数';
                          },
                          decoration: InputDecoration(
                            labelText: field.label,
                            hintText: '${field.low}～${field.high}',
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      '每次收到有效事件后重新计时，范围 30～1800 秒。持续模式保持 24 小时。重试可设 0～10 次，0 表示关闭。已有正文或工具活动时不会自动重发。',
                      style: context.small,
                    ),
                    const SizedBox(height: 16),
                    prism.OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => runProviderAction(discover: false),
                      style: prism.ButtonStyle.from(
                        minimumSize: const Size(0, 52),
                      ),
                      child: const Text('能力测试'),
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
                  padding: const EdgeInsets.fromLTRB(16, 14, 0, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        id,
                        style: context.strong.copyWith(
                          color: active ? context.accent : context.ink,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (effort.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '推理 · ${efforts[effort]}',
                            style: context.small,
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
            icon: const Icon(LumaIcons.filter, size: 21),
          ),
          IconButton(
            tooltip: '删除模型 $id',
            onPressed: widget.busy ? null : () => widget.onDelete(id),
            icon: Icon(
              LumaIcons.delete,
              size: 20,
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
          child: IgnorePointer(
            ignoring: widget.busy,
            child: prism.SearchField(
              height: 48,
              hintText: '查找已添加的 ${ids.length} 个模型',
              onChanged: (v) => setState(() {
                query = v.trim().toLowerCase();
                visible = pageSize;
              }),
            ),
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
