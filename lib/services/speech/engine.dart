import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import '../../native_core.dart';
import 'models.dart';

/// Takes ownership of the worker's PCM. Balance sustained changes
/// before enqueueing, leaving the playback volume independent of the queue.
Float32List prepareSpeech(Float32List samples, int rate) {
  if (samples.isEmpty || rate <= 0) return samples;
  var peak = 0.0;
  for (final x in samples) {
    if (!x.isFinite) throw const FormatException('无效语音采样');
    peak = math.max(peak, x.abs());
  }
  if (peak == 0) return samples;
  final threshold = math.min(.001, peak * .0005);
  final first = samples.indexWhere((s) => s.abs() >= threshold);
  final last = samples.lastIndexWhere((s) => s.abs() >= threshold);
  final audio = Float32List.sublistView(
    samples,
    math.max(0, first - rate * 20 ~/ 1000),
    math.min(samples.length, last + 1 + rate * 50 ~/ 1000),
  );

  _levelSpeech(audio, rate, peak);
  return audio;
}

// Analyse all 200 ms windows before playback. The first voiced sample uses
// the first region's gain, even when the model starts quietly.
void _levelSpeech(Float32List audio, int rate, double peak) {
  final frame = math.max(1, rate ~/ 50);
  final window = 10 * frame; // 200 ms at both supported sample rates.
  final gate = math.max(.0001, peak * .01);
  final gains = Float64List((audio.length + window - 1) ~/ window);

  final silence = Uint8List(gains.length);
  final onsets = <int>[];
  for (var i = 0; i < gains.length; i++) {
    final from = i * window;
    final to = math.min(from + window, audio.length);
    var energy = 0.0;
    var active = 0;
    var lastActive = from;
    var localPeak = 0.0;
    for (var start = from; start < to; start += frame) {
      final end = math.min(start + frame, to);
      var sum = 0.0;
      for (var j = start; j < end; j++) {
        final x = audio[j];
        sum += x * x;
        localPeak = math.max(localPeak, x.abs());
      }
      if (sum > gate * gate * (end - start)) {
        lastActive = end;
        energy += sum;
        active += end - start;
      }
    }

    // Don't turn a breath or a trailing fragment into a full-volume syllable.
    // A short transient can still reduce its own gain for peak protection.
    if (active == 0) silence[i] = 1;
    final previous = i == 0 ? 1.0 : gains[i - 1];
    var gain = active == 0 ? 1.0 : .1 / math.sqrt(energy / active);
    final trailing = i == gains.length - 1 && to - lastActive >= 3 * frame;
    if (active < 4 * frame && lastActive == to && i + 1 < gains.length) {
      // A syllable starting just before a window boundary needs lookahead.
      onsets.add(i);
    } else if ((active < 4 * frame || trailing) && gains.length > 1) {
      gain = math.min(gain, previous);
    }
    gains[i] = localPeak == 0 ? 1 : math.min(.95 / localPeak, gain);
  }

  for (final i in onsets.reversed) {
    gains[i] = math.min(gains[i], gains[i + 1]);
  }

  // Meet at the smaller gain to stay within each window's peak limit.
  // Never ramp from zero at the start of a new utterance.
  for (var i = 0; i < gains.length; i++) {
    final start = i * window;
    final end = math.min(start + window, audio.length);
    final gain = gains[i];
    final left = i == 0 || silence[i - 1] != 0 || silence[i] != 0
        ? gain
        : math.min(gain, gains[i - 1]);
    final right =
        i + 1 == gains.length || silence[i + 1] != 0 || silence[i] != 0
        ? gain
        : math.min(gain, gains[i + 1]);
    final width = math.min(rate ~/ 40, (end - start) ~/ 2);
    for (var j = start; j < end; j++) {
      var scale = gain;
      if (j - start < width && left < gain) {
        scale = _smoothGain(left, gain, (j - start) / width);
      } else if (end - 1 - j < width && right < gain) {
        scale = _smoothGain(right, gain, (end - 1 - j) / width);
      }
      audio[j] *= scale;
    }
  }
}

double _smoothGain(double a, double b, double t) =>
    a + (b - a) * t * t * (3 - 2 * t);

final _segments = openCore()
    .lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>, UintPtr, Uint8),
      Pointer<Utf8> Function(Pointer<Utf8>, int, int)
    >('luma_speech_segments');
final _free = openCore()
    .lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'luma_free',
    );

(int, List<(String, int)>) speechSegments(String text, bool finished) {
  final ptr = text.toNativeUtf8();
  Pointer<Utf8> result = nullptr;
  try {
    result = _segments(ptr, ptr.length, finished ? 1 : 0);
    if (result == nullptr) throw const FormatException();
    final data = jsonDecode(result.toDartString()) as List;
    return (
      data.first as int,
      [
        for (final pair in data.last as List)
          (pair[0] as String, pair[1] as int),
      ],
    );
  } finally {
    if (result != nullptr) _free(result);
    malloc.free(ptr);
  }
}

