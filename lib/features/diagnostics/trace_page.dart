import 'dart:async';
import 'package:flutter/services.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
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
  List<String> secrets = const [],
}) async {
  final store = TraceStore.from(ledger.vault);
  if (store == null || thread.temporary) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => _TracePage(store, thread, ledger, secrets),
    ),
  );
}

class _TracePage extends StatefulWidget {
  final TraceStore store;
  final Thread thread;
  final Ledger ledger;
  final List<String> secrets;
  const _TracePage(this.store, this.thread, this.ledger, this.secrets);

  @override
  State<_TracePage> createState() => _TracePageState();
}

class _TracePageState extends State<_TracePage> {
  bool busy = false;
  TracePreview? pack;
  TracePages? pages;
  String? error;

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
      await widget.ledger.ensureLoaded();
      final source = await widget.store.openPages(
        widget.thread,
        widget.ledger.rows,
        secrets: widget.secrets,
      );
      final preview = await source.page(0);
      if (!mounted) return;
      setState(() {
        pages = source;
        pack = preview;
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取完整记录，请检查本机存储后重试。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> saveJsonl() async {
    final preview = pack;
    if (preview == null || busy) return;
    setState(() => busy = true);
    try {
      final snapshot = await pages!.collect();
      if (!mounted) return;
      if (await saveTraceJsonl(snapshot) && mounted) toast(context, '已保存对话记录');
    } on FormatException {
      if (mounted) toast(context, '会话已更改，请重新打开后再保存');
    } catch (_) {
      if (mounted) toast(context, '无法保存会话，请检查目标和可用空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = pack;
    final file = preview?.files.entries.single;
    return Scaffold(
      appBar: AppBar(
        title: const Text('导出会话'),
        actions: [
          if (file != null)
            TextButton(
              onPressed: busy ? null : saveJsonl,
              child: const Text('保存 JSONL 文件'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null) ...[
              Text(error!),
              TextButton(onPressed: load, child: const Text('重试')),
            ],
            if (file != null && preview != null)
              Expanded(
                child: RolloutViewer(
                  file.value,
                  pages: pages,
                  key: ObjectKey(pages),
                  header: [
                    Text(file.key, style: context.small),
                    Text('含会话原文，分享前请核对。', style: context.small),
                    ..._warnings(context, preview, widget.ledger.loadFailed),
                    for (final location in pages!.damage)
                      Text(
                        '$location 无法解析，已跳过。',
                        style: context.small.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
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
    yield Text('${preview.missing} 笔请求缺少详细记录');
  }
  if (preview.missingUsage > 0) {
    yield Text(
      '${preview.missingUsage} 笔请求缺少用量记录',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
  if (preview.incomplete > 0 || preview.writeFailed || loadFailed) {
    yield Text(
      '存在未保存、截断或读取失败的事件。',
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    );
  }
}

/// Render the sanitized export only. Never re-read raw session files for display.
class RolloutViewer extends StatefulWidget {
  const RolloutViewer(
    this.body, {
    this.pages,
    this.header = const [],
    super.key,
  });
  final String body;
  final TracePages? pages;
  final List<Widget> header;
  @override
  State<RolloutViewer> createState() => _RolloutViewerState();
}

class _RolloutViewerState extends State<RolloutViewer> {
  final storage = PageStorageBucket();
  final search = TextEditingController();
  final scroll = ScrollController(keepScrollOffset: false);
  final collapsed = <int>{};
  final lines = <String>[];
  final matches = <({int page, int local, int number})>[];
  final warnings = <int, TracePreview>{};
  int cursor = 0, nextPage = 1, revision = 0;
  bool reading = false, searching = false, failed = false;
  String? selected;
  Timer? debounce;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(RolloutViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.body != oldWidget.body || widget.pages != oldWidget.pages) {
      load();
    }
  }

  void load() {
    lines
      ..clear()
      ..addAll(const LineSplitter().convert(widget.body));
    collapsed.clear();
    warnings.clear();
    nextPage = 1;
    filter(search.text);
  }

  Future<void> more() async {
    final source = widget.pages;
    if (!mounted ||
        reading ||
        failed ||
        source == null ||
        nextPage >= source.length ||
        search.text.trim().isNotEmpty) {
      return;
    }
    reading = true;
    try {
      final part = await source.page(nextPage);
      if (!mounted || source != widget.pages) return;
      setState(() {
        if (part.missing + part.missingUsage + part.incomplete > 0) {
          warnings[lines.length] = part;
        }
        lines.addAll(const LineSplitter().convert(part.files.values.single));
        nextPage++;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      reading = false;
    }
  }

  void filter(String raw) {
    debounce?.cancel();
    final ticket = ++revision;
    final q = raw.trim().toLowerCase();
    matches.clear();
    selected = null;
    cursor = 0;
    failed = false;
    searching = q.isNotEmpty;
    if (searching) {
      debounce = Timer(
        const Duration(milliseconds: 180),
        () => scan(q, ticket),
      );
    }
    resetPosition();
  }

  Future<void> scan(String q, int ticket) async {
    final source = widget.pages;
    var number = 0;
    String? first;
    final found = <({int page, int local, int number})>[];
    try {
      for (var n = 0; n < (source?.length ?? 1); n++) {
        final body = n == 0
            ? widget.body
            : (await source!.page(n)).files.values.single;
        if (!mounted || ticket != revision) return;
        for (final (i, line) in const LineSplitter().convert(body).indexed) {
          number++;
          if (line.toLowerCase().contains(q)) {
            first ??= line;
            found.add((page: n, local: i, number: number));
          }
        }
        if (n % 16 == 15) await Future<void>.delayed(Duration.zero);
      }
      if (!mounted || ticket != revision) return;
      setState(() {
        matches.addAll(found);
        selected = first;
        searching = false;
      });
    } catch (_) {
      if (mounted && ticket == revision) {
        setState(() {
          failed = true;
          searching = false;
        });
      }
    }
  }

  void resetPosition() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> step(int delta) async {
    final ticket = ++revision;
    final index = (cursor + delta) % matches.length;
    final hit = matches[index];
    try {
      final body = hit.page == 0
          ? widget.body
          : (await widget.pages!.page(hit.page)).files.values.single;
      if (!mounted || ticket != revision) return;
      setState(() {
        cursor = index;
        selected = const LineSplitter().convert(body)[hit.local];
      });
      resetPosition();
    } catch (_) {
      if (mounted && ticket == revision) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    revision++;
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtering = search.text.trim().isNotEmpty;
    return PageStorage(
      bucket: storage,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: prism.SearchField(
              controller: search,
              hintText: '搜索事件或字段',
              height: 48,
              onChanged: (v) => setState(() => filter(v)),
            ),
          ),
          if (failed) const Text('记录读取失败，请重新打开会话。'),
          if (searching) const LinearProgressIndicator(),
          if (filtering && !searching && !failed)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一个事件',
                  onPressed: matches.length < 2 ? null : () => step(-1),
                  icon: const Icon(LumaIcons.previous),
                ),
                Text(
                  matches.isEmpty
                      ? '没有匹配的事件'
                      : '${cursor + 1} / ${matches.length}',
                  style: context.small,
                ),
                IconButton(
                  tooltip: '下一个事件',
                  onPressed: matches.length < 2 ? null : () => step(1),
                  icon: const Icon(LumaIcons.next),
                ),
              ],
            ),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              itemCount: filtering
                  ? (matches.isEmpty ? 0 : 1)
                  : lines.length +
                        1 +
                        (nextPage < (widget.pages?.length ?? 1) && !failed
                            ? 1
                            : 0),
              itemBuilder: (ctx, n) {
                if (!filtering && n == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.header,
                  );
                }
                if (!filtering && n > lines.length) {
                  WidgetsBinding.instance.addPostFrameCallback((_) => more());
                  return const LinearProgressIndicator();
                }
                final i = filtering ? matches[cursor].number - 1 : n - 1;
                final line = filtering ? selected! : lines[i];
                final item = _JsonEvent(
                  key: ValueKey((i, line)),
                  number: i + 1,
                  line: line,
                  expanded: filtering || !collapsed.contains(i),
                  onToggle: filtering
                      ? null
                      : () => setState(() {
                          if (!collapsed.remove(i)) collapsed.add(i);
                        }),
                );
                final warning = warnings[i];
                if (warning == null) return item;
                return Column(
                  children: [..._warnings(context, warning, false), item],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _JsonEvent extends StatefulWidget {
  const _JsonEvent({
    required this.line,
    required this.number,
    required this.expanded,
    required this.onToggle,
    super.key,
  });
  final int number;
  final String line;
  final bool expanded;
  final VoidCallback? onToggle;
  @override
  State<_JsonEvent> createState() => _JsonEventState();
}

class _JsonEventState extends State<_JsonEvent> {
  late final Object? event = _decode();
  Object? _decode() {
    try {
      return jsonDecode(widget.line);
    } on FormatException {
      return null;
    }
  }

  late final String formatted = event == null
      ? widget.line
      : const JsonEncoder.withIndent('  ').convert(event);
  static final field = RegExp(r'^ *"[^"\n]+":', multiLine: true);
  TextSpan highlighted(BuildContext context) {
    final spans = <TextSpan>[];
    var last = 0;
    for (final part in field.allMatches(formatted)) {
      spans.add(TextSpan(text: formatted.substring(last, part.start)));
      spans.add(
        TextSpan(
          text: part.group(0),
          style: TextStyle(color: context.accent),
        ),
      );
      last = part.end;
    }
    spans.add(TextSpan(text: formatted.substring(last)));
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final type = event is Map ? (event as Map)['type'] ?? 'JSON' : '无法解析';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: widget.onToggle,
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.zero,
                  disabledForegroundColor: context.ink,
                ),
                child: Row(
                  children: [
                    if (widget.onToggle != null)
                      Icon(
                        widget.expanded ? LumaIcons.down : LumaIcons.next,
                        size: 16,
                      ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${widget.number}  $type',
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: '复制事件',
              icon: const CopyIcon(),
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: formatted));
                  if (context.mounted) toast(context, '已复制');
                } catch (_) {
                  if (context.mounted) toast(context, '复制失败');
                }
              },
            ),
          ],
        ),
        if (widget.expanded)
          SelectableText.rich(
            highlighted(context),
            style: TextStyle(
              color: context.ink,
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.5,
            ),
          ),
        Divider(height: 20, color: context.line),
      ],
    );
  }
}
