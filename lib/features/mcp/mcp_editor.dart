import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../services/agent/problem.dart';
import '../../services/mcp/mcp_client.dart';
import '../../services/mcp/mcp_service.dart';
import '../../style.dart';

class McpEditor extends StatefulWidget {
  final McpServer? server;
  const McpEditor({super.key, this.server});
  @override
  State<McpEditor> createState() => _McpEditorState();
}

class _Header {
  final TextEditingController key, value;
  _Header([String name = '', String content = ''])
    : key = TextEditingController(text: name),
      value = TextEditingController(text: content);
  void dispose() {
    key.dispose();
    value.dispose();
  }
}

class _McpEditorState extends State<McpEditor> {
  final form = GlobalKey<FormState>();
  final service = McpService.instance;
  late final original = widget.server ?? McpServer(name: '', url: '');
  late final name = TextEditingController(text: original.name);
  late final url = TextEditingController(text: original.url);
  late final token = TextEditingController(text: original.token);
  late final startup = TextEditingController(
    text: original.startupTimeoutSeconds.toString(),
  );
  late final timeout = TextEditingController(
    text: original.toolTimeoutSeconds.toString(),
  );
  late final headers = [
    for (final e in original.headers.entries) _Header(e.key, e.value),
  ];
  late bool enabled = original.enabled;
  late List<McpTool> tools = [...original.tools];
  String? error, status;
  McpClient? testing;
  bool saving = false;
  bool get busy => testing != null || saving;

  @override
  void dispose() {
    testing?.cancel();
    for (final c in [name, url, token, startup, timeout]) {
      c.dispose();
    }
    for (final h in headers) {
      h.dispose();
    }
    super.dispose();
  }

  void invalidate({bool address = false}) {
    setState(() {
      error = null;
      status = null;
      if (address &&
          (token.text.isNotEmpty || headers.isNotEmpty || tools.isNotEmpty)) {
        token.clear();
        for (final h in headers) {
          h.dispose();
        }
        headers.clear();
        enabled = false;
        status = '地址已更改，请重新填写凭据、测试连接并选择工具。';
      }
      tools = [];
    });
  }

  McpServer? validate() {
    FocusScope.of(context).unfocus();
    setState(() => error = null);
    if (!form.currentState!.validate()) {
      toast(context, '请检查标记的配置项');
      return null;
    }
    final values = {
      for (final h in headers) h.key.text.trim(): h.value.text.trim(),
    };
    final item = McpServer(
      id: original.id,
      name: name.text.trim(),
      url: url.text.trim(),
      token: token.text.trim(),
      headers: values,
      startupTimeoutSeconds: int.parse(startup.text),
      toolTimeoutSeconds: int.parse(timeout.text),
      enabled: enabled,
      tools: tools,
    );
    try {
      if (values.length != headers.length) {
        throw const FormatException('请求头名称重复');
      }
      item.validate();
      return item;
    } on FormatException catch (e) {
      setState(() => error = e.message);
      toast(context, e.message);
      return null;
    }
  }

  Future<void> discover() async {
    final item = validate();
    if (item == null) return;
    final client = McpClient(item);
    setState(() {
      testing = client;
      status = null;
    });
    try {
      final list = await client.discover();
      if (!mounted || testing != client) return;
      setState(() {
        tools = item.mergeTools(list);
        status = tools.isEmpty
            ? '连接成功，服务器未提供工具'
            : '连接成功，已获取 ${tools.length} 个工具';
      });
    } on Problem catch (e) {
      if (mounted && testing == client) setState(() => error = e.message);
    } finally {
      if (mounted && testing == client) setState(() => testing = null);
    }
  }

  Future<void> save() async {
    final item = validate();
    if (item == null) return;
    await persist(() => service.put(item));
  }

  Future<void> persist(Future<void> Function() action) async {
    setState(() => saving = true);
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } on Problem catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> remove() async {
    if (await confirm(
          context,
          '删除服务器？',
          '将删除「${original.name}」的连接、凭据和工具权限，并中断当前请求。',
          '删除',
        ) &&
        mounted) {
      await persist(() => service.remove(original.id));
    }
  }

