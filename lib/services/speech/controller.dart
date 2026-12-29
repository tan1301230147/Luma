import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../data.dart';
import '../../file_vault.dart';
import 'models.dart';
import 'engine.dart';

class SpeechController extends ChangeNotifier {
  SpeechController(
    this.vault, {
    Directory? directory,
    this.output = LocalSpeech.new,
    this.notice,
  }) : root =
           directory ??
           (vault is FileVault ? Directory('${vault.root.path}/speech') : null);
  final Vault vault;
  final Directory? root;
  final SpeechOutput Function(SpeechJob, void Function(bool)) output;
  final void Function(String)? notice;
  final installed = <SpeechModel>{};
  final partial = <SpeechModel, int>{};
  SpeechModel? selected, downloading;
  bool automatic = false, installing = false;
  double volume = 1;
  int voice = 0;
  double speed = 1;
  String? error;
  bool _disposed = false;
  HttpClient? _client;
  bool _pause = false, _cancel = false;
  SpeechOutput? _audio;
  Object? playing, _stream;
  bool _autoPlaying = false;

  bool get configured => selected != null && installed.contains(selected);
  bool get busy => downloading != null;
  int get speaker => selected == SpeechModel.kokoro ? voice : 0;
  void _update() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    if (root == null) return;
    try {
      final data = await vault.read('speech');
      if (_disposed) return;
      for (final model in SpeechModel.values) {
        if (model.installed(root!)) installed.add(model);
        final file = model.partial(root!);
        if (file.existsSync()) partial[model] = file.lengthSync();
      }
      if (data is Map) {
        selected = installed.where((m) => m.id == data['model']).firstOrNull;
        automatic = configured && data['automatic'] == true;
        if (data['volume'] case final num n when n.isFinite) {
          volume = n.clamp(0, 1).toDouble();
        }
        if (data['speed'] case final num n) {
          speed = n.clamp(.75, 1.5).toDouble();
        }
        if (data['voice'] case final int n
            when n >= 0 && n < SpeechModel.kokoro.speakers) {
          voice = n;
        }
      }
    } catch (_) {
      error = '无法读取本机语音设置';
    }
    _update();
  }

  // Files may have been removed by the user or the system while suspended.
  void checkFiles() {
    final dir = root;
    if (dir == null || _disposed) return;
    final before = installed.length;
    installed.removeWhere((m) => !m.installed(dir));
    if (before == installed.length) return;
    if (selected != null && !configured) {
      select(null);
    } else {
      _update();
    }
  }

  void _save() {
    _update();
    unawaited(
      vault
          .save('speech', {
            'model': selected?.id,
            'automatic': automatic,
            'volume': volume,
            'speed': speed,
            'voice': voice,
          })
          .catchError((Object _) {
            error = '语音设置未能保存';
            _update();
          }),
    );
  }

  void select(SpeechModel? model) {
    if (model != null && !installed.contains(model)) return;
    stop();
    selected = model;
    if (model == null) automatic = false;
    _save();
  }

  void setSpeed(double value) {
    speed = value;
    _save();
  }

  void setVolume(double value, {bool save = true}) {
    if (!value.isFinite) return;
    volume = value.clamp(0.0, 1.0);
    _applyVolume();
    if (save) {
      _save();
    } else {
      _update();
    }
  }

  void _applyVolume() => _audio?.setVolume(volume);

  void setVoice(int value) {
    stop();
    voice = value;
    _save();
  }

  void toggle({Object? current, String text = ''}) {
    if (!configured) return;
    automatic = !automatic;
    if (!automatic && _autoPlaying) stop();
    if (automatic && current != null) {
      begin(current);
      append(current, text);
    }
    _save();
  }

  void begin(Object version) {
    stop();
    if (automatic && configured) _stream = version;
  }

  void append(Object version, String delta) {
    if (_disposed || _stream != version || delta.isEmpty) return;
    if (_audio == null) _start(version, auto: true);
    _audio?.add(delta);
  }

  void finish(Object version, {required bool stopped}) {
    if (_stream != version) return;
    _stream = null;
    if (stopped) {
      stop();
      return;
    }
    _audio?.add('', finished: true);
  }

  void read(Object version, String text) {
    if (playing == version) {
      stop();
      return;
    }
    stop();
    if (!configured || text.trim().isEmpty) return;
    _start(version);
    _audio?.add(text, finished: true);
  }

  void _start(Object version, {bool auto = false}) {
    if (!configured || _disposed) return;
    final m = selected!;
    if (root == null || !m.installed(root!)) {
      installed.remove(m);
      select(null);
      error = '语音模型文件不完整，请重新下载';
      notice?.call(error!);
      return;
    }
    error = null;
    _autoPlaying = auto;
    playing = version;
    final job = (model: m, root: root!, voice: speaker, speed: speed);
    final generation = ++_generation;
    _audio = output(job, (failed) {
      if (_disposed || generation != _generation) return;
      playing = null;
      _audio = null;
      _stream = null;
      if (failed) {
        error = '朗读失败，请检查语音模型和音频输出设备';
        notice?.call(error!);
      }
      _update();
    });
    _applyVolume();
    _update();
  }

  int _generation = 0;
  void stop() {
    _generation++;
    _stream = null;
    _audio?.stop();
    _audio = null;
    if (playing != null) {
      playing = null;
      _update();
    }
  }

  void pause({bool discard = false}) {
    if (installing) return;
    _pause = true;
    _cancel = discard;
    _client?.close(force: true);
  }

  Future<void> delete(SpeechModel m) async {
    if (busy || root == null) return;
    if (selected == m) select(null);
    try {
      final dir = m.folder(root!);
      if (await dir.exists()) await dir.delete(recursive: true);
      installed.remove(m);
      final part = m.partial(root!);
      if (await part.exists()) await part.delete();
      partial.remove(m);
    } catch (_) {
      error = '无法删除语音文件，请稍后重试';
    }
    _update();
  }

  Future<void> download(SpeechModel m) async {
    if (busy || root == null || installed.contains(m)) return;
    final file = m.partial(root!);
    _pause = false;
    _cancel = false;
    downloading = m;
    error = null;
    _update();
    try {
      await root!.create(recursive: true);
      var offset = await file.exists() ? await file.length() : 0;
      if (offset > m.bytes) {
        await file.delete();
        offset = 0;
      }
      if (offset < m.bytes && !_pause) {
        final client = _client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 25);
        final request = await client.getUrl(m.url);
        if (offset > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 50),
        );
        if (response.statusCode == 200) {
          offset = 0;
        } else if (response.statusCode != 206 ||
            response.headers.value(HttpHeaders.contentRangeHeader) !=
                'bytes $offset-${m.bytes - 1}/${m.bytes}') {
          throw const HttpException('下载请求失败');
        }
        if (response.contentLength >= 0 &&
            response.contentLength != m.bytes - offset) {
          throw const FormatException();
        }
        final sink = await file.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
        final watch = Stopwatch()..start();
        try {
          await for (final bytes in response.timeout(
            const Duration(seconds: 40),
          )) {
            if (_pause) break;
            offset += bytes.length;
            if (offset > m.bytes) throw const FormatException();
            await sink.writeFrom(bytes);
            if (watch.elapsedMilliseconds >= 150) {
              partial[m] = offset;
              _update();
              watch.reset();
            }
          }
        } finally {
          await sink.close();
        }
      }
      if (_pause || _disposed) return;
      if (offset != m.bytes) throw const HttpException('下载未完成');
      installing = true;
      partial[m] = m.bytes;
      _update();
      await m.install(root!);
      if (_disposed) return;
      installed.add(m);
      if (selected == null) select(m);
    } catch (e) {
      if (!_pause) {
        error = e is FormatException
            ? '模型校验失败，请重新下载'
            : installing
            ? '无法安装模型，请检查可用空间和设备兼容性'
            : '下载失败，请检查网络或可用空间后重试';
      }
    } finally {
      _client?.close(force: true);
      _client = null;
      try {
        if (_cancel && await file.exists()) await file.delete();
        if (await file.exists()) {
          partial[m] = await file.length();
        } else {
          partial.remove(m);
        }
      } catch (_) {
        error = '无法更新下载记录';
      }
      downloading = null;
      installing = false;
      _update();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    stop();
    super.dispose();
  }
}
