import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'skill_store.dart';

const maxSkillDownload = 12 * 1024 * 1024;
const _tooLarge = FormatException('技能包过大，请选择单个技能目录。每个文本文件最多 128 KB，总计 2 MB。');

bool _wanted(String path) {
  final parts = path.split('/');
  if (parts.any((s) => s.startsWith('.') || s == 'assets')) {
    return false;
  }
  final ref = parts.indexOf('references');
  final scripts = parts.indexOf('scripts');
  if (scripts != -1) {
    return ref == -1 && isSkillScript(parts.skip(scripts).join('/'));
  }
  if (parts.last == 'SKILL.md') return ref == -1;
  return ref != -1 && isReference(parts.skip(ref).join('/'));
}

Future<Uint8List> readSkillBytes(Stream<List<int>> parts, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final part in parts) {
    if (bytes.length + part.length > limit) throw _tooLarge;
    bytes.add(part);
  }
  return bytes.takeBytes();
}

/// Import previews are inert. Only [SkillStore.install] persists a chosen skill.
class SkillPackage {
  SkillPackage(this.source, {this.mirror = '', this.subdirectory = ''}) {
    if (subdirectory.isNotEmpty) checkedSkillPath(subdirectory);
  }

  final String source, mirror, subdirectory;
  final _files = <String, String>{};
  int _total = 0;

  bool _accepts(String path) =>
      (subdirectory.isEmpty || path.startsWith('$subdirectory/')) &&
      _wanted(
        subdirectory.isEmpty ? path : path.substring(subdirectory.length + 1),
      );

  void _add(String path, Uint8List bytes) {
    checkedSkillPath(path);
    if (!_accepts(path)) return;
    _total += bytes.length;
    if (bytes.length > maxSkillFile ||
        _total > maxSkillBundle ||
        _files.length >= maxSkillFiles) {
      throw _tooLarge;
    }
    if (_files.containsKey(path)) throw const FormatException('技能包中的文件名重复');
    try {
      _files[path] = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('请使用 UTF-8 编码的文本文件');
    }
  }

  List<LumaSkill> fromFiles(Map<String, Uint8List> files) {
    files.forEach(_add);
    return _previews();
  }

  Future<List<LumaSkill>> fromDirectory(Directory directory) async {
    var count = 0;
    Future<void> walk(Directory folder, String prefix, int depth) async {
      if (depth > 12) throw _tooLarge;
      await for (final entity in folder.list(followLinks: false)) {
        if (++count > 4096) throw _tooLarge;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final path = '$prefix$name';
        if (entity is Directory && name != 'assets') {
          await walk(entity, '$path/', depth + 1);
        } else if (entity is File && _accepts(path)) {
          _add(path, await readSkillBytes(entity.openRead(), maxSkillFile));
        }
      }
    }

    await walk(directory, '', 0);
    return _previews();
  }

  List<LumaSkill> fromBytes(Uint8List bytes, {bool github = false}) {
    if (bytes.length > maxSkillDownload) {
      throw const FormatException('下载或压缩包超过 12 MB');
    }
    if (!github && !(bytes.length >= 2 && bytes[0] == 80 && bytes[1] == 75)) {
      return fromFiles({'SKILL.md': bytes});
    }
    try {
      // Iterate the central directory before inflating anything, including symlinks.
      final input = InputMemoryStream(bytes);
      final headers = ZipDirectory().headers(input, verify: true);
      var count = 0;
      for (final header in headers) {
        if (++count > 8192) throw _tooLarge;
        final filename = header.filename;
        final directory = filename.endsWith('/');
        checkedSkillPath(
          directory ? filename.substring(0, filename.length - 1) : filename,
        );
        if ((header.externalFileAttributes >> 16) & 0xf000 == 0xa000) {
          throw const FormatException('技能包不能包含符号链接');
        }
        if (directory || filename.startsWith('__MACOSX/')) continue;
        final path = github ? filename.split('/').skip(1).join('/') : filename;
        if (path.isEmpty || !_accepts(path)) continue;
        if (header.uncompressedSize > maxSkillFile ||
            header.uncompressedSize < 0) {
          throw _tooLarge;
        }
        final file = header.file!;
        if (file.flags & 1 != 0 ||
            ![
              CompressionType.none,
              CompressionType.deflate,
            ].contains(file.compressionMethod) ||
            file.unsupportedMethod != null) {
          throw const FormatException('请使用未加密的普通 ZIP 压缩包');
        }
        file.verify = true;
        file.throwOnError = true;
        _add(path, file.getStream().toUint8List());
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('ZIP 校验失败，请重新选择文件');
    }
    return _previews();
  }

  List<LumaSkill> _previews() {
    final skills = <LumaSkill>[];
    for (final entry in _files.entries) {
      if (p.posix.basename(entry.key) != 'SKILL.md') continue;
      final prefix = entry.key.substring(
        0,
        entry.key.length - 'SKILL.md'.length,
      );
      final text = entry.value.replaceAll('\r\n', '\n');
      final delimiters = RegExp(
        r'^---[ \t]*$',
        multiLine: true,
      ).allMatches(text).take(2).toList();
      if (delimiters.length != 2 ||
          delimiters.first.start != 0 ||
          delimiters.last.start > 16384) {
        throw const FormatException('SKILL.md 需以两行 --- 包围的 YAML 开头');
      }
      Object? front;
      try {
        front = loadYaml(
          text.substring(delimiters.first.end, delimiters.last.start),
        );
      } catch (_) {
        throw const FormatException('SKILL.md 的 YAML 格式有误');
      }
      if (front is! YamlMap ||
          front['name'] is! String ||
          front['description'] is! String) {
        throw const FormatException(
          '请在 SKILL.md 的 YAML 中填写 name 和 description',
        );
      }
      skills.add(
        LumaSkill(
          name: (front['name'] as String).trim(),
          description: (front['description'] as String).trim(),
          body: text.substring(delimiters.last.end).trim(),
          source: source,
          folder: prefix.isEmpty ? '' : prefix.substring(0, prefix.length - 1),
          mirror: mirror,
          scripts: {
            for (final f in _files.entries)
              if (f.key.startsWith('${prefix}scripts/'))
                f.key.substring(prefix.length): f.value,
          },
          references: {
            for (final f in _files.entries)
              if (f.key.startsWith('${prefix}references/'))
                f.key.substring(prefix.length): f.value,
          },
        ),
      );
    }
    if (skills.isEmpty) throw const FormatException('所选位置没有 SKILL.md');
    return skills;
  }
}