typedef SpeechAudio = ({int rate, Float32List samples, int extraPause});

/// SoLoud owns the PCM FIFO. Track only segment boundaries in bytes so that
/// consumed samples are released once, without a second queue of audio copies.
class SpeechBuffer {
  SpeechBuffer(this.rate);
  final int rate;
  final _ends = Queue<int>();
  int _sent = 0;
  int get capacity =>
      math.min(12 * 1024 * 1024, 120 * rate * Float32List.bytesPerElement);

  void finishSegment(int bytes) {
    _sent += bytes;
    _ends.add(_sent);
  }

  bool canGenerate(int bufferedBytes) {
    final consumed = _sent - bufferedBytes;
    while (_ends.isNotEmpty && _ends.first <= consumed) {
      _ends.removeFirst();
    }
    return _ends.length < 10 && bufferedBytes < capacity;
  }
}

typedef SpeechJob = ({
  SpeechModel model,
  Directory root,
  int voice,
  double speed,
});

/// Schedule silence in PCM frames, once per boundary. SoLoud 5.6.1
/// ramps five milliseconds on underrun. Put that ramp in existing silence
/// or pad only the missing frames, without scaling speech.
class SpeechTimeline {
  SpeechTimeline(this.speed);
  final double speed;
  int _remaining = 0;

  SpeechAudio append(Float32List pcm, int rate, int pauseMs) {
    final guard = (rate + 199) ~/ 200;
    var head = 0, tail = 0;
    while (head < pcm.length && pcm[head].abs() < .00001) {
      head++;
    }
    while (tail < pcm.length - head &&
        pcm[pcm.length - 1 - tail].abs() < .00001) {
      tail++;
    }
    final before = math.max(0, guard - head);
    final after = math.max(0, guard - tail);
    final extra = math.max(0, _remaining - head - before);
    final target = (pauseMs * rate / (1000 * math.pow(speed, .6))).round();
    _remaining = math.max(0, target - tail - after);
    final offset = extra + before;
    final samples = offset + after == 0
        ? pcm
        : (Float32List(offset + pcm.length + after)
            ..setRange(offset, offset + pcm.length, pcm));
    return (rate: rate, samples: samples, extraPause: extra);
  }
}

/// One native engine is owned by its isolate. Waiting for an acknowledgement
/// bounds prefetch even when the entire answer is available at once.
Future<void> _synthesize((SendPort, SpeechJob) request) async {
  final (out, job) = request;
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  try {
    final messages = StreamIterator(inbox);
    if (!await messages.moveNext() || messages.current == null) return;
    final engine = job.model.open(job.model.folder(job.root));
    try {
      var pending = '';
      final timeline = SpeechTimeline(job.speed);
      do {
        if (messages.current == null) return;
        final (delta, finished) = messages.current as (String, bool);
        pending += delta;
        final (used, lines) = speechSegments(pending, finished);
        pending = pending.substring(used);
        for (final (line, pauseMs) in lines) {
          final audio = engine.generate(
            text: line,
            sid: job.voice,
            speed: job.speed,
          );
          if (audio.samples.isEmpty) continue;
          final samples = prepareSpeech(audio.samples, audio.sampleRate);
          out.send(timeline.append(samples, audio.sampleRate, pauseMs));
          if (!await messages.moveNext() || messages.current == null) return;
        }
        if (finished) break;
        out.send('ready');
      } while (await messages.moveNext());
    } finally {
      engine.free();
    }
    out.send('done');
  } catch (_) {
    out.send('failed');
  } finally {
    inbox.close();
  }
}

abstract interface class SpeechOutput {
  void add(String delta, {bool finished = false});
  void setVolume(double volume);
  void stop();
}

/// SoLoud's idle timeout is device-wide, including across reinitializations.
/// Restore the 5.6.1 default only when the last reading has ended.
class SpeechDevice {
  SpeechDevice(this._setTimeout);
  final void Function(Duration?) _setTimeout;
  int _readings = 0;

  void Function() hold() {
    if (_readings == 0) _setTimeout(null);
    _readings++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (--_readings == 0) _setTimeout(const Duration(milliseconds: 500));
    };
  }
}

class LocalSpeech implements SpeechOutput {
  LocalSpeech(SpeechJob job, this.onEnd) {
    // Native generation is synchronous. Let a cancelled worker finish its
    // current call and free the model before opening another one.
    _workers = _workers.then((_) => _run(job));
  }

  static Future<void> _workers = Future<void>.value();

