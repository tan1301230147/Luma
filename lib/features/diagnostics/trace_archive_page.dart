part of 'trace_page.dart';

Future<bool> saveTraceArchive(Uint8List bytes) async {
  final result = await FilePicker.saveFile(
    dialogTitle: '保存所选对话',
    fileName: 'Luma-rollouts-${DateTime.now().millisecondsSinceEpoch}.zip',
    mimeType: 'application/zip',
    bytes: bytes,
  );
  return result != null;
}

Future<void> showTraceArchivePage(
  BuildContext context,
  List<Thread> threads,
  Ledger ledger, {
  required Book book,
}) async {
  final store = TraceStore.from(ledger.vault);
  if (store == null || threads.isEmpty) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => _TraceArchivePage(
        () => TraceArchive.prepare(store, ledger, threads, book: book),
        ledger,
      ),
    ),
  );
}

class _TraceArchivePage extends StatefulWidget {
  const _TraceArchivePage(this.prepare, this.ledger);
  final Future<TraceArchive> Function() prepare;
  final Ledger ledger;

  @override
  State<_TraceArchivePage> createState() => _TraceArchivePageState();
}

class _TraceArchivePageState extends State<_TraceArchivePage> {
  late Future<TraceArchive> preview = widget.prepare();
  bool saving = false;

  Future<void> save(TraceArchive archive) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final bytes = await archive.zip();
      if (!mounted) return;
      if (await saveTraceArchive(bytes) && mounted) {
        toast(context, '已保存 ${archive.entries.length} 段对话');
      }
    } catch (_) {
      if (mounted) toast(context, '无法保存所选对话，请检查目标和可用空间');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<TraceArchive>(
    future: preview,
    builder: (context, snapshot) => ReadingPage('导出所选对话', [
      if (snapshot.hasError) ...[
        const Text('部分对话无法读取，未生成压缩包。请检查本机存储后重试。'),
        TextButton(
          onPressed: () => setState(() => preview = widget.prepare()),
          child: const Text('重试'),
        ),
      ] else if (snapshot.data case final archive?) ...[
        Text('已选 ${archive.entries.length} 段对话', style: context.strong),
        const SizedBox(height: 8),
        Text(
          'ZIP 中每段对话对应一个 JSONL 文件。普通问答、历史回答版本和已记录的工具活动及用量都可能包含个人信息。点按对话预览，分享前请核对完整文件。',
          style: context.small.copyWith(height: 1.5),
        ),
        const SizedBox(height: 16),
        for (final file in archive.entries)
          ExpansionTile(
            key: PageStorageKey(file.path),
            title: Text(
              file.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.path, style: context.small),
                ..._warnings(context, file.preview, widget.ledger.loadFailed),
              ],
            ),
            children: [
              SizedBox(
                height: 290,
                child: RolloutViewer(file.preview.files.values.single),
              ),
            ],
          ),
        const SizedBox(height: 16),
        prism.FilledButton.icon(
          onPressed: saving ? null : () => save(archive),
          icon: const Icon(LumaIcons.download),
          label: Text(saving ? '正在保存…' : '保存 ZIP 文件'),
        ),
      ] else
        const LinearProgressIndicator(),
    ]),
  );
}
