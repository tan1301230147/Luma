import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../data.dart';
import '../../meter.dart';
import '../../services/diagnostics/trace_store.dart';
import '../../style.dart';

part 'trace_archive_page.dart';

Future<bool> saveTraceJsonl(TracePreview preview) async {
  final file = preview.files.entries.single;
  final result = await FilePicker.saveFile(
    dialogTitle: '保存对话记录',
    fileName: file.key,
    mimeType: 'application/jsonl',
    bytes: utf8.encode(file.value),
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
      setState(() => pack = preview);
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
          '后续问答和工具活动将在本机长期明文保存，直至你清除记录或删除会话。记录排除认证信息、私密推理和附件正文，仍可能包含个人信息。',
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
          '清除本会话的调试记录和用量？',
          '普通问答会保留。调试记录和用量将一并删除，无法恢复，也无法重新计算这部分用量。',
          '清除',
        ) ||
        !mounted) {
      return;
    }
    setState(() => busy = true);
    try {
      await widget.ledger.clearSession(
        widget.thread.id,
        () => widget.store.clear(widget.thread.id),
      );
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

  Future<void> saveJsonl() async {
    final preview = pack;
    if (preview == null || busy) return;
    setState(() => busy = true);
    try {
      if (await saveTraceJsonl(preview) && mounted) toast(context, '已保存对话记录');
    } catch (_) {
      if (mounted) toast(context, '无法保存调试记录，请检查目标和可用空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = pack;
    final file = preview?.files.entries.single;
    final body = file?.value ?? '';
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
                  subtitle: Text(
                    '本机长期明文保存。关闭后仍保留普通问答和用量。',
                    style: context.small,
                  ),
                  value: widget.thread.debugLogging,
                  onChanged: busy ? null : toggle,
                ),
                const LumaRowDivider(),
                LumaRow(
                  title: const Text('清除调试记录'),
                  subtitle: Text('同时移除本会话的用量', style: context.small),
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error,
                    size: 20,
                  ),
                  onTap: busy ? null : clear,
                ),
              ]),
              const SizedBox(height: 20),
            ],
            Text('$scope · 导出预览', style: context.strong),
            const SizedBox(height: 8),
            Text(
              widget.requestId == null
                  ? 'JSONL 包含所选范围的普通问答和回答版本，以及已记录的工具活动和用量。明文内容可能包含个人信息，分享前请核对。'
                  : 'JSONL 只包含本次请求已记录的事件和用量。明文内容可能包含个人信息，分享前请核对。',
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
            if (preview != null && file != null) ...[
              const SizedBox(height: 12),
              Text(file.key, style: context.strong.copyWith(fontSize: 14)),
              const SizedBox(height: 4),
              Text(
                '${preview.requests} 笔请求有详细记录 · ${utf8.encode(body).length} 字节',
                style: context.small,
              ),
              ..._warnings(context, preview, widget.ledger.loadFailed),
              const SizedBox(height: 12),
              _JsonlPreview(file),
              const SizedBox(height: 16),
              prism.FilledButton.icon(
                onPressed: busy ? null : saveJsonl,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('保存 JSONL 文件'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Iterable<Widget> _warnings(
  BuildContext context,
  TracePreview preview,
  bool loadFailed,
) sync* {
  if (preview.missing > 0) {
    yield Text('${preview.missing} 笔请求缺少详细记录，无法补回未记录的内容。');
  }
  if (preview.missingUsage > 0) {
    yield Text(
      '部分请求缺少用量记录，导出文件中的累计用量可能不完整。',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
  if (preview.incomplete > 0 || preview.writeFailed || loadFailed) {
    yield Text(
      '部分内容未保存、已截断或读取失败，导出文件可能不完整。',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
}

class _JsonlPreview extends StatelessWidget {
  const _JsonlPreview(this.file);
  final MapEntry<String, String> file;

  @override
  Widget build(BuildContext context) {
    final body = file.value;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.mist,
        borderRadius: BorderRadius.circular(16),
      ),
      constraints: const BoxConstraints(maxHeight: 290),
      child: SingleChildScrollView(
        key: PageStorageKey(file.key),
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
    );
  }
}
