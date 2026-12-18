import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../action_glyph.dart';
import '../../domain/conversation/conversation.dart';
import '../../popover.dart';
import '../../style.dart';

typedef SaveThread = Future<bool> Function(Thread);

String threadMarkdown(Thread thread) {
  final title = thread.turns.isEmpty ? '对话' : thread.title;
  final out = StringBuffer('# $title\n');
  for (final turn in thread.turns) {
    out.writeln('\n## 我\n\n${turn.question}\n');
    for (final attachment in turn.attachments) {
      final name = attachment['name'];
      if (name is! String || name.isEmpty) continue;
      final displayName = name
          .split(RegExp(r'[/\\]'))
          .last
          .replaceAll(RegExp(r'[\r\n`]'), ' ');
      out.writeln('附件  `$displayName`\n');
    }
    out.writeln('## Luma\n');
    if (turn.answer.isNotEmpty) out.writeln(turn.answer);
    if (turn.status != AnswerStatus.success) {
      out.writeln(switch (turn.status) {
        AnswerStatus.failed => '\n> 生成失败',
        AnswerStatus.streaming => '\n> 尚未完成',
        AnswerStatus.interrupted => '\n> 生成中断',
        _ => '\n> 已停止生成',
      });
    }
  }
  return out.toString();
}

Future<void> exportThread(BuildContext context, Thread thread) async {
  if (thread.turns.isEmpty) {
    toast(context, '暂无可导出的消息');
    return;
  }
  const copy = '复制 Markdown';
  const save = '保存为 .md 文件';
  final action = await pickOne(context, '导出当前版本的问答', [save, copy], '');
  if (action == null || !context.mounted) return;
  try {
    final text = threadMarkdown(thread);
    if (action == copy) {
      await Clipboard.setData(ClipboardData(text: text));
    } else {
      final result = await FilePicker.saveFile(
        dialogTitle: '导出 Markdown',
        fileName: 'Luma-${thread.time.millisecondsSinceEpoch}.md',
        mimeType: 'text/markdown',
        bytes: utf8.encode(text),
      );
      if (result == null) return;
    }
    if (context.mounted) {
      toast(context, action == copy ? '已复制 Markdown' : '已保存 Markdown');
    }
  } catch (_) {
    if (context.mounted) {
      toast(context, action == copy ? '复制失败' : '文件保存失败，请稍后重试');
    }
  }
}

enum _Action { title, tags, pin, archive, search, export, delete }

Future<void> threadActions(
  BuildContext context,
  Thread thread, {
  required SaveThread save,
  VoidCallback? onDelete,
  VoidCallback? onSearch,
}) async {
  final action = await popover<_Action>(
    context,
    Builder(
      builder: (ctx) {
        MenuRow option(_Action key, String label, Widget icon) => MenuRow(
          label,
          () => Navigator.pop(ctx, key),
          icon: icon,
          tint: key == _Action.delete ? Theme.of(ctx).colorScheme.error : null,
        );
        return MenuList([
          option(_Action.title, '重命名', const ActionIcon(ActionGlyph.compose)),
          option(
            _Action.pin,
            thread.pinned ? '取消置顶' : '置顶',
            const Icon(Icons.push_pin_outlined),
          ),
          option(
            _Action.archive,
            thread.archived ? '取消归档' : '归档',
            const Icon(Icons.archive_outlined),
          ),
          option(_Action.tags, '编辑标签', const Icon(Icons.sell_outlined)),
          if (thread.turns.isNotEmpty) ...[
            if (onSearch != null)
              option(
                _Action.search,
                '在对话中查找',
                const Icon(Icons.search_rounded),
              ),
            option(
              _Action.export,
              '导出 Markdown',
              const Icon(Icons.file_download_outlined),
            ),
          ],
          if (onDelete != null)
            option(_Action.delete, '删除对话', const ActionIcon(ActionGlyph.trash)),
        ]);
      },
    ),
    width: 208,
  );
  if (action == null || !context.mounted) return;
  final before = (
    thread.customTitle,
    thread.pinned,
    thread.archived,
    thread.tags,
  );
  switch (action) {
    case _Action.search:
      onSearch?.call();
      return;
    case _Action.delete:
      onDelete?.call();
      return;
    case _Action.export:
      await exportThread(context, thread);
      return;
    case _Action.pin:
      thread.pinned = !thread.pinned;
    case _Action.archive:
      thread.archived = !thread.archived;
    case _Action.title:
    case _Action.tags:
      final rename = action == _Action.title;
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
            FilledButton(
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
