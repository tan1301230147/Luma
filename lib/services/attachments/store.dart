import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:archive/archive.dart' show ZipDirectory, InputMemoryStream;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import '../../data.dart';
import '../../file_vault.dart';

const attachmentCountLimit = 8;
const _mib = 1024 * 1024;
const _images = {'jpg', 'jpeg', 'png', 'webp', 'gif'};
const _documents = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'};
const _text = {
  'txt',
  'md',
  'markdown',
  'csv',
  'tsv',
  'json',
  'jsonl',
  'xml',
  'yaml',
  'yml',
  'toml',
  'log',
  'ini',
  'html',
  'htm',
  'css',
  'scss',
  'js',
  'mjs',
  'ts',
  'tsx',
  'jsx',
  'vue',
  'py',
  'java',
  'kt',
  'kts',
  'swift',
  'c',
  'cpp',
  'cc',
  'h',
  'hpp',
  'cs',
  'dart',
  'go',
  'rs',
  'rb',
  'php',
  'sql',
  'sh',
  'ps1',
  'lua',
  'r',
  'tex',
};
const attachmentExtensions = [..._images, ..._documents, ..._text];
final _id = RegExp(r'^[a-f0-9]{32}$');
final _random = Random.secure();
final _unsafe = RegExp(r'[\x00-\x1f\x7f/\\:\u202a-\u202e\u2066-\u2069]');

class AttachmentException implements Exception {
  final String message;
  final bool cancelled;
  const AttachmentException(this.message, {this.cancelled = false});
  @override
  String toString() => message;
}

void checkAttachmentCancellation(bool Function()? cancelled) {
  if (cancelled?.call() == true) {
    throw const AttachmentException('已取消附件处理', cancelled: true);
  }
}

typedef AttachmentSource = ({
  String name,
  Future<int?> Function() length,
  Stream<List<int>> Function() open,
});

/// Generated files follow the same size, decoder and atomic storage checks as uploads.
List<AttachmentSource> generatedImages(List<String> results) {
  final sources = <AttachmentSource>[];
  var total = 0;
  for (final (i, result) in results.indexed) {
    final data = result.replaceFirst(
      RegExp(r'^data:image/(png|jpeg|webp);base64,'),
      '',
    );
    total += data.length;
    if (data.length > 14 * _mib || total > 28 * _mib) {
      throw const AttachmentException('生成的图片过大，请降低分辨率或减少数量');
    }
    Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } on FormatException {
      throw const AttachmentException('无法解析生成的图片');
    }
    final extension = switch (lookupMimeType('', headerBytes: bytes)) {
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => throw const AttachmentException('生成的图片格式不受支持'),
    };
    sources.add((
      name: '生成图片${i + 1}.$extension',
      length: () async => bytes.length,
      open: () => Stream.value(bytes),
    ));
  }
  return sources;
}

String _extension(String name) =>
    p.extension(name).toLowerCase().replaceFirst('.', '');

(String, String) _type(String name) {
  final ext = _extension(name);
  if (_text.contains(ext)) {
    return (
      'text',
      switch (ext) {
        'md' || 'markdown' => 'text/markdown',
        'csv' => 'text/csv',
        _ => 'text/plain',
      },
    );
  }
  if (_images.contains(ext) || _documents.contains(ext)) {
    return (
      _images.contains(ext) ? 'image' : 'document',
      lookupMimeType(name)!,
    );
  }
  throw const AttachmentException(
    '请选择 JPG、PNG、WebP、静态 GIF、UTF-8 文本、代码、PDF 或 Office 文档',
  );
}

void validateAttachments(List<Json> items) {
  if (items.length > attachmentCountLimit) {
    throw const AttachmentException('每条消息最多添加 8 个附件');
  }
  var total = 0;
  for (final item in items) {
    final id = item['id'], name = item['name'], size = item['size'];
    if (id is! String ||
        !_id.hasMatch(id) ||
        name is! String ||
        _unsafe.hasMatch(name) ||
        name.length > 255 ||
        size is! int ||
        _type(name) != (item['kind'], item['mimeType'])) {
      throw const AttachmentException('附件信息有误，请重新选择');
    }
    if (size <= 0) throw const AttachmentException('无法添加空文件');
    if (size > 10 * _mib) throw const AttachmentException('单个附件不能超过 10 MiB');
    if (item['kind'] == 'text' && size > 256 * 1024) {
      throw const AttachmentException('文本附件不能超过 256 KiB，请分段添加');
    }
    total += size;
  }
  if (total > 20 * _mib) {
    throw const AttachmentException('每条消息的附件合计不能超过 20 MiB');
  }
}

