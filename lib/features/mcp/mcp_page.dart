import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../services/agent/problem.dart';
import '../../services/mcp/mcp_service.dart';
import '../../style.dart';
import 'mcp_editor.dart';

class McpPage extends StatelessWidget {
  const McpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final service = McpService.instance;
    void edit([McpServer? server]) => Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => McpEditor(server: server)),
    );

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => ReadingPage('MCP 服务器', [
        if (service.loadFailed) ...[
          const Text('无法读取 MCP 配置。请检查 mcp.json 格式后重试，原文件已保留。'),
          TextButton(
            onPressed: service.busy ? null : service.retry,
            child: const Text('重新读取'),
          ),
        ] else ...[
          if (service.servers.isEmpty && !service.busy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 32, 16, 24),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: context.mist,
                    child: Icon(
                      Icons.hub_outlined,
                      size: 32,
                      color: context.accent,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('连接外部工具', style: context.strong.copyWith(fontSize: 18)),
                  const SizedBox(height: 8),
                  Text(
                    '添加可信的 Streamable HTTP 服务器，测试连接后在助手中选择工具。每次调用都需要你确认。',
                    style: context.small.copyWith(height: 1.6),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          if (service.servers.isNotEmpty) ...[
            Group([
              for (final server in service.servers)
                LumaRow(
                  title: Text(
                    server.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      Uri.parse(server.url).authority,
                      server.enabled ? '已启用' : '已停用',
                      if (server.tools.isNotEmpty)
                        '${server.tools.where((t) => !t.blocked).length} 个工具可选'
                      else
                        '未获取工具',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: service.busy ? null : () => edit(server),
                  trailing: Semantics(
                    label: '启用 ${server.name}',
                    child: LumaSwitch(
                      value: server.enabled,
                      onChanged: service.busy
                          ? null
                          : (value) async {
                              try {
                                await service.put(
                                  server.copyWith(enabled: value),
                                );
                              } on Problem catch (error) {
                                if (context.mounted) {
                                  toast(context, error.message);
                                }
                              }
                            },
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 12),
            Text(
              '点按服务器管理连接和工具权限。停用会中断当前请求，已发送的操作可能仍在服务端执行。',
              style: context.small,
            ),
            const SizedBox(height: 24),
          ],
          if (service.busy) const LinearProgressIndicator(),
          prism.FilledButton.icon(
            onPressed: service.busy ? null : () => edit(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加服务器'),
          ),
        ],
      ]),
    );
  }
}

Future<bool> askMcpApproval(BuildContext context, McpApproval request) async {
  if (!context.mounted) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('允许调用 MCP 工具？'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(request.serverName, style: ctx.strong),
          SelectableText(request.url, style: ctx.small),
          const SizedBox(height: 12),
          SelectableText(request.toolName, style: ctx.strong),
          const SizedBox(height: 8),
          SelectableText(
            const JsonEncoder.withIndent(
              '  ',
            ).convert(jsonDecode(request.arguments)),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
          ),
          const SizedBox(height: 16),
          Text('以上参数会发往该服务器，执行结果将发送给当前模型。请核对目标和参数。', style: ctx.small),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('拒绝'),
        ),
        prism.FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('允许这一次'),
        ),
      ],
    ),
  );
  request.cancelled.then((_) {
    if (navigator.mounted && route.isActive) {
      navigator.removeRoute(route, false);
    }
  });
  return await navigator.push(route) ?? false;
}
