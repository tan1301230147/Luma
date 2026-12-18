import 'package:material_ui/material_ui.dart';

import '../../services/mcp/mcp_service.dart';
import '../../style.dart';
import 'mcp_page.dart';

class McpScopePicker extends StatelessWidget {
  final List<String> serverIds, toolIds;
  final void Function(List<String> serverIds, List<String> toolIds) onChanged;
  const McpScopePicker({
    super.key,
    required this.serverIds,
    required this.toolIds,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final service = McpService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final selected = {
          for (final server in service.servers)
            if (serverIds.contains(server.id))
              for (final tool in server.tools)
                if (toolIds.contains(tool.id)) tool.id,
        };
        final count = service.servers
            .where((s) => s.enabled)
            .expand((s) => s.tools)
            .where((t) => !t.blocked && selected.contains(t.id))
            .length;
        return ListTile(
          title: const Text('MCP 工具'),
          subtitle: Text(
            toolIds.isEmpty ? '未选择' : '已选 ${toolIds.length} 个 · $count 个可用',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            final ids = await Navigator.push<Set<String>>(
              context,
              MaterialPageRoute(builder: (_) => _Selector(selected: selected)),
            );
            if (ids == null || !context.mounted) return;
            final active = service.servers.where(
              (s) => s.tools.any((t) => ids.contains(t.id)),
            );
            onChanged(
              active.map((s) => s.id).toList(),
              active
                  .expand((s) => s.tools)
                  .where((t) => ids.contains(t.id))
                  .map((t) => t.id)
                  .toList(),
            );
          },
        );
      },
    );
  }
}

class _Selector extends StatefulWidget {
  final Set<String> selected;
  const _Selector({required this.selected});
  @override
  State<_Selector> createState() => _SelectorState();
}

class _SelectorState extends State<_Selector> {
  final service = McpService.instance;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => ReadingPage('选择 MCP 工具', [
        Text('仅向当前助手提供勾选的工具及参数说明。每次执行前都需要你确认。', style: context.small),
        const SizedBox(height: 12),
        for (final server in service.servers) ...[
          Group([
            ListTile(
              title: Text(server.name, style: context.strong),
              subtitle: Text(
                [
                  Uri.parse(server.url).authority,
                  if (!server.enabled) '已停用',
                  if (server.tools.isEmpty) '请先测试连接并保存',
                ].join(' · '),
              ),
            ),
            for (final tool in server.tools)
              CheckboxListTile(
                title: Text(tool.name),
                subtitle: Text(
                  tool.blocked
                      ? '已禁用'
                      : tool.description.isEmpty
                      ? '每次询问'
                      : tool.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                value: widget.selected.contains(tool.id),
                onChanged:
                    (!server.enabled || tool.blocked) &&
                        !widget.selected.contains(tool.id)
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          widget.selected.add(tool.id);
                        } else {
                          widget.selected.remove(tool.id);
                        }
                      }),
              ),
          ]),
          const SizedBox(height: 16),
        ],
        OutlinedButton.icon(
          icon: const Icon(Icons.settings_outlined),
          label: const Text('管理 MCP 服务器'),
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const McpPage()),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => Navigator.pop(context, widget.selected),
          child: const Text('完成选择'),
        ),
      ]),
    );
  }
}
