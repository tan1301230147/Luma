import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../config_page.dart';
import '../../data.dart';
import '../../meter.dart';
import '../../pricing.dart';
import '../../services/mcp/mcp_service.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import '../../theme_page.dart';
import '../assistants/assistant_page.dart';
import '../assistants/assistants.dart';
import '../mcp/mcp_page.dart';
import '../pricing/pricing_page.dart';
import '../skills/skills_page.dart';
import '../usage/usage.dart';
import '../../services/speech/controller.dart';
import 'speech_page.dart';
import 'about_luma.dart';
import 'providers.dart';

class Preferences extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(int) configure;
  final Future<void> Function(Book) commit;
  final Vault vault;
  final SpeechController? speech;
  final AssistantStore? assistants;
  final SkillStore? skills;
  final Ledger? ledger;
  const Preferences(
    this.read,
    this.configure,
    this.commit,
    this.vault, {
    this.speech,
    this.assistants,
    this.skills,
    this.ledger,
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
  Future<void> _functionModels(BuildContext context, Book book) async {
    final choice = await panel<({ModelBinding? title})>(
      context,
      Builder(
        builder: (ctx) {
          Widget option(
            String name,
            ModelBinding? target, {
            String? subtitle,
          }) => LumaRow(
            title: Text(name),
            subtitle: subtitle == null
                ? null
                : Text(subtitle, style: ctx.small),
            trailing: target == book.titleGeneration
                ? Icon(LumaIcons.done, color: ctx.accent)
                : null,
            onTap: () => Navigator.pop(ctx, (title: target)),
          );
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            children: [
              Text('标题生成', style: ctx.strong.copyWith(fontSize: 19)),
              const SizedBox(height: 8),
              Text(
                '点「使用模型生成标题」时，才会向所选供应商发送当前回答的片段，可能产生费用。临时对话仅支持手动命名。',
                style: ctx.small,
              ),
              const SizedBox(height: 12),
              option('不使用模型', null, subtitle: '手动填写文件名'),
              for (final g in book.items)
                for (final model in g.ids)
                  if (g.choose(model).ready)
                    option(model, (
                      providerId: g.id,
                      model: model,
                    ), subtitle: g.name),
            ],
          );
        },
      ),
      fitContent: true,
    );
    if (choice != null && mounted && choice.title != book.titleGeneration) {
      await widget.commit(widget.read().withTitleModel(choice.title));
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.read();
    final useFilePicker = Platform.isAndroid || Platform.isIOS;
    final assistants = widget.assistants;
    final skills = widget.skills;
    final mcp = McpService.instance;
    final ledger = widget.ledger;
    Future<void> open(Widget screen) => Navigator.push<void>(
      context,
      prism.CardPageRoute(builder: (_) => screen),
    );

    Widget entry(
      IconData icon,
      String label,
      Future<void> Function() action, {
      String? info,
    }) => LumaRow(
      leading: Icon(icon, color: context.secondary, size: 20),
      title: Text(label),
      subtitle: info == null
          ? null
          : Text(
              info,
              style: context.small,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: const Icon(LumaIcons.next, size: 18),
      onTap: () async {
        await action();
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
                    icon: const Icon(LumaIcons.previous),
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
                    LumaIcons.theme,
                    '主题外观',
                    () => open(const ThemePage()),
                    info: modes[Appearance.of(context).mode],
                  ),
                  const LumaRowDivider(leadingWidth: 20),
                  entry(
                    LumaIcons.profile,
                    '助手',
                    () => open(
                      AssistantPage(
                        widget.read,
                        assistants ?? AssistantStore(widget.vault),
                        skills: skills,
                      ),
                    ),
                    info: assistants?.active.name ?? 'Luma',
                  ),
                  if (widget.speech case final speech?) ...[
                    const LumaRowDivider(leadingWidth: 20),
                    entry(
                      LumaIcons.speech,
                      '语音朗读',
                      () => open(SpeechPage(speech)),
                      info: speech.selected?.title ?? '下载本机语音模型',
                    ),
                  ],
                ]),
                heading('模型与服务'),
                Group([
                  entry(
                    LumaIcons.server,
                    '供应商',
                    () => open(
                      Providers(
                        widget.read,
                        widget.configure,
                        widget.commit,
                        widget.vault,
                      ),
                    ),
                    info: b.active.ready
                        ? '${b.items.length} 家 · ${b.items.fold<int>(0, (a, g) => a + g.ids.length)} 个模型'
                        : '未完成配置',
                  ),
                  const LumaRowDivider(leadingWidth: 20),
                  entry(
                    LumaIcons.filter,
                    '功能模型',
                    () => _functionModels(context, b),
                    info: b.titleGateway == null
                        ? '标题生成 · 不使用模型'
                        : '标题生成 · ${b.titleGateway!.name} / ${b.titleGateway!.model}',
                  ),
                  const LumaRowDivider(leadingWidth: 20),
                  entry(
                    LumaIcons.tag,
                    '模型价格',
                    () => open(
                      PricingPage(widget.read, widget.commit, widget.vault),
                    ),
                    info: '${Prices.instance.values.length} 条参考价',
                  ),
                  if (ledger != null) ...[
                    const LumaRowDivider(leadingWidth: 20),
                    entry(
                      LumaIcons.wallet,
                      '费用预算',
                      () => showBudgetSettings(context, ledger),
                      info: ledger.budget.enabled ? '已启用' : '未启用',
                    ),
                  ],
                ]),
                heading('工具与扩展'),
                Group([
                  if (skills != null) ...[
                    entry(
                      LumaIcons.skills,
                      'Skills',
                      () => open(SkillsPage(store: skills)),
                      info: !skills.loaded
                          ? '未载入'
                          : skills.items.isEmpty
                          ? null
                          : '已启用 ${skills.items.where((s) => s.enabled).length} / ${skills.items.length}',
                    ),
                    const LumaRowDivider(leadingWidth: 20),
                  ],
                  entry(
                    LumaIcons.network,
                    'MCP',
                    () => open(const McpPage()),
                    info: mcp.loadFailed
                        ? '配置读取失败'
                        : mcp.servers.isEmpty
                        ? null
                        : '已启用 ${mcp.servers.where((s) => s.enabled).length} / ${mcp.servers.length}',
                  ),
                ]),
                heading('配置与应用'),
                Group([
                  entry(
                    LumaIcons.file,
                    '配置文件',
                    () => open(
                      ConfigPage(
                        widget.read,
                        widget.commit,
                        widget.vault,
                        useFilePicker: useFilePicker,
                      ),
                    ),
                  ),
                  const LumaRowDivider(leadingWidth: 20),
                  entry(
                    LumaIcons.info,
                    '关于 Luma',
                    () => open(const AboutLuma()),
                    info: '版本 ${AboutLuma.version}',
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
