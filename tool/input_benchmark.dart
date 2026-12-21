// flutter test --no-pub -r expanded tool/input_benchmark.dart
// Host Debug UI-thread wall time, excluding native keyboard and GPU timing.
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/reply.dart';
import 'package:luma_agent/shared/markdown/view.dart';
import 'package:material_ui/material_ui.dart';

import '../test/chat_widgets/input_replay.dart';

const _tick = Duration(microseconds: 16667);
const _samples = int.fromEnvironment('INPUT_SAMPLES', defaultValue: 20);
final _cases = {
  'short': '合成回答，便于对照短文。',
  'long': '这是一段固定的合成中文回复。模拟在阅读较长的回答时，输入下一条问题或取消正在组合的文字。\n\n' * 80,
  'mixed':
      ('这是一段固定的合成中文回复。包含下方表格与示例代码。\n\n'
          '| 项目 | 数量 |\n|---|---|\n| 甲 | 12 |\n| 乙 | 8 |\n\n'
          '```dart\nfinal count = 12 + 8;\n```\n\n') *
      18,
};

int _p95(List<int> samples) =>
    (samples.toList()..sort())[(samples.length * .95).ceil() - 1];

class _Stats {
  final focus = <int>[], cancel = <int>[];
  final frames = <int>[], build = <int>[], layout = <int>[], paint = <int>[];
  int bodies = 0;
  int moves = 0;

  void report(String name) {
    final over = frames.where((us) => us > _tick.inMicroseconds).length;
    debugPrint(
      'INPUT $name focus=${_p95(focus)} cancel=${_p95(cancel)} '
      'frame=${_p95(frames)} over=$over/${frames.length} '
      'build=${_p95(build)} layout=${_p95(layout)} paint=${_p95(paint)} '
      'markdown=$bodies scroll=$moves',
    );
  }
}

// Measure the framework's actual drawFrame without pumping partial frames.
// Lazy sliver builds and LayoutBuilder are charged to layout.
class _Binding extends AutomatedTestWidgetsFlutterBinding {
  final wallClock = Stopwatch()..start();
  _Stats? stats;
  int start = 0;

  @override
  PipelineOwner createRootPipelineOwner() => _Pipeline(this);

  @override
  void drawFrame() {
    start = wallClock.elapsedMicroseconds;
    super.drawFrame();
    stats?.frames.add(wallClock.elapsedMicroseconds - start);
  }
}

final class _Pipeline extends PipelineOwner {
  _Pipeline(this.binding)
    : super(onSemanticsUpdate: (update) => update.dispose());
  final _Binding binding;

  @override
  void flushLayout() {
    final start = binding.wallClock.elapsedMicroseconds;
    binding.stats?.build.add(start - binding.start);
    super.flushLayout();
    binding.stats?.layout.add(binding.wallClock.elapsedMicroseconds - start);
  }

  @override
  void flushPaint() {
    final start = binding.wallClock.elapsedMicroseconds;
    super.flushPaint();
    binding.stats?.paint.add(binding.wallClock.elapsedMicroseconds - start);
  }
}

Future<void> _cycle(
  InputReplay page,
  _Binding binding,
  _Stats stats, {
  required bool paused,
  required bool stream,
}) async {
  final w = page.w;
  final target = w.getCenter(find.byType(TextField));
  final scroll = page.follow.scroll;
  final offset = scroll.offset;
  final focus = page.field.focusNode!;
  binding.stats = stats;
  for (var i = 0; i < 14; i++) {
    final watch = Stopwatch()..start();
    if (i == 0) await w.tapAt(target, kind: PointerDeviceKind.mouse);
    if (i == 1) w.testTextInput.updateEditingValue(InputReplay.composing);
    if (i == 2 && stream) page.request.step.emit('续');
    if (i == 7) {
      w.testTextInput.updateEditingValue(InputReplay.draft);
      focus.unfocus();
    }
    final inset = (i < 7 ? i + 1 : 13 - i) * 48.0;
    w.view.viewInsets = FakeViewPadding(bottom: inset);
    await w.pump(_tick);
    if (i == 0) stats.focus.add(watch.elapsedMicroseconds);
    if (i == 7) stats.cancel.add(watch.elapsedMicroseconds);
    if (i == 0 || i == 7) expect(focus.hasFocus, i == 0);
    if (i == 6) expect(page.field.controller!.value, InputReplay.composing);
    if (i == 6 && !paused) {
      expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
    }
    if (paused) expect(scroll.offset, closeTo(offset, 1));
  }
  binding.stats = null;
  expect(page.field.controller!.value, InputReplay.draft);
  // Drain the worker between cycles so a late parse never becomes part of
  // an arbitrary keyboard event. Measure parsing independently below.
  if (stream) {
    await page.parsed(page.request.step.output.toString());
    await w.pump(const Duration(milliseconds: 400));
    await w.pump();
  } else {
    await w.pumpAndSettle();
  }
  if (paused) {
    expect(scroll.offset, closeTo(offset, 1));
  } else {
    expect(scroll.position.extentAfter, lessThanOrEqualTo(1));
  }
}

