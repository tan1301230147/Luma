import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../meter.dart';
import '../../services/diagnostics/trace_store.dart';
import '../../style.dart';

Future<bool> saveTraceZip(Uint8List bytes) async {
  final result = await FilePicker.saveFile(
    dialogTitle: '保存对话记录',
    fileName: 'Luma-conversation-${DateTime.now().millisecondsSinceEpoch}.zip',
    mimeType: 'application/zip',
    bytes: bytes,
  );
  return result != null;
}

Future<void> showTracePage(
  BuildContext context,
  Thread thread,
  Ledger ledger, {
  String? turnId,
  String? requestId,
  List<String> secrets = const [],
  Future<bool> Function(Thread)? save,
}) async {
  final store = TraceStore.from(ledger.vault);
  if (store == null || thread.temporary) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) =>
          _TracePage(store, thread, ledger, turnId, requestId, secrets, save),
    ),
  );
}

class _TracePage extends StatefulWidget {
  final TraceStore store;
  final Thread thread;
  final Ledger ledger;
  final String? turnId, requestId;
  final List<String> secrets;
  final Future<bool> Function(Thread)? save;
  const _TracePage(
    this.store,
    this.thread,
    this.ledger,
    this.turnId,
    this.requestId,
    this.secrets,
    this.save,
  );

  @override
  State<_TracePage> createState() => _TracePageState();
}

class _TracePageState extends State<_TracePage> {
  bool busy = false;
  TracePreview? pack;
  String? error;
  String? selected;
  String get scope => widget.requestId != null
      ? '本次请求'
      : widget.turnId != null
      ? '本轮问答'
      : '整个会话';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      pack = null;
      error = null;
      selected = null;
    });
    try {
      await widget.ledger.load();
      final preview = await widget.store.preview(
        widget.thread,
        widget.ledger.rows,
        turnId: widget.turnId,
        requestId: widget.requestId,
        secrets: widget.secrets,
      );
      if (!mounted) return;
      setState(() {
        pack = preview;
        selected = 'conversation.json';
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取完整记录，请检查本机存储后重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> toggle(bool value) async {
    final thread = widget.thread;
    if (value &&
        !await confirm(
          context,
          '开启本机调试记录？',
          '接下来的请求、提示词、工具结果和响应将在本机明文保存 7 天。记录会排除认证信息、私密推理和附件正文，仍可能包含个人信息。',
          '开启',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      busy = true;
      thread.debugLogging = value;
    });
    var saved = false;
    try {
      saved = await widget.save!(thread);
    } catch (_) {
      saved = false;
    }
    if (!saved) thread.debugLogging = !value;
    if (!mounted) return;
    setState(() => busy = false);
    if (!saved) toast(context, '设置未能保存');
  }

  Future<void> clear() async {
    if (!await confirm(
          context,
          '清除本会话的调试记录？',
          '普通问答和账单会保留，已清除的调试记录无法恢复。',
          '清除',
        ) ||
        !mounted) {
      return;
    }
    setState(() => busy = true);
    try {
      await widget.store.clear(widget.thread.id);
      if (mounted) await load();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          pack = null;
          error = '清除失败，请检查设备存储后重试。';
        });
      }
    }
  }

  Future<void> saveZip() async {
    final preview = pack;
    if (preview == null || busy) return;
    setState(() => busy = true);
    try {
      final bytes = await preview.zip();
      if (!mounted) return;
      if (await saveTraceZip(bytes) && mounted) toast(context, '已保存对话记录');
    } catch (_) {
      if (mounted) toast(context, '无法保存调试记录，请检查目标和可用空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = pack;
    final body = preview?.files[selected] ?? '';
    return Scaffold(
      appBar: AppBar(
        title: const Text('导出对话记录'),
        actions: [
          IconButton(
            tooltip: '刷新记录',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: busy ? null : load,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            if (widget.save != null) ...[
              Group([
                LumaSwitchRow(
                  title: const Text('记录后续请求'),
                  subtitle: const Text('本机明文保留 7 天，关闭后不再记录新的回答'),
                  value: widget.thread.debugLogging,
                  onChanged: busy ? null : toggle,
                ),
                LumaRow(
                  title: const Text('清除调试记录'),
                  leading: const Icon(Icons.delete_outline),
                  onTap: busy ? null : clear,
                ),
              ]),
              const SizedBox(height: 20),
            ],
            Text('$scope · 导出预览', style: context.strong),
            const SizedBox(height: 8),
            Text(
              'ZIP 包含问答和版本、系统提示词、每次请求的参数和响应、工具调用与结果、用量和费用。已过滤认证信息、私密推理和附件正文。分享前请检查个人信息。',
              style: context.small,
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: LinearProgressIndicator(),
              ),
            if (error != null) ...[
              Text(error!),
              TextButton(onPressed: load, child: const Text('重试')),
            ],
            if (preview != null) ...[
              const SizedBox(height: 12),
              Text(
                '${preview.requests} 份详细记录 · ${preview.files.length} 个文件',
                style: context.strong,
              ),
              if (preview.requests == 0) const Text('只有现存的问答和账单，无法还原未记录的请求。'),
              if (preview.missing > 0) Text('${preview.missing} 笔请求没有详细记录。'),
              if (preview.incomplete > 0 ||
                  preview.writeFailed ||
                  widget.ledger.loadFailed)
                Text(
                  '部分内容未保存或已截断，详见文件索引。',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              prism.OutlinedButton.icon(
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(
                  selected ?? '查看文件',
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2,
                ),
                onPressed: busy
                    ? null
                    : () async {
                        final key = await panel<String>(
                          context,
                          Builder(
                            builder: (ctx) => ListView(
                              shrinkWrap: true,
                              children: [
                                for (final name in preview.files.keys)
                                  LumaRow(
                                    title: Text(name),
                                    selected: name == selected,
                                    onTap: () => Navigator.pop(ctx, name),
                                  ),
                              ],
                            ),
                          ),
                        );
                        if (mounted && key != null) {
                          setState(() => selected = key);
                        }
                      },
              ),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.mist,
                  borderRadius: BorderRadius.circular(16),
                ),
                constraints: const BoxConstraints(maxHeight: 290),
                child: SingleChildScrollView(
                  key: ValueKey(selected),
                  child: SelectableText(
                    body.length > 12000
                        ? '${body.substring(0, 12000)}\n… 预览仅展示前 12,000 个字符'
                        : body,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text('当前文件 ${utf8.encode(body).length} 字节', style: context.small),
              const SizedBox(height: 16),
              prism.FilledButton.icon(
                onPressed: busy ? null : saveZip,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('保存 ZIP 文件'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
