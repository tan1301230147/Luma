// Run with flutter test --no-pub tool/context_benchmark.dart -r expanded.
// Windows host. Timings cover planRequest only, including any native calls.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/request_plan.dart';

const _gateway = Gateway(
  url: 'https://example.invalid',
  prompt: '用中文回答。',
  modelOptions: {
    defaultModel: ModelOptions(
      contextWindow: 372 * tokensPerK,
      outputBudget: 32 * tokensPerK,
    ),
  },
);
const _question = '请根据上文总结要点。';
const _files = <Json>[
  {'kind': 'text', 'size': 2048},
  {'kind': 'image', 'size': 512000},
  {'kind': 'document', 'size': 24576},
];

Thread _history(int turns, {int repeats = 1, bool files = false}) {
  final history = Thread(_gateway.url);
  final body = '第一个要点涉及出行计划，第二个要点涉及预算。🚄\n' * repeats;
  for (var i = 0; i < turns; i++) {
    final turn = Turn(
      '第${i + 1}轮，请列出要点。',
      _gateway.model,
      attachments: files ? _files : const [],
    )..answer = '答${i + 1}：$body';
    history.turns.add(turn);
  }
  return history;
}

// GetProcessTimes reports process-wide kernel and user time in 100 ns units.
// Sample around all measured batches because Windows CPU timing is coarse.
typedef _FileTime = Pointer<Uint64>;
final _kernel = DynamicLibrary.open('kernel32.dll');
final _process = _kernel.lookupFunction<IntPtr Function(), int Function()>(
  'GetCurrentProcess',
)();
final _processTimes = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, _FileTime, _FileTime, _FileTime, _FileTime),
      int Function(int, _FileTime, _FileTime, _FileTime, _FileTime)
    >('GetProcessTimes');

int _cpuMicros() {
  final times = calloc<Uint64>(4);
  try {
    if (_processTimes(_process, times, times + 1, times + 2, times + 3) == 0) {
      throw StateError('GetProcessTimes failed');
    }
    return (times[2] + times[3]) ~/ 10;
  } finally {
    calloc.free(times);
  }
}

void _measure(
  String name,
  int batch,
  RequestPlan Function() plan, {
  required int messages,
  String? warning,
}) {
  const samples = 30;
  final result = plan();
  expect(result.messages, hasLength(messages));
  expect(result.messages.last['content'], _question);
  expect(result.warning, warning);
  int runBatch() {
    var total = 0;
    for (var i = 0; i < batch; i++) {
      total += plan().messages.length;
    }
    return total;
  }

  for (var i = 0; i < 8; i++) {
    expect(runBatch(), messages * batch);
  }
  final durations = <int>[];
  final timer = Stopwatch();
  final rss = ProcessInfo.currentRss;
  final cpu = _cpuMicros();
  var total = 0;
  for (var i = 0; i < samples; i++) {
    timer
      ..reset()
      ..start();
    total += runBatch();
    timer.stop();
    durations.add(timer.elapsedMicroseconds);
  }
  final cpuTime = _cpuMicros() - cpu;
  final change = ProcessInfo.currentRss - rss;
  durations.sort();
  expect(total, messages * batch * samples);
  final middle = samples ~/ 2;
  final median = (durations[middle - 1] + durations[middle]) / 2;
  final p95 = durations[(samples * .95).ceil() - 1];
  debugPrintSynchronously(
    '$name n=$batch samples=$samples messages=$messages '
    'median=${median}us p95=${p95}us '
    'cpuTotal=${cpuTime}us RSSChangeBytes=$change processPeakBytes=${ProcessInfo.maxRss}',
  );
}

void main() {
  test('local context planning benchmark', () {
    final empty = Thread(_gateway.url, id: '0' * 32);
    final rss = ProcessInfo.currentRss;
    final cold = Stopwatch()..start();
    final first = planRequest(empty, _question, const [], _gateway);
    cold.stop();
    debugPrintSynchronously(
      'cold=${cold.elapsedMicroseconds}us RSSChangeBytes=${ProcessInfo.currentRss - rss}',
    );
    expect(first.messages.single['content'], _question);
    final short = _history(8);
    final many = _history(512);
    final long = _history(16, repeats: 320);
    final attachments = _history(24, files: true);
    final truncated = _history(96, repeats: 12);
    final small = _gateway.withOptions(
      const ModelOptions(contextWindow: 8192, outputBudget: 2048),
    );
    _measure(
      'short8',
      500,
      () => planRequest(short, _question, const [], _gateway),
      messages: 17,
    );
    _measure(
      'short512',
      20,
      () => planRequest(many, _question, const [], _gateway),
      messages: 1025,
    );
    _measure(
      'long16',
      10,
      () => planRequest(long, _question, const [], _gateway),
      messages: 33,
    );
    _measure(
      'files24',
      200,
      () => planRequest(attachments, _question, _files, _gateway),
      messages: 49,
      warning: '上下文窗口即将用满，可新建对话或调大窗口',
    );
    _measure(
      'summary96',
      100,
      () => planRequest(truncated, _question, const [], small, compress: true),
      messages: 37,
      warning: '较早的对话已在本机压缩为摘录',
    );
    debugPrintSynchronously(
      'endRSSBytes=${ProcessInfo.currentRss} processPeakBytes=${ProcessInfo.maxRss}',
    );
  }, skip: !Platform.isWindows);
}
