import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import '../../data.dart';
import '../../services/attachments/attachments.dart';
import '../../style.dart';

String _size(dynamic value) {
  if (value is! int || value < 1) return '大小未知';
  if (value < 1024) return '$value B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KiB';
  return '${(value / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

String _name(Json item) => item['name'] is String ? item['name'] : '未知附件';

IconData _icon(Json item) => switch (item['kind']) {
  'image' => Icons.image_outlined,
  'text' => Icons.subject_rounded,
  _ =>
    item['mimeType'] == 'application/pdf'
        ? Icons.picture_as_pdf_outlined
        : Icons.description_outlined,
};

class AttachmentStrip extends StatelessWidget {
  final List<Json> attachments;
  final ValueChanged<Json>? onRemove;
  final AttachmentStore? store;
  const AttachmentStrip(
    this.attachments, {
    this.onRemove,
    this.store,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final editable = onRemove != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = math.min(
          constraints.maxWidth,
          editable ? 236.0 : 220.0,
        );
        final tiles = [
          for (final item in attachments)
            _Tile(item, onRemove, maxWidth, store),
        ];
        if (!editable) {
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: tiles,
          );
        }
        final scroll = ScrollConfiguration.of(context);
        return ScrollConfiguration(
          behavior: scroll.copyWith(
            dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse},
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 8, children: tiles),
          ),
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  final Json item;
  final ValueChanged<Json>? remove;
  final double maxWidth;
  final AttachmentStore? store;
  const _Tile(this.item, this.remove, this.maxWidth, this.store);

  @override
  Widget build(BuildContext context) {
    final name = _name(item);
    final size = _size(item['size']);
    return SizedBox(
      width: maxWidth,
      child: Material(
        color: remove == null ? context.card : context.paper,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label: '预览附件 $name，$size',
                child: InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => _Preview(item, store),
                    ),
                  ),
                  child: ExcludeSemantics(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 56),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          if (maxWidth > 152) ...[
                            SizedBox.square(
                              dimension: 40,
                              child: item['kind'] == 'image'
                                  ? _Thumbnail(
                                      item,
                                      store,
                                      key: ValueKey(item['id']),
                                    )
                                  : Icon(_icon(item), color: context.accent),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  name,
                                  style: context.strong,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  size,
                                  style: context.small,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (remove != null)
              IconButton(
                tooltip: '移除附件 $name',
                onPressed: () => remove!(item),
                style: IconButton.styleFrom(minimumSize: const Size.square(48)),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
          ],
        ),
      ),
    );
  }
}

class _Thumbnail extends StatefulWidget {
  final Json item;
  final AttachmentStore? store;
  const _Thumbnail(this.item, this.store, {super.key});
  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  late final Future<File> file = _load();
  Future<File> _load() async =>
      (widget.store ?? await AttachmentStore.open()).checkedFile(widget.item);

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
    future: file,
    builder: (ctx, snapshot) {
      if (!snapshot.hasData) {
        return Icon(
          snapshot.hasError
              ? Icons.broken_image_outlined
              : Icons.image_outlined,
          color: ctx.secondary,
        );
      }
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image(
          image: ResizeImage(
            FileImage(snapshot.requireData),
            width: 144,
            height: 144,
            policy: ResizeImagePolicy.fit,
          ),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      );
    },
  );
}

class _Preview extends StatefulWidget {
  final Json item;
  final AttachmentStore? store;
  const _Preview(this.item, this.store);
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late Future<Uint8List> bytes = _load();
  bool saving = false;
  Future<Uint8List> _load() async =>
      (widget.store ?? await AttachmentStore.open()).read(widget.item);

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      final result = await FilePicker.saveFile(
        dialogTitle: '另存附件',
        fileName: _name(widget.item),
        mimeType: widget.item['mimeType'],
        bytes: await bytes,
      );
      if (mounted && result != null) toast(context, '附件已保存');
    } catch (_) {
      if (mounted) toast(context, '保存失败，请检查存储权限后重试');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final name = _name(item);
    return Scaffold(
      appBar: AppBar(title: const Text('附件预览')),
      body: SafeArea(
        child: FutureBuilder<Uint8List>(
          future: bytes,
          builder: (ctx, snapshot) {
            if (snapshot.hasError) {
              final error = snapshot.error;
              return Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        error is AttachmentException ? error.message : '附件读取失败',
                      ),
                      const SizedBox(height: 16),
                      prism.OutlinedButton(
                        onPressed: () => setState(() => bytes = _load()),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(semanticsLabel: '读取附件'),
              );
            }
            final data = snapshot.requireData;
            final details = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(name, style: ctx.strong),
                const SizedBox(height: 4),
                Text(
                  '${name.split('.').last.toUpperCase()} · ${_size(data.length)}',
                  style: ctx.small,
                ),
              ],
            );
            if (item['kind'] == 'image') {
              return Column(
                children: [
                  Expanded(
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 6,
                      child: Center(
                        child: Image(
                          image: ResizeImage(
                            MemoryImage(data),
                            width: 2560,
                            height: 2560,
                            policy: ResizeImagePolicy.fit,
                          ),
                          semanticLabel: name,
                          errorBuilder: (_, _, _) => const Text('无法解码图片，请重新选择'),
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * .25,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: details,
                    ),
                  ),
                ],
              );
            }
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    details,
                    const SizedBox(height: 20),
                    if (item['kind'] == 'text')
                      SelectableText(
                        utf8.decode(data),
                        style: const TextStyle(fontSize: 16, height: 1.55),
                      )
                    else ...[
                      const Text('此格式仅显示文件信息。可另存后使用设备上的阅读器查看。'),
                      const SizedBox(height: 16),
                      prism.FilledButton.icon(
                        onPressed: saving ? null : _save,
                        icon: const Icon(Icons.save_alt_rounded),
                        label: const Text('另存附件'),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
