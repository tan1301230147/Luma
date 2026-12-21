import 'dart:io';
import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../../data.dart';
import '../../services/attachments/attachments.dart';
import '../../style.dart';

enum _Source { camera, pictures, files }

typedef _Picked = ({AttachmentSource source, String? path});

_Picked _image(XFile file, {String? name}) => (
  source: (
    name: name ?? file.name,
    length: file.length,
    open: () => file.openRead(),
  ),
  path: file.path,
);

_Picked _file(PlatformFile file) => (
  source: (name: file.name, length: file.length, open: file.readAsByteStream),
  path: file.path,
);

Future<List<_Picked>> _select(_Source source, int limit) async {
  switch (source) {
    case _Source.camera:
      final image = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (image == null) return [];
      return [
        _image(image, name: '拍摄照片${p.extension(image.name).toLowerCase()}'),
      ];
    case _Source.pictures:
      final images = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
        limit: limit,
      );
      return images.map(_image).toList();
    case _Source.files:
      // Android often classifies source code as application/octet-stream.
      // 'bin' only broadens the picker filter. Import still uses the allowlist.
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择附件',
        type: FileType.custom,
        allowedExtensions: [
          ...attachmentExtensions,
          if (Platform.isAndroid) 'bin',
        ],
        androidOptions: const FilePickerAndroidOptions(
          safOptions: AndroidSAFOptions(persistGrant: false),
        ),
      );
      return files.map(_file).toList();
  }
}

Future<List<Json>?> pickAttachments(
  BuildContext context, {
  required List<Json> existing,
}) async {
  final limit = attachmentCountLimit - existing.length;
  if (limit < 1) {
    toast(context, '每条消息最多添加 8 个附件');
    return null;
  }
  final source = await panel<_Source>(
    context,
    Builder(
      builder: (ctx) {
        Widget option(_Source source, IconData icon, String label) => ListTile(
          leading: Icon(icon, color: ctx.accent),
          title: Text(label),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          onTap: () => Navigator.pop(ctx, source),
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          shrinkWrap: true,
          children: [
            if (Platform.isAndroid)
              option(_Source.camera, Icons.photo_camera_outlined, '拍照'),
            option(_Source.pictures, Icons.photo_library_outlined, '选择图片'),
            option(_Source.files, Icons.attach_file_rounded, '选择文件'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '拍照自动压缩。还可添加 $limit 个，单个 10 MiB，合计 20 MiB。文本和代码限 256 KiB，文档支持 PDF 和 Office。',
                style: ctx.small,
              ),
            ),
          ],
        );
      },
    ),
  );
  if (source == null || !context.mounted) return null;
  return _import(context, existing, () => _select(source, limit));
}

/// Android can destroy the activity while its camera or picker owns the screen.
/// Never silently add the recovered files to a different conversation.
Future<List<Json>?> recoverAttachments(
  BuildContext context, {
  required List<Json> existing,
}) async {
  if (!Platform.isAndroid) return null;
  final recovered = <_Picked>[];
  var failed = false;
  try {
    final data = await ImagePicker().retrieveLostData();
    failed = data.exception != null;
    final images = data.files ?? [if (data.file != null) data.file!];
    recovered.addAll(images.map(_image));
  } catch (_) {
    failed = true;
  }
  try {
    if (FilePickerPlatform.instance case final FilePickerAndroid picker) {
      final data = await picker.retrieveLostData();
      if (data?.exception != null) failed = true;
      if (data != null) recovered.addAll(data.files.map(_file));
    }
  } catch (_) {
    failed = true;
  }
  if (failed && context.mounted) toast(context, '部分附件未能恢复，请重新选择');
  if (recovered.isEmpty || !context.mounted) return null;
  final confirmed = await confirm(
    context,
    '恢复上次选择的附件？',
    '将 ${recovered.length} 个附件添加到当前草稿，发送前可预览或移除。',
    '添加',
  );
  if (!confirmed || !context.mounted) {
    await _discardPickerCache(recovered);
    return null;
  }
  var first = true;
  return _import(context, existing, () async {
    if (!first) {
      return _select(_Source.files, attachmentCountLimit - existing.length);
    }
    first = false;
    return recovered;
  });
}

// The Android plugins copy selections to app cache. Never unlink the user's
// original desktop file, or a path outside this app's cache directory.
Future<void> _discardPickerCache(List<_Picked> picked) async {
  if (!Platform.isAndroid || picked.isEmpty) return;
  try {
    final root = await Vault.channel.invokeMethod<String>('directory');
    if (root == null) return;
    final app = Directory(root).parent.parent;
    final cache = await Directory(
      p.join(app.path, 'cache'),
    ).resolveSymbolicLinks();
    for (final item in picked) {
      if (item.path == null) continue;
      final file = File(item.path!);
      if (await file.exists() &&
          p.isWithin(cache, await file.resolveSymbolicLinks())) {
        await file.delete();
      }
    }
  } catch (_) {
    // The OS may have evicted temporary picker files already.
  }
}

Future<List<Json>?> _import(
  BuildContext context,
  List<Json> existing,
  Future<List<_Picked>> Function() select,
) => showDialog<List<Json>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ImportDialog(existing, select),
);

class _ImportDialog extends StatefulWidget {
  final List<Json> existing;
  final Future<List<_Picked>> Function() select;
  const _ImportDialog(this.existing, this.select);
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  var cancelled = false;
  String? problem;
  String detail = '正在等待选择…';
  double? progress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run();
    });
  }

  Future<void> _run() async {
    setState(() {
      problem = null;
      detail = '正在等待选择…';
      progress = null;
    });
    var selected = <_Picked>[];
    try {
      selected = await widget.select();
      if (!mounted || cancelled) return;
      if (selected.isEmpty) {
        Navigator.pop(context);
        return;
      }
      final store = await AttachmentStore.open();
      final imported = await store.importFiles(
        selected.map((e) => e.source).toList(),
        existing: widget.existing,
        cancelled: () => cancelled || !mounted,
        progress: (name, index, fraction) {
          if (mounted && !cancelled) {
            setState(() {
              detail = '${index + 1} / ${selected.length}  $name';
              progress = (index + fraction) / selected.length;
            });
          }
        },
      );
      if (!mounted || cancelled) {
        await deleteAttachments(imported, store: store);
        return;
      }
      Navigator.pop(context, imported);
    } catch (e) {
      if (mounted && !cancelled) {
        setState(() {
          problem = e is AttachmentException
              ? e.message
              : '无法打开相机或文件，请检查应用权限后重试';
        });
      }
    } finally {
      await _discardPickerCache(selected);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<List<Json>>(
    onPopInvokedWithResult: (didPop, result) {
      if (didPop && result == null) cancelled = true;
    },
    child: AlertDialog(
      scrollable: true,
      title: Text(problem == null ? '添加附件' : '未能添加附件'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (problem == null) ...[
            LinearProgressIndicator(value: progress, semanticsLabel: '附件导入进度'),
            const SizedBox(height: 12),
          ],
          Text(problem ?? detail),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (problem != null)
          FilledButton(onPressed: _run, child: const Text('重试')),
      ],
    ),
  );
}
