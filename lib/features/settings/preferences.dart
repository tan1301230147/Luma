import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../config_page.dart';
import '../../data.dart';
import '../../meter.dart';
import '../../pricing.dart';
import '../../services/skills/skill_store.dart';
import '../../style.dart';
import '../../theme_page.dart';
import '../assistants/assistant_page.dart';
import '../assistants/assistants.dart';
import '../assistants/provider_defaults.dart';
import '../mcp/mcp_page.dart';
import '../pricing/pricing_page.dart';
import '../skills/skills_page.dart';
import '../usage/usage.dart';
import 'about_luma.dart';
import 'providers.dart';

class Preferences extends StatefulWidget {
  final Book Function() read;
  final Future<void> Function(int) configure;
  final Future<void> Function(Book) commit;
  final Vault vault;
  final AssistantStore? assistants;
  final SkillStore? skills;
  final Ledger? ledger;
  const Preferences(
    this.read,
    this.configure,
    this.commit,
    this.vault, {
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
  @override
  Widget build(BuildContext context) {
    final b = widget.read();
    final useFilePicker = Platform.isAndroid;
    final assistants = widget.assistants;
    final skills = widget.skills;
    final ledger = widget.ledger;
    Future<void> open(Widget screen) => Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );

    Widget entry(
      IconData icon,
      String label,
      String info,
      Future<void> Function() action,
    ) => ListTile(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: context.mist,
        child: Icon(icon, color: context.accent, size: 21),
      ),
      title: Text(label, style: context.strong),
      subtitle: Text(
        info,
        style: context.small,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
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
                    () => open(const ThemePage()),
                  ),
                  div(),
                  entry(
                    Icons.face_rounded,
                    '助手',
                    '${assistants?.active.name ?? 'Luma'} · 提示词、模型与权限',
                    () => open(
                      assistants == null
                          ? AssistantSettings(widget.read, widget.commit)
                          : AssistantPage(
                              widget.read,
                              widget.commit,
                              assistants,
                              skills: skills,
                            ),
                    ),
                  ),
                ]),
                heading('模型与服务'),
                Group([
                  entry(
                    Icons.dns_rounded,
                    '供应商',
                    b.active.ready
                        ? '连接与协议 · ${b.items.fold<int>(0, (a, g) => a + g.ids.length)} 个模型'
                        : '先填写 API Key，再测试连接',
                    () => open(Providers(widget.read, widget.configure)),
                  ),
                  div(),
                  entry(
                    Icons.sell_rounded,
                    '模型价格',
                    '${Prices.instance.values.length} 条参考价 · CC Switch',
                    () => open(
                      PricingPage(widget.read, widget.commit, widget.vault),
                    ),
                  ),
                  if (ledger != null) ...[
                    div(),
                    entry(
                      Icons.account_balance_wallet_outlined,
                      '费用预算',
                      ledger.budget.enabled ? '已启用预算保护' : '设置单轮与会话上限',
                      () => showBudgetSettings(context, ledger),
                    ),
                  ],
                ]),
                heading('工具与扩展'),
                Group([
                  if (skills != null) ...[
                    entry(
                      Icons.extension_rounded,
                      '技能',
                      'Skills · 已启用 ${skills.items.where((s) => s.enabled).length} 个',
                      () => open(SkillsPage(store: skills)),
                    ),
                    div(),
                  ],
                  entry(
                    Icons.hub_rounded,
                    'MCP 服务器',
                    '连接外部工具与管理权限',
                    () => open(const McpPage()),
                  ),
                ]),
                heading('配置与应用'),
                Group([
                  entry(
                    Icons.description_outlined,
                    '配置文件',
                    useFilePicker ? '编辑 JSON、导入与导出' : '编辑 JSON、查看路径与重载',
                    () => open(
                      ConfigPage(
                        widget.read,
                        widget.commit,
                        widget.vault,
                        useFilePicker: useFilePicker,
                      ),
                    ),
                  ),
                  div(),
                  entry(
                    Icons.info_rounded,
                    '关于 Luma',
                    '版本 2.0.0',
                    () => open(const AboutLuma()),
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
