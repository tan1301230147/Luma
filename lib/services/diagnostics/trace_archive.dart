part of 'trace_store.dart';

/// The archive contains only the sanitized JSONL snapshots shown in the UI.
final class TraceArchive {
  TraceArchive._(this.entries);
  final List<({String title, String path, TracePreview preview})> entries;

  static final _filename = RegExp(
    r'^rollout-(\d{4})-(\d{2})-(\d{2})T\d{2}-\d{2}-\d{2}-[a-f0-9-]{36}\.jsonl$',
  );

  static Future<TraceArchive> prepare(
    TraceStore store,
    Ledger ledger,
    Iterable<Thread> selection, {
    required Book book,
  }) async {
    final threads = {for (final t in selection) t.id: t}.values;
    if (threads.isEmpty || threads.any((t) => t.temporary)) {
      throw StateError('请选择已保存的对话');
    }
    final secrets = [for (final g in book.items) g.key];
    final scrub = _Scrubber(secrets);
    final entries = <({String title, String path, TracePreview preview})>[];
    await ledger.load();
    for (final thread in threads) {
      final preview = await store.preview(
        thread,
        ledger.forSession(thread.id),
        secrets: secrets,
      );
      final name = preview.files.keys.single;
      final match = _filename.firstMatch(name);
      if (match == null) throw const FormatException('会话日志文件名无效');
      final folder = thread.archived
          ? 'archived_sessions'
          : 'sessions/${match[1]}/${match[2]}/${match[3]}';
      entries.add((
        title: thread.turns.isEmpty ? '暂无已发送的问答' : scrub.text(thread.title),
        path: '$folder/$name',
        preview: preview,
      ));
    }
    return TraceArchive._(List.unmodifiable(entries));
  }

  Future<Uint8List> zip() => Isolate.run(() {
    final archive = Archive();
    for (final file in entries) {
      archive.add(
        ArchiveFile.bytes(
          file.path,
          utf8.encode(file.preview.files.values.single),
        ),
      );
    }
    return ZipEncoder().encodeBytes(archive);
  });
}