  Widget field(
    String label,
    TextEditingController c, {
    bool secret = false,
    bool seconds = false,
    String? hint,
    VoidCallback? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: c,
      enabled: !busy,
      obscureText: secret,
      enableSuggestions: !secret,
      autocorrect: false,
      keyboardType: seconds
          ? TextInputType.number
          : c == url
          ? TextInputType.url
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        errorMaxLines: 4,
      ),
      onChanged: onChanged == null ? null : (_) => onChanged(),
      validator: (v) {
        final value = v?.trim() ?? '';
        if (c == url) return checkMcpUrl(value);
        if (seconds) {
          final n = int.tryParse(value);
          if (n == null || n < 1 || n > 300) return '请填写 1 到 300 之间的秒数';
        }
        if (c != token && value.isEmpty) return '请填写$label';
        return null;
      },
    ),
  );

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 12),
    child: Text(text, style: context.strong.copyWith(color: context.accent)),
  );

  Future<void> permissions(McpTool tool) async {
    final blocked = await panel<bool>(
      context,
      Builder(
        builder: (ctx) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            SelectableText(tool.name, style: ctx.strong.copyWith(fontSize: 18)),
            if (tool.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SelectableText(tool.description, style: ctx.small),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('输入参数'),
              children: [
                SelectableText(
                  const JsonEncoder.withIndent('  ').convert(tool.inputSchema),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
                ),
              ],
            ),
            for (final block in [false, true])
              ListTile(
                title: Text(block ? '禁用' : '每次询问'),
                subtitle: Text(block ? '所有助手都不能调用' : '助手选中后，执行前逐次确认'),
                trailing: tool.blocked == block
                    ? Icon(Icons.check_rounded, color: ctx.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, block),
              ),
          ],
        ),
      ),
    );
    if (blocked == null || !mounted) return;
    setState(() => tools[tools.indexOf(tool)] = tool.withBlock(blocked));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.server == null ? '添加服务器' : '编辑服务器'),
      actions: [
        TextButton(onPressed: busy ? null : save, child: const Text('保存')),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Group([
                    SwitchListTile(
                      title: const Text('启用服务器'),
                      subtitle: const Text('仅供已选择工具的助手使用'),
                      value: enabled,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => enabled = v),
                    ),
                  ]),
                  heading('Streamable HTTP'),
                  field('服务器名称', name, hint: '例如，团队日历'),
                  field(
                    '服务器地址',
                    url,
                    hint: 'https://example.com/mcp',
                    onChanged: () => invalidate(address: true),
                  ),
                  field(
                    'Bearer 令牌（可选）',
                    token,
                    secret: true,
                    onChanged: invalidate,
                  ),
                  Text(
                    '令牌和请求头以明文保存在本机。测试连接会把它们发往上方地址，请先确认地址可信。',
                    style: context.small,
                  ),
                  for (final header in headers)
                    Column(
                      key: ObjectKey(header),
                      children: [
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: field(
                                '请求头名称',
                                header.key,
                                onChanged: invalidate,
                              ),
                            ),
                            IconButton(
                              tooltip: '移除请求头',
                              onPressed: busy
                                  ? null
                                  : () {
                                      headers.remove(header);
                                      header.dispose();
                                      invalidate();
                                    },
                              icon: const Icon(
                                Icons.remove_circle_outline_rounded,
                              ),
                            ),
                          ],
                        ),
                        field(
                          '请求头值',
                          header.value,
                          secret: true,
                          onChanged: invalidate,
                        ),
                      ],
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('添加请求头'),
                      onPressed: busy
                          ? null
                          : () => setState(() => headers.add(_Header())),
                    ),
                  ),
                  ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: const Text('超时设置'),
                    maintainState: true,
                    children: [
                      const SizedBox(height: 8),
                      field('启动与发现（秒）', startup, seconds: true),
                      field('工具调用（秒）', timeout, seconds: true),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (testing != null) ...[
                    const LinearProgressIndicator(),
                    TextButton(
                      onPressed: () {
                        testing?.cancel();
                        setState(() {
                          testing = null;
                          status = '测试已停止';
                        });
                      },
                      child: const Text('取消测试'),
                    ),
                  ] else
                    FilledButton.tonalIcon(
                      onPressed: busy ? null : discover,
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('测试连接并获取工具'),
                    ),
                  if (error != null || status != null)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          error ?? status!,
                          style: context.small.copyWith(
                            color: error == null
                                ? context.accent
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  if (tools.isNotEmpty) ...[
                    heading('工具权限'),
                    Group([
                      for (final tool in tools)
                        ListTile(
                          title: Text(
                            tool.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(tool.blocked ? '已禁用' : '每次询问'),
                          onTap: busy ? null : () => permissions(tool),
                          trailing: const Icon(Icons.chevron_right_rounded),
                        ),
                    ]),
                    const SizedBox(height: 12),
                    Text('保存后，请在助手设置中勾选需要使用的工具。', style: context.small),
                  ],
                  if (widget.server != null)
                    TextButton.icon(
                      onPressed: busy ? null : remove,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context).colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('删除服务器'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