Future<void> _validateContent(Json item, Uint8List bytes) async {
  if (bytes.length != item['size']) {
    throw const AttachmentException('附件大小已更改，请重新选择');
  }
  if (item['kind'] == 'text') {
    try {
      if (!bytes.contains(0) && utf8.decode(bytes).isNotEmpty) return;
    } on FormatException {
      // Report the same actionable error for binary and non-UTF-8 text.
    }
    throw const AttachmentException('请将文本转换为 UTF-8 后重新选择');
  }
  final valid = switch (_extension(item['name'])) {
    'docx' => await _office(bytes, 'word/document.xml'),
    'xlsx' => await _office(bytes, 'xl/workbook.xml'),
    'pptx' => await _office(bytes, 'ppt/presentation.xml'),
    'doc' || 'xls' || 'ppt' => _startsWith(bytes, [
      0xd0,
      0xcf,
      0x11,
      0xe0,
      0xa1,
      0xb1,
      0x1a,
      0xe1,
    ]),
    _ => lookupMimeType('', headerBytes: bytes) == item['mimeType'],
  };
  if (!valid) throw const AttachmentException('文件内容与格式不符，请重新选择');
  if (item['kind'] == 'image') await _checkImage(bytes);
}

/// Inspect the central directory only. Do not decompress untrusted content.
Future<bool> _office(Uint8List bytes, String mainPart) async {
  if (!_startsWith(bytes, [0x50, 0x4b, 3, 4])) return false;
  bool matches() {
    final required = {'[Content_Types].xml', mainPart};
    try {
      final headers = ZipDirectory().headers(
        InputMemoryStream(bytes),
        files: false,
        verify: true,
      );
      for (final header in headers) {
        required.remove(header.filename);
      }
      return required.isEmpty;
    } catch (_) {
      return false;
    }
  }

  return bytes.length > 256 * 1024 ? Isolate.run(matches) : matches();
}

