import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'style.dart';

const _repo = 'https://github.com/tan1301230147/Luma';

enum ProjectLink {
  repository('GitHub 项目', _repo, Icons.code_rounded),
  issues('反馈问题 · Issues', '$_repo/issues', Icons.chat_bubble_outline_rounded),
  latest('最新版本', '$_repo/releases/latest', Icons.download_rounded);

  final String label, url;
  final IconData icon;
  const ProjectLink(this.label, this.url, this.icon);
}

Future<bool> _openExternal(ProjectLink link) async {
  if (Platform.isLinux) {
    return (await Process.run('xdg-open', [link.url])).exitCode == 0;
  }
  return await const MethodChannel(
        'luma/project',
      ).invokeMethod<bool>('open', link.url) ??
      false;
}

Future<void> openProject(
  BuildContext context,
  ProjectLink link, {
  Future<bool> Function(ProjectLink) launch = _openExternal,
}) async {
  try {
    if (await launch(link)) return;
  } catch (_) {
    // The device may have no browser or desktop handler.
  }
  if (!context.mounted) return;
  final copy = await confirm(context, '无法打开浏览器', link.url, '复制链接');
  if (!copy || !context.mounted) return;
  await Clipboard.setData(ClipboardData(text: link.url));
  if (context.mounted) toast(context, '已复制链接');
}
