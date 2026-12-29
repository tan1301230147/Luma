import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/services/speech/engine.dart';

void main() {
  test('朗读期间保持设备运行，旧任务重复释放不会影响下一条', () {
    final timeouts = <Duration?>[];
    final device = SpeechDevice(timeouts.add);
    final first = device.hold();
    final next = device.hold();
    first();
    first();
    expect(timeouts, [null]);
    next();
    expect(timeouts, [null, const Duration(milliseconds: 500)]);
    final later = device.hold();
    next();
    expect(timeouts.last, isNull);
    later();
    expect(timeouts.last, const Duration(milliseconds: 500));
  });

  test('不同停顿不影响有效语音均衡，极弱段不限增益', () {
    for (final level in [.8, .2, .02, .001]) {
      final gap = level < .1 ? 1200 : 100;
      final pcm = Float32List(2000 + gap)
        ..fillRange(0, 1000, level)
        ..fillRange(1000 + gap, 2000 + gap, -level);
      final output = prepareSpeech(pcm, 1000);
      expect(output.first, closeTo(.1, 1e-6));
      expect(output.last, closeTo(-.1, 1e-6));
      expect(output.sublist(1000, 1000 + gap), everyElement(0));
    }
  });

  test('孤立峰值只限制附近增益', () {
    final pcm = Float32List(3000)
      ..fillRange(0, 3000, .01)
      ..[1800] = -.5;
    final output = prepareSpeech(pcm, 1000);
    expect(output[1800], closeTo(-.95, 1e-6));
    expect(output.first, closeTo(.1, 1e-6));
    expect(output.last, output.first);
  });

  test('静音和微弱残留不放大，拒绝非法采样', () {
    for (final level in [0.0, .000001]) {
      final pcm = Float32List(1000)..fillRange(0, 1000, level);
      expect(prepareSpeech(pcm, 1000), everyElement(closeTo(level, 1e-10)));
    }
    expect(
      () => prepareSpeech(Float32List.fromList([double.nan]), 1000),
      throwsFormatException,
    );
  });

  for (final rate in [24000, 44100]) {
    test('断流保护只补足首尾静音，原声的首尾和幅度保持完整 $rate', () {
      final frames = (rate * .005).ceil();
      final input = Float32List(1000)..fillRange(3, 993, .25);
      final result = SpeechTimeline(1).append(input, rate, 0).samples;
      expect(result.length, 990 + 2 * frames);
      expect(result.take(frames), everyElement(0));
      expect(result.sublist(frames, frames + 990), everyElement(.25));
      expect(result.skip(frames + 990), everyElement(0));
      expect(SpeechTimeline(1).append(result, rate, 0).samples, same(result));
    });

    test('弱开头和持续变弱的中段提前均衡，停顿与入队波形不变 $rate', () {
      final pcm = Float32List(3 * rate);
      for (var i = 0; i < pcm.length; i++) {
        final t = i / rate;
        final level = switch (t) {
          < .4 => .02,
          < 1.2 => .8,
          < 2 => .04,
          < 2.2 => 0.0,
          _ => .3,
        };
        pcm[i] = level * math.cos(2 * math.pi * 250 * t);
      }
      final audio = prepareSpeech(pcm, rate);
      expect(audio.first, closeTo(math.sqrt(.02), .005));
      for (final start in [0, .5, 1.5, 2.3]) {
        final offset = (start * rate).round();
        final count = rate ~/ 4;
        var energy = 0.0;
        for (var i = offset; i < offset + count; i++) {
          energy += audio[i] * audio[i];
        }
        expect(math.sqrt(energy / count), closeTo(.1, .005));
      }
      expect(audio.sublist(2 * rate, 22 * rate ~/ 10), everyElement(0));
      expect(
        audio.map((x) => x.abs()).reduce(math.max),
        lessThanOrEqualTo(.95),
      );
      final output = SpeechTimeline(1).append(audio, rate, 0).samples;
      final start = output.indexOf(audio[1]) - 1;
      expect(output.sublist(start, start + audio.length), orderedEquals(audio));
    });
  }

  test('短促的自然重音保持比例，停顿中的底噪不单独提升', () {
    final pcm = Float32List(1600)
      ..fillRange(0, 400, .02)
      ..fillRange(120, 180, .06)
      ..fillRange(400, 1200, .00002)
      ..fillRange(1200, 1600, .4);
    final audio = prepareSpeech(pcm, 1000);
    expect(audio[150] / audio[100], closeTo(3, .0001));
    expect(audio[800].abs(), lessThan(.001));
    expect(audio.last, closeTo(.1, 1e-6));
  });

  test('200 毫秒内测量一次，前后相邻区域分别补偿', () {
    final pcm = Float32List(400)
      ..fillRange(0, 200, .02)
      ..fillRange(200, 400, .2);
    final out = prepareSpeech(pcm, 1000);
    expect(out.first, closeTo(.1, 1e-6));
    expect(out.last, closeTo(.1, 1e-6));
  });

  test('收尾处的短促残留不会独立放大到正文响度', () {
    final pcm = Float32List(540)
      ..fillRange(0, 400, .4)
      ..fillRange(400, 440, .01)
      ..fillRange(440, 540, .003);
    final audio = prepareSpeech(pcm, 1000);
    expect(audio.last.abs(), lessThan(.002));
    expect(audio[420].abs(), lessThan(.005));
  });

  test('停顿后的轻声从第一个采样生效，衰减尾音不独立提亮', () {
    final pcm = Float32List(800)
      ..fillRange(0, 200, .5)
      ..fillRange(400, 600, .02)
      ..fillRange(600, 620, .015)
      ..fillRange(620, 720, .006)
      ..fillRange(720, 800, .003);
    final audio = prepareSpeech(pcm, 1000);
    expect(audio[400], closeTo(.1, 1e-6));
    expect(audio[650], lessThan(.04));
    expect(audio[799], lessThan(.02));
  });

  test('首字跨过分析窗口时提前使用后续语音增益', () {
    final pcm = Float32List(800)
      ..fillRange(0, 200, .4)
      ..fillRange(550, 800, .02);
    final audio = prepareSpeech(pcm, 1000);
    expect(audio[550], closeTo(.1, 1e-6));
    expect(audio[600], closeTo(.1, 1e-6));
  });

  test('第一段还有十五秒，后台已经可以生成下一段', () {
    final buffer = SpeechBuffer(24000)..finishSegment(15 * 24000 * 4);
    expect(buffer.canGenerate(15 * 24000 * 4), isTrue);
  });

  test('时间轴扣除两段自带静音，语速只换算一次，强制切段不追加停顿', () {
    final pcm = Float32List(170)..fillRange(20, 120, .25);
    for (final speed in [1.0, 2.0]) {
      final timeline = SpeechTimeline(speed);
      for (final gap in [150, 300, 0]) {
        final next = timeline.append(pcm, 1000, gap);
        final expected = switch (gap) {
          150 => 0,
          300 => (150 / math.pow(speed, .6)).round() - 70,
          _ => (300 / math.pow(speed, .6)).round() - 70,
        };
        expect(next.extraPause, expected);
        expect(next.samples.sublist(expected), orderedEquals(pcm));
      }
      expect(timeline.append(pcm, 1000, 0).samples, same(pcm));
    }
  });

  test('十段满时等待，完整消费一段才补一段，长时间连续消费不累积', () {
    const size = 24000 * 4;
    final buffer = SpeechBuffer(24000);
    for (var i = 0; i < 10; i++) {
      expect(buffer.canGenerate(i * size), isTrue);
      buffer.finishSegment(size);
    }
    for (var i = 0; i < 1000; i++) {
      expect(buffer.canGenerate(9 * size + 4), isFalse);
      expect(buffer.canGenerate(9 * size), isTrue);
      buffer.finishSegment(size);
    }
    expect(buffer.canGenerate(0), isTrue);
  });

  test('长片段和高采样率受两分钟和 12 MiB 限制', () {
    expect(SpeechBuffer(24000).canGenerate(120 * 24000 * 4), isFalse);
    expect(SpeechBuffer(48000).canGenerate(12 * 1024 * 1024), isFalse);
  });

  test('只缩短过长的首尾静音，保留中间断句', () {
    final pcm = Float32List(2000)
      ..fillRange(500, 800, 0.1)
      ..fillRange(1200, 1500, 0.1);
    final audio = prepareSpeech(pcm, 1000);
    expect(audio.length, 1070);
    expect(audio.where((x) => x != 0), hasLength(600));
    expect(audio.sublist(400, 700), everyElement(0));
  });
}
