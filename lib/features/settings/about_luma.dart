import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../project_links.dart';
import '../../style.dart';

class AboutLuma extends StatelessWidget {
  const AboutLuma({super.key});

  static const version = '0.6.0';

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
        '$version  ·  ${Platform.operatingSystem}',
        style: context.small,
      ),
    ),
    const SizedBox(height: 20),
    Group([
      for (final link in ProjectLink.values) ...[
        if (link != ProjectLink.values.first)
          const LumaRowDivider(leadingWidth: 20),
        LumaRow(
          leading: Icon(link.icon, size: 20),
          title: Text(link.label),
          trailing: const Icon(LumaIcons.externalLink, size: 18),
          onTap: () => openProject(context, link),
        ),
      ],
    ]),
    const SizedBox(height: 20),
    for (final item in [
      ('随身的 AI 助手', '连接你选择的模型服务，随时讨论问题、阅读长文和代码。你可以在对话中切换模型、调整推理强度，并按请求核对用量。'),
      (
        '数据与隐私',
        '密钥、历史和请求明细以明文 JSON 保存在本机，请保护配置文件。对话上下文、启用的技能内容和工具结果会发送至所选供应商。MCP 工具参数会发送至对应服务器。',
      ),
      (
        '价格与技术',
        '参考价来自 CC Switch，费用优先采用供应商实报。Luma 使用 Flutter、Rust 和 AIMux，Markdown 与代码高亮在本机处理。',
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
    Center(
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: context.secondary,
        ),
        onPressed: () => showLicensePage(
          context: context,
          applicationName: 'Luma',
          applicationLegalese:
              'Luma 自有代码采用 MIT 许可。含 Prism UI 的组合应用按 GNU GPL v3 分发。',
          applicationVersion: version,
        ),
        child: Text('开源许可', style: context.small),
      ),
    ),
  ]);
}
