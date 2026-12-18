import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';
import '../settings/draft_guard.dart';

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
  late final enabled = g.enabledTools.toSet();
  late bool tools = g.tools;
  bool saving = false;
  bool get changed =>
      controller.text != g.instructions ||
      tools != g.tools ||
      g.enabledTools.length != enabled.length ||
      !g.enabledTools.every(enabled.contains);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DraftGuard(
    changed: changed,
    busy: saving,
    child: ReadingPage('供应商默认设置', [
      Text('${g.name}  ·  ${g.model}', style: context.small),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: Text('系统提示词', style: context.strong.copyWith(fontSize: 16)),
          ),
          TextButton(
            onPressed: () => setState(() => controller.text = defaultPrompt),
            child: const Text('恢复原文'),
          ),
        ],
      ),
      TextField(
        controller: controller,
        onChanged: (_) => setState(() {}),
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
      if (g.availableTools.isEmpty)
        Text(
          g.active.openAI && !g.responses
              ? '普通 Chat 模型不支持内置搜索，请在供应商配置中选择 Responses。'
              : '该模型与协议暂无可用的内置工具。',
          style: context.small,
        )
      else ...[
        Group([
          for (final tool in g.availableTools)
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
        Text('API 工具按模型保存，仅列出当前协议可用的工具，调用可能另行收费。', style: context.small),
      ],
      const SizedBox(height: 16),
      Group([
        SwitchListTile(
          title: const Text('允许本地工具'),
          subtitle: Text(
            g.provider == 'DeepSeek' &&
                    g.active.id == 'deepseek-flash' &&
                    enabled.any(g.availableTools.contains)
                ? '使用网页工具时暂停本地工具'
                : '计算器和本地时间，结果会返回模型',
            style: context.small,
          ),
          value: tools,
          onChanged: (v) => setState(() => tools = v),
        ),
      ]),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: saving
            ? null
            : () async {
                setState(() => saving = true);
                try {
                  final next = book.put(
                    book.index,
                    Gateway.from({
                      ...g.withTools(enabled.toList()).toJson(),
                      'prompt': controller.text == g.instructions
                          ? g.prompt
                          : controller.text.trim(),
                      'tools': tools,
                    }),
                  );
                  await widget.commit(next);
                  if (!identical(widget.read(), next)) throw StateError('保存失败');
                  if (context.mounted) Navigator.pop(context);
                } catch (_) {
                  if (context.mounted) toast(context, '保存失败，修改已保留');
                } finally {
                  if (mounted) setState(() => saving = false);
                }
              },
        child: Text(saving ? '保存中' : '保存'),
      ),
    ]),
  );
}
