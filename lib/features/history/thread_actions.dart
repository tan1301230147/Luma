import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../domain/conversation/conversation.dart';
import '../../popover.dart';
import '../../style.dart';

typedef SaveThread = Future<bool> Function(Thread);

typedef ExportThread = Future<void> Function(BuildContext, Thread);

enum ThreadAction { title, tags, pin, archive, search, export, delete }

Future<void> threadActions(
  BuildContext context,
  Thread thread, {
  required SaveThread save,
  ExportThread? onExport,
  VoidCallback? onDelete,
  VoidCallback? onSearch,
}) async {
  final action = await popover<ThreadAction>(
    context,
    threadActionMenu(
      thread,
      search: onSearch != null,
      export: onExport != null,
      delete: onDelete != null,
    ),
    width: 208,
  );
  if (action == null || !context.mounted) return;
  await runThreadAction(
    context,
    thread,
    action,
    save: save,
    onExport: onExport,
    onDelete: onDelete,
    onSearch: onSearch,
  );
}

Widget threadActionMenu(
  Thread thread, {
  bool search = false,
  bool export = false,
  bool delete = false,
}) => Builder(
  builder: (ctx) {
    MenuRow option(ThreadAction key, String label, Widget icon) => MenuRow(
      label,
      () => Navigator.pop(ctx, key),
      icon: icon,
      tint: key == ThreadAction.delete ? Theme.of(ctx).colorScheme.error : null,
    );
    return MenuList([
      option(ThreadAction.title, '重命名', const ActionIcon(ActionGlyph.compose)),
      option(
        ThreadAction.pin,
        thread.pinned ? '取消置顶' : '置顶',
        const Icon(Icons.push_pin_outlined),
      ),
      option(
        ThreadAction.archive,
        thread.archived ? '取消归档' : '归档',
        const Icon(Icons.archive_outlined),
      ),
      option(ThreadAction.tags, '编辑标签', const Icon(Icons.sell_outlined)),
      if (thread.turns.isNotEmpty) ...[
        if (search)
          option(
            ThreadAction.search,
            '在对话中查找',
            const Icon(Icons.search_rounded),
          ),
        if (export)
          option(
            ThreadAction.export,
            '导出对话记录',
            const Icon(Icons.file_download_outlined),
          ),
      ],
      if (delete)
        option(
          ThreadAction.delete,
          '删除对话',
          const ActionIcon(ActionGlyph.trash),
        ),
    ]);
  },
);

Future<void> runThreadAction(
  BuildContext context,
  Thread thread,
  ThreadAction action, {
  required SaveThread save,
  ExportThread? onExport,
  VoidCallback? onDelete,
  VoidCallback? onSearch,
}) async {
  final before = (
    thread.customTitle,
    thread.pinned,
    thread.archived,
    thread.tags,
  );
  switch (action) {
    case ThreadAction.search:
      onSearch?.call();
      return;
    case ThreadAction.delete:
      onDelete?.call();
      return;
    case ThreadAction.export:
      await onExport?.call(context, thread);
      return;
    case ThreadAction.pin:
      thread.pinned = !thread.pinned;
    case ThreadAction.archive:
      thread.archived = !thread.archived;
    case ThreadAction.title:
    case ThreadAction.tags:
      final rename = action == ThreadAction.title;
      var value = rename ? thread.title : thread.tags.join('，');
      final edited = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(rename ? '重命名对话' : '编辑标签'),
          content: TextFormField(
            autofocus: true,
            initialValue: value,
            decoration: InputDecoration(
              labelText: rename ? '标题' : '标签',
              helperText: rename ? '留空恢复默认标题' : '多个标签用逗号分隔',
              helperMaxLines: 2,
            ),
            onChanged: (v) => value = v,
            onFieldSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            prism.FilledButton(
              onPressed: () => Navigator.pop(ctx, value),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (edited == null || !context.mounted) return;
      if (rename) {
        if (edited.trim() == thread.title) return;
        thread.title = edited;
      } else {
        thread.tags = edited
            .split(RegExp('[,，]'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList();
      }
  }
  var ok = false;
  try {
    ok = await save(thread);
  } catch (_) {
    ok = false;
  }
  if (!ok) {
    thread
      ..title = before.$1
      ..pinned = before.$2
      ..archived = before.$3
      ..tags = before.$4;
    if (context.mounted) toast(context, '保存失败，已恢复原设置');
  }
}
