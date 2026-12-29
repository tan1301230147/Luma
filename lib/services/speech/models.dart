import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

enum SpeechModel {
  melo(
    '中英双语 · 清晰版',
    'MeloTTS zh-en',
    'vits-melo-tts-zh_en',
    167218472,
    '826530766943389dad1512371db97997f51676922039268178105d79b5db8217',
  ),
  kokoro(
    '自然中文 · 标准版',
    'Kokoro v1.1',
    'kokoro-multi-lang-v1_1',
    364828737,
    '6875844c082121da6e448dcb1e7f22f579042589e48611907a7d4913e88bed62',
  );

  const SpeechModel(this.title, this.label, this.id, this.bytes, this.digest);
  final String title, label, id, digest;
  final int bytes;
  int get speakers => this == melo ? 1 : 103;
  Uri get url => Uri.https(
    'github.com',
    '/k2-fsa/sherpa-onnx/releases/download/tts-models/$id.tar.bz2',
  );
  Directory folder(Directory root) => Directory(p.join(root.path, id));
  File partial(Directory root) => File(p.join(root.path, '$id.part'));
  List<String> get rules => this == melo
      ? ['phone.fst', 'date.fst', 'number.fst', 'new_heteronym.fst']
      : ['phone-zh.fst', 'date-zh.fst', 'number-zh.fst'];
  List<String> get files => [
    'model.onnx',
    'tokens.txt',
    ...rules,
    if (this == melo)
      'lexicon.txt'
    else ...[
      'lexicon-us-en.txt',
      'lexicon-zh.txt',
      'voices.bin',
    ],
  ];

  bool installed(Directory root) {
    final d = folder(root);
    try {
      if (!d.existsSync()) return false;
      final sizes = File(p.join(d.path, '.ready')).readAsLinesSync();
      return sizes.length == files.length + 1 &&
          sizes.first == digest &&
          files.indexed.every((pair) {
            final file = File(p.join(d.path, pair.$2));
            return file.lengthSync() > 0 &&
                file.lengthSync().toString() == sizes[pair.$1 + 1];
          });
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  sherpa.OfflineTts open(Directory dir) {
    String file(String name) => p.join(dir.absolute.path, name);
    // Windows also ships an older ONNX Runtime. Load the paired DLL first.
    if (Platform.isWindows) {
      final bin =
          sherpa.resolveSherpaOnnxPathSync() ??
          (Platform.environment.containsKey('FLUTTER_TEST')
              ? Directory(
                  'windows/flutter/ephemeral/.plugin_symlinks/sherpa_onnx_windows/windows/${Abi.current() == Abi.windowsArm64 ? 'arm64' : 'x64'}',
                ).absolute.path
              : File(Platform.resolvedExecutable).parent.path);
      DynamicLibrary.open(p.join(bin, 'onnxruntime.dll'));
      sherpa.initBindings(bin);
      if (!sherpa.getOnnxruntimeVersion().startsWith('1.28.')) {
        throw StateError('本机语音运行库不匹配');
      }
    } else {
      sherpa.initBindings();
    }
    final model = file('model.onnx'), tokens = file('tokens.txt');
    final config = this == melo
        ? sherpa.OfflineTtsModelConfig(
            numThreads: 2,
            vits: sherpa.OfflineTtsVitsModelConfig(
              model: model,
              tokens: tokens,
              lexicon: file('lexicon.txt'),
            ),
          )
        : sherpa.OfflineTtsModelConfig(
            numThreads: 2,
            kokoro: sherpa.OfflineTtsKokoroModelConfig(
              model: model,
              tokens: tokens,
              voices: file('voices.bin'),
              lexicon: [
                'lexicon-zh.txt',
                'lexicon-us-en.txt',
              ].map(file).join(','),
            ),
          );
    return sherpa.OfflineTts(
      sherpa.OfflineTtsConfig(
        model: config,
        ruleFsts: rules.map(file).join(','),
      ),
    );
  }

  Future<void> install(Directory root) => Isolate.run(() => _install(root));
  Future<void> _install(Directory root) async {
    final source = partial(root);
    if (await source.length() != bytes ||
        (await sha256.bind(source.openRead()).first).toString() != digest) {
      await source.delete();
      throw const FormatException('模型文件校验失败，请重新下载');
    }
    final stage = Directory(p.join(root.path, '$id.installing'));
    if (stage.existsSync()) stage.deleteSync(recursive: true);
    stage.createSync();
    try {
      final tar = p.join(stage.path, 'model.tar');
      final input = InputFileStream(source.path);
      try {
        final output = OutputFileStream(tar);
        try {
          if (!BZip2Decoder().decodeStream(input, output, verify: true)) {
            throw const FormatException();
          }
        } finally {
          output.closeSync();
        }
      } finally {
        input.closeSync();
      }
      final stream = InputFileStream(tar);
      try {
        final archive = TarDecoder().decodeStream(stream, verify: true);
        for (final item in archive) {
          if (item.isDirectory) continue;
          final parts = item.name.split('/');
          if (!item.isFile ||
              item.isSymbolicLink ||
              parts.first != id ||
              parts.length < 2 ||
              parts.any(
                (v) =>
                    v == '.' ||
                    v == '..' ||
                    v.isEmpty ||
                    v.contains('\\') ||
                    v.contains(':'),
              )) {
            throw const FormatException();
          }
          // Only keep runtime data and attribution files from the pinned archive.
          if (parts.length != 2 ||
              ![...files, 'LICENSE', 'README.md'].contains(parts.last)) {
            continue;
          }
          final out = File(p.joinAll([stage.path, ...parts]));
          out.parent.createSync(recursive: true);
          final sink = OutputFileStream(out.path);
          try {
            item.writeContent(sink);
          } finally {
            sink.closeSync();
          }
        }
      } finally {
        stream.closeSync();
      }
      final next = folder(stage);
      final lengths = files
          .map((name) => File(p.join(next.path, name)).lengthSync())
          .toList();
      if (lengths.any((size) => size == 0)) throw const FormatException();
      final tts = open(next);
      try {
        if (tts.sampleRate <= 0 || tts.numSpeakers != speakers) {
          throw const FormatException();
        }
      } finally {
        tts.free();
      }
      File(
        p.join(next.path, '.ready'),
      ).writeAsStringSync([digest, ...lengths].join('\n'), flush: true);
      final target = folder(root);
      if (target.existsSync()) target.deleteSync(recursive: true);
      next.renameSync(target.path);
      source.deleteSync();
    } finally {
      if (stage.existsSync()) stage.deleteSync(recursive: true);
    }
  }
}