void main() {
  final binding = _Binding();
  _markdownScale(binding);
  for (final entry in _cases.entries) {
    final name = entry.key, text = entry.value;
    test('$name parser', () async {
      final ffi = <int>[], tree = <int>[], worker = <int>[];
      for (var i = -3; i < _samples; i++) {
        final watch = Stopwatch()..start();
        final events = parseMessage((text, true));
        if (i >= 0) ffi.add(watch.elapsedMicroseconds);
        watch.reset();
        final doc = Node.tree(events);
        if (i >= 0) tree.add(watch.elapsedMicroseconds);
        expect(doc.children, isNotEmpty);
        watch.reset();
        final result = await compute(parseMessage, (text, true));
        if (i >= 0) worker.add(watch.elapsedMicroseconds);
        expect(result.length, events.length);
      }
      debugPrint(
        'PARSE $name chars=${text.length} ffi+codec=${_p95(ffi)} '
        'tree=${_p95(tree)} worker=${_p95(worker)}',
      );
    });
    for (final stream in [false, true]) {
      final mode = stream ? 'stream' : 'final';
      testWidgets('$name $mode', (w) async {
        final page = InputReplay(w);
        await page.start();
        page.request.step.emit(text);
        if (!stream) page.request.finish();
        await page.parsed(text);
        final previous = debugOnRebuildDirtyWidget;
        addTearDown(() {
          debugOnRebuildDirtyWidget = previous;
          binding.stats = null;
        });
        debugOnRebuildDirtyWidget = (element, built) {
          if (element.widget is MarkdownView) binding.stats?.bodies++;
          previous?.call(element, built);
        };
        page.follow.scroll.addListener(() => binding.stats?.moves++);
        for (final paused in [false, true]) {
          if (paused) await page.pause();
          final label = '$name $mode ${paused ? "paused" : "bottom"}';
          final cold = _Stats(), warm = _Stats(), measured = _Stats();
          for (var i = -3; i < _samples; i++) {
            await _cycle(
              page,
              binding,
              i == -3
                  ? cold
                  : i < 0
                  ? warm
                  : measured,
              paused: paused,
              stream: stream,
            );
          }
          cold.report('$label first');
          measured.report('$label warm');
        }
        if (stream) {
          await w.tap(find.byTooltip('停止生成'));
          await w.pumpAndSettle();
          expect(page.request.stopped, isTrue);
        }
        debugPrint(
          'MEM $name $mode rss=${ProcessInfo.currentRss} peak=${ProcessInfo.maxRss}',
        );
        await w.pumpWidget(const SizedBox.shrink());
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
    }
  }
  testWidgets('render changed replies', (w) async {
    // At this point an actual parse result has arrived. Keep its frame out of
    // the keyboard-only sample and measure that work independently.
    final page = InputReplay(w);
    await page.start();
    final previous = debugOnRebuildDirtyWidget;
    addTearDown(() {
      debugOnRebuildDirtyWidget = previous;
      binding.stats = null;
    });
    final all = _Stats();
    binding.stats = all;
    int? index;
    var text = '';
    debugOnRebuildDirtyWidget = (element, built) {
      final body = element.widget;
      if (body is MarkdownView && body.root != null && body.fallback == text) {
        index ??= all.frames.length;
      }
      previous?.call(element, built);
    };
    Future<int> render(String delta) async {
      index = null;
      text += delta;
      page.request.step.emit(delta);
      await page.parsed(text);
      return all.frames[index!];
    }

    final first = await render('首');
    final mixed = await render('\n\n${_cases['mixed']}');
    final updated = <int>[];
    for (var i = -3; i < _samples; i++) {
      final frame = await render('续');
      if (i >= 0) updated.add(frame);
    }
    debugPrint(
      'RENDER first=$first mixed=$mixed delta=${_p95(updated)} '
      'over=${updated.where((us) => us > _tick.inMicroseconds).length}/$_samples',
    );
    binding.stats = null;
    await w.tap(find.byTooltip('停止生成'));
    await w.pumpAndSettle();
    expect(page.request.stopped, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

// Keep first paint and the worst following mount/layout frame separate.
// Run with --plain-name "markdown scale". All times in microseconds.
void _markdownScale(_Binding binding) {
  const unit = '这是一段固定的合成中文回复。模拟在阅读较长的回答时，输入下一条问题或取消正在组合的文字。';
  final cases = {
    'mixed18': _cases['mixed']!,
    'p80': ('$unit\n\n') * 80,
    'p400': ('$unit\n\n') * 400,
    'p40long': ('${unit * 10}\n\n') * 40,
    'p1000': ('$unit\n\n') * 1000,
    'one': unit * 400,
    'code': '```dart\n${'final count = 12 + 8;\n' * 800}',
    'table': '| 项目 | 数量 |\n|---|---|\n${'| 乙 | 12 |\n' * 100}| 甲 | 3',
    'tableDone': '| 项目 | 数量 |\n|---|---|\n${'| 乙 | 12 |\n' * 100}\n末尾',
  };
  for (final e in cases.entries) {
    testWidgets('markdown scale ${e.key}', (w) async {
      final page = InputReplay(w);
      await page.start();
      final previous = debugOnRebuildDirtyWidget;
      addTearDown(() {
        debugOnRebuildDirtyWidget = previous;
        binding.stats = null;
      });
      final all = _Stats();
      binding.stats = all;
      int? index;
      var text = '';
      var streaming = true;
      debugOnRebuildDirtyWidget = (element, built) {
        final body = element.widget;
        if (body is MarkdownView &&
            body.root != null &&
            body.fallback == text &&
            body.streaming == streaming) {
          index ??= all.frames.length;
        }
        previous?.call(element, built);
      };
      Future<int> render(String delta) async {
        index = null;
        text += delta;
        page.request.step.emit(delta);
        await page.parsed(text);
        // The progress indicator keeps ticking until the request finishes.
        for (var i = 0; i < 6; i++) {
          await w.pump(_tick);
        }
        expect(page.follow.scroll.position.extentAfter, lessThanOrEqualTo(1));
        return index!;
      }

      await render('首\n\n');
      final initial = await render(e.value);
      final initialPeak = all.frames
          .skip(initial)
          .reduce((a, b) => a > b ? a : b);
      final samples = <int>[], peaks = <int>[];
      for (var i = -3; i < 20; i++) {
        final v = await render('续');
        if (i >= 0) {
          samples.add(all.frames[v]);
          peaks.add(all.frames.skip(v).reduce((a, b) => a > b ? a : b));
        }
      }
      index = null;
      streaming = false;
      page.request.finish();
      for (var i = 0; i < 250 && index == null; i++) {
        await w.pump(const Duration(milliseconds: 50));
        await w.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      expect(index, isNotNull);
      samples.sort();
      debugPrint(
        'RESULT ${e.key} chars=${e.value.length} init=${all.frames[initial]} initialPeak=$initialPeak med=${samples[9]} p95=${_p95(samples)} over=${samples.where((t) => t > 16667).length} peakP95=${_p95(peaks)} final=${all.frames[index!]}',
      );
      binding.stats = null;
      await w.pumpAndSettle();
      await w.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
}