  Future<void> _run(SpeechJob job) async {
    if (_closed) return;
    final events = ReceivePort();
    try {
      _releaseDevice = _device.hold();
      await Isolate.spawn(
        _synthesize,
        (events.sendPort, job),
        onError: events.sendPort,
        onExit: events.sendPort,
      );
      await for (final event in events) {
        if (event == null) {
          if (!_draining) _end(true);
          break;
        }
        if (_closed) {
          if (event is SendPort) event.send(null);
          continue;
        }
        if (event == 'done') {
          _draining = true;
          unawaited(_drain());
        } else {
          await _receive(event);
        }
      }
    } catch (_) {
      _end(true);
    } finally {
      events.close();
    }
  }

  final void Function(bool failed) onEnd;
  final _text = StringBuffer();
  SendPort? _port;
  bool _closed = false, _finished = false, _ready = false, _draining = false;
  Timer? _timer;
  AudioSource? _source;
  SoundHandle? _handle;
  double _volume = 1;
  SpeechBuffer? _buffer;
  final _clock = Stopwatch()..start();
  int _queuedUntilUs = 0;
  static Future<void>? _init;
  static final _player = SoLoud.instance;
  static final _device = SpeechDevice(_player.setAudioDeviceIdleTimeout);
  void Function()? _releaseDevice;

  @override
  void setVolume(double volume) {
    if (_closed) return;
    _volume = volume;
    final handle = _handle;
    if (handle != null && _player.getIsValidVoiceHandle(handle)) {
      _player.setVolume(handle, volume);
    }
  }

  @override
  void add(String delta, {bool finished = false}) {
    if (_closed || _finished) return;
    _text.write(delta);
    _finished = finished;
    if (finished ||
        delta.contains(RegExp(r'[。！？；\n]')) ||
        _text.length >= 120) {
      _send();
    } else {
      _timer ??= Timer(const Duration(milliseconds: 350), _send);
    }
  }

  void _send() {
    _timer?.cancel();
    _timer = null;
    if (_closed || !_ready || (_text.isEmpty && !_finished)) return;
    _ready = false;
    _port!.send((_text.toString(), _finished));
    _text.clear();
  }

  Future<void> _receive(dynamic event) async {
    if (_closed) return;
    try {
      if (event is SendPort || event == 'ready') {
        if (event is SendPort) _port = event;
        _ready = true;
        _send();
      } else if (event is SpeechAudio) {
        if (!_player.isInitialized) {
          try {
            await (_init ??= _player.init());
          } finally {
            _init = null;
          }
        }
        if (_closed) return;
        final source = _source ??= _player.setBufferStream(
          sampleRate: event.rate,
          format: BufferType.f32le,
          bufferingType: BufferingType.released,
          bufferingTimeNeeds: 0.15,
          maxBufferSizeDuration: const Duration(minutes: 3),
        );
        final buffer = _buffer ??= SpeechBuffer(event.rate);
        if (buffer.rate != event.rate) throw const FormatException();
        // If synthesis ran late, elapsed silence already counts towards
        // the natural pause. Never skip protected edges or actual speech.
        final lateUs = math.max(0, _clock.elapsedMicroseconds - _queuedUntilUs);
        final skip = _player.getBufferSize(source) == 0
            ? math.min(event.extraPause, lateUs * event.rate ~/ 1000000)
            : 0;
        final bytes = Uint8List.sublistView(event.samples, skip);
        // An unusually long segment can exceed the remaining space. Feed it
        // incrementally, starting playback on the first write.
        var offset = 0;
        while (offset < bytes.length) {
          if (_closed) return;
          final free = buffer.capacity - _player.getBufferSize(source);
          if (free < math.min(event.rate * 4, bytes.length - offset)) {
            await Future<void>.delayed(const Duration(milliseconds: 80));
            continue;
          }
          final end = math.min(offset + free, bytes.length);
          _player.addAudioDataStream(
            source,
            Uint8List.sublistView(bytes, offset, end),
          );
          _handle ??= _player.play(source, volume: _volume);
          offset = end;
        }
        _queuedUntilUs =
            _clock.elapsedMicroseconds +
            _player.getBufferSize(source) * 1000000 ~/ (event.rate * 4);
        buffer.finishSegment(bytes.length);
        while (!_closed && !buffer.canGenerate(_player.getBufferSize(source))) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (!_closed) _port!.send(true);
      } else {
        _end(true);
      }
    } catch (_) {
      _end(true);
    }
  }

  Future<void> _drain() async {
    try {
      if (_source != null) {
        _player.setDataIsEnded(_source!);
        while (!_closed && _player.getIsValidVoiceHandle(_handle!)) {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }
      }
      _end(false);
    } catch (_) {
      _end(true);
    }
  }

  void _end(bool failed) {
    if (_closed) return;
    stop();
    onEnd(failed);
  }

  @override
  void stop() {
    if (_closed) return;
    _closed = true;
    _buffer = null;
    _text.clear();
    _timer?.cancel();
    _port?.send(null);
    try {
      if (_source case final source?) {
        unawaited(_player.disposeSource(source).catchError((Object _) {}));
      }
    } finally {
      _releaseDevice?.call();
      _releaseDevice = null;
    }
  }
}
