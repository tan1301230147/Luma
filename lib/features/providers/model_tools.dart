import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../style.dart';

class ModelTools extends StatelessWidget {
  final Gateway model;
  final bool local;
  final ValueChanged<ModelOptions> onChanged;
  const ModelTools(
    this.model, {
    super.key,
    required this.local,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final selected = model.selectedTools.toSet();
    final available = model.availableTools;
    final functions = model.localTools;
    bool paused(String name) =>
        !functions &&
        name != 'function' &&
        (name != 'web_search' || model.provider == 'Kimi');
    String description(String name) {
      if (!available.contains(name)) return '当前模型或协议不支持';
      if (paused(name)) {
        return selected.contains('function')
            ? '联网搜索开启时，该模型暂停函数调用'
            : '请先在 API 工具中开启函数调用';
      }
      return switch (name) {
        'web_search' when model.provider == 'Kimi' => '调用 Kimi 搜索 Pro，需要函数调用',
        'web_search' => '按需查询最新信息，可能产生搜索费用',
        'tool_search' => '按需加载本轮可用的函数，没有函数时不发送',
        'function' when selected.contains(name) && !functions =>
          '联网搜索开启时，该模型暂停函数调用',
        'function' => '允许本地工具和已授权的 MCP 函数，关闭后保留原有选择',
        'ask_user' => '在对话中提问，你提交后才将答案发给供应商',
        'show_result' => '用表格、清单、条形图或时间线展示结果',
        'skill_python' => '仅运行本轮匹配且已授权的 Skill 脚本，每次执行前确认',
        _ => '返回设备日期、时间、星期和 UTC 偏移',
      };
    }

    final names = local
        ? ['skill_python', 'local_time', 'ask_user', 'show_result']
        : ['web_search', 'tool_search', 'function'];
    return Group([
      for (final name in names)
        LumaSwitchRow(
          title: Text(toolLabels[name]!),
          subtitle: Text(description(name)),
          value: selected.contains(name),
          onChanged: !available.contains(name) || paused(name)
              ? null
              : (v) {
                  if (v) {
                    selected.add(name);
                  } else {
                    selected.remove(name);
                  }
                  onChanged(model.withTools(selected.toList()).options);
                },
        ),
    ]);
  }
}