Future<void> _checkImage(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width * descriptor.height > 50000000 ||
        descriptor.width > 16000 ||
        descriptor.height > 16000) {
      throw const AttachmentException('图片分辨率过高，请缩小后再添加');
    }
    codec = await descriptor.instantiateCodec(targetWidth: 1, targetHeight: 1);
    if (codec.frameCount != 1) throw const AttachmentException('请选择静态图片');
    (await codec.getNextFrame()).image.dispose();
  } on AttachmentException {
    rethrow;
  } catch (_) {
    throw const AttachmentException('图片损坏或无法解码，请重新选择');
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

bool _startsWith(Uint8List bytes, List<int> prefix) =>
    bytes.length >= prefix.length &&
    prefix.indexed.every((pair) => bytes[pair.$1] == pair.$2);

class AttachmentStore {
  final Directory directory;
  AttachmentStore(Directory vaultRoot)
    : directory = Directory(p.join(vaultRoot.path, 'session_attachments'));

  static Future<AttachmentStore> open() async {
    final base = Platform.isAndroid
        ? (await Vault.channel.invokeMethod<String>('directory'))!
        : desktopDirectory().path;
    return AttachmentStore(Directory(p.join(base, 'v2')));
  }

  Future<void> _checkDirectory({bool create = false}) async {
    for (final dir in [directory.parent, directory]) {
      if (await FileSystemEntity.isLink(dir.path)) {
        throw const AttachmentException('附件目录不可用，请检查本地存储');
      }
    }
    if (create) await directory.create(recursive: true);
  }

  /// The file name is generated here. Picker paths never enter metadata.
  File _file(String id) => File(p.join(directory.path, id));

  /// Imports a selection atomically from the composer's point of view. Retrying
  /// a mixed selection after cancellation or failure never duplicates a file.
  Future<List<Json>> importFiles(
    List<AttachmentSource> sources, {
    List<Json> existing = const [],
    bool Function()? cancelled,
    void Function(String name, int index, double fraction)? progress,
  }) async {
    if (sources.length + existing.length > attachmentCountLimit) {
      throw const AttachmentException('每条消息最多添加 8 个附件');
    }
    final saved = <Json>[];
    try {
      await _checkDirectory(create: true);
      for (final (index, source) in sources.indexed) {
        checkAttachmentCancellation(cancelled);
        final name = p.basename(source.name.replaceAll('\\', '/')).trim();
        final (kind, mimeType) = _type(name);
        final size = await source.length().timeout(const Duration(seconds: 30));
        if (size == null) {
          throw const AttachmentException('无法获取文件大小，请先下载到本地再添加');
        }
        final item = <String, dynamic>{
          'id': List.generate(
            16,
            (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join(),
          'name': name,
          'mimeType': mimeType,
          'size': size,
          'kind': kind,
        };
        validateAttachments([...existing, ...saved, item]);
        checkAttachmentCancellation(cancelled);
        progress?.call(name, index, 0);
        final data = BytesBuilder(copy: false);
        await for (final chunk in source.open().timeout(
          const Duration(seconds: 30),
        )) {
          checkAttachmentCancellation(cancelled);
          if (data.length + chunk.length > size) {
            throw const AttachmentException('文件大小已更改，请重新选择');
          }
          data.add(chunk);
          progress?.call(name, index, data.length / size);
        }
        checkAttachmentCancellation(cancelled);
        final bytes = data.takeBytes();
        await _validateContent(item, bytes);
        final file = _file(item['id']);
        await file.create(exclusive: true);
        saved.add(item);
        await file.writeAsBytes(bytes, flush: true);
        checkAttachmentCancellation(cancelled);
      }
      return saved;
    } catch (e) {
      await deleteAttachments(saved, store: this);
      if (e is AttachmentException) rethrow;
      throw const AttachmentException('附件导入失败，请检查文件读取权限和可用空间后重试');
    }
  }

  Future<File> checkedFile(Json item) async {
    validateAttachments([item]);
    try {
      await _checkDirectory();
      final file = _file(item['id']);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const AttachmentException('本地附件找不到了，请重新添加或新建对话');
      }
      if (await file.length() != item['size']) {
        throw const AttachmentException('附件大小已更改，请重新添加');
      }
      return file;
    } on FileSystemException {
      throw const AttachmentException('无法读取本地附件，请重新添加或新建对话');
    }
  }

  Future<Uint8List> read(Json item) async {
    final file = await checkedFile(item);
    try {
      final size = item['size'] as int;
      final bytes = await file
          .openRead(0, size + 1)
          .fold(
            BytesBuilder(copy: false),
            (builder, chunk) => builder..add(chunk),
          );
      final data = bytes.takeBytes();
      await _validateContent(item, data);
      return data;
    } on FileSystemException {
      throw const AttachmentException('无法读取本地附件，请重新添加或新建对话');
    }
  }
}

/// Call only after saving the changed history. A draft made from a branch can
/// still refer to a file whose original message has been removed.
Future<void> deleteAttachments(
  Iterable<Json> removed, {
  Iterable<Json> retained = const [],
  AttachmentStore? store,
}) async {
  final keep = retained.map((e) => e['id']).toSet();
  final ids = removed
      .map((e) => e['id'])
      .whereType<String>()
      .where(_id.hasMatch)
      .where((id) => !keep.contains(id))
      .toSet();
  if (ids.isEmpty) return;
  store ??= await AttachmentStore.open();
  await store._checkDirectory();
  var failed = false;
  for (final id in ids) {
    final file = store._file(id);
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    } on FileSystemException {
      failed = true;
    }
  }
  if (failed) throw const AttachmentException('部分本地附件无法清理，请检查存储权限');
}

/// At startup, only after a complete, error-free restore and before any picks.
/// This reclaims interrupted imports and files left by temporary chats.
Future<void> pruneAttachments(
  Iterable<Json> retained, {
  required AttachmentStore store,
}) async {
  final references = retained.toList();
  for (final item in references) {
    if (item['id'] is! String || !_id.hasMatch(item['id'])) {
      throw const AttachmentException('附件索引不完整，已跳过清理');
    }
  }
  await store._checkDirectory();
  if (!await store.directory.exists()) return;
  final managed = <Json>[];
  await for (final entry in store.directory.list(followLinks: false)) {
    if (entry is! File) continue;
    final name = p.basename(entry.path);
    if (_id.hasMatch(name)) managed.add({'id': name});
  }
  await deleteAttachments(managed, retained: references, store: store);
}
