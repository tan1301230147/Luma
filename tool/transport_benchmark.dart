// Windows: $env:LUMA_TEST_AIMUX='1'
// flutter test --no-pub tool/transport_benchmark.dart -r expanded
// Repeat in fresh processes for cold-start and process-wide RSS comparisons.
// firstUs/endUs start at Agent.run. stopUs/disconnectUs start at first text.
// CPU time includes both sides of the loopback and the validation checks.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';

import '../test/protocols/aimux_sdk_test.dart' show sdkReply;

const _limit = Duration(seconds: 8);
const _warmups = 8;
const _samples = 30;

// Keep budget and accounting in the path, without disk I/O or growing history.
class _Vault extends Fake implements Vault {
  @override
  Future<dynamic> read(String name) async => null;
  @override
  Future<void> putRow(Json row) async {}
}

typedef _Time = Pointer<Uint64>;
final _kernel = DynamicLibrary.open('kernel32.dll');
final _process = _kernel.lookupFunction<IntPtr Function(), int Function()>(
  'GetCurrentProcess',
)();
final _processTimes = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, _Time, _Time, _Time, _Time),
      int Function(int, _Time, _Time, _Time, _Time)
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

String _stats(Iterable<int> values) {
  final sorted = values.toList()..sort();
  final n = sorted.length;
  final median = (sorted[(n - 1) ~/ 2] + sorted[n ~/ 2]) / 2;
  return '$median/${sorted[(n * .95).ceil() - 1]}';
}

typedef _Sample = ({int first, int end, int disconnected});

Future<int> _onDisconnect(Socket socket, Stopwatch timer) async {
  try {
    await socket.drain<void>();
  } on SocketException {
    // Aborting a streaming connection can reset the socket instead of EOF.
  }
  return timer.elapsedMicroseconds;
}

Future<void> _measure(
  String provider,
  String protocol,
  String model, {
  int frames = 1,
  bool stop = false,
  bool cold = false,
}) async {
  var reply = sdkReply(protocol, model);
  if (stop || frames > 1) {
    // Repeat just the Chat text delta, keeping one role and one usage event.
    // Replay all text frames in one burst, without pacing or network delay.
    final split = reply.indexOf('\n\n') + 2;
    final first = reply.substring(0, split);
    final delta = first.replaceFirst('"role":"assistant",', '');
    reply = stop
        ? first
        : first + delta * (frames - 1) + reply.substring(split);
  }
  final bytes = utf8.encode(reply);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final gateway = Gateway(
    provider: provider,
    protocol: protocol,
    model: model,
    url: 'http://127.0.0.1:${server.port}/v1',
    key: 'synthetic-upstream',
    tools: false,
    apiTools: const [],
  );
  late Stopwatch timer;
  Socket? upstream;
  late Future<int> disconnected;
  var requests = 0;
  server.listen((request) async {
    requests++;
    await request.drain<void>().timeout(_limit);
    final response = request.response;
    if (stop) {
      // Never send a terminal frame or close from this side. Observe the
      // actual peer disconnect separately from Agent.run returning.
      final socket = upstream = await response
          .detachSocket(writeHeaders: false)
          .timeout(_limit);
      disconnected = _onDisconnect(socket, timer);
      socket.write(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: text/event-stream\r\n'
        'Connection: close\r\n\r\n',
      );
      socket.add(bytes);
      await socket.flush().timeout(_limit);
    } else {
      response.headers.contentType = ContentType('text', 'event-stream');
      response.add(bytes);
      await response.close().timeout(_limit);
    }
  });

  Future<_Sample> run() async {
    final ledger = Ledger(_Vault());
    final agent = Agent(ledger);
    final output = StringBuffer();
    final before = requests;
    int? first;
    timer = Stopwatch()..start();
    try {
      await agent
          .run(
            gateway,
            [
              {'role': 'user', 'content': '合成测试'},
            ],
            (text) {
              first ??= timer.elapsedMicroseconds;
              if (stop) agent.stop();
              output.write(text);
            },
            (_) {},
          )
          .timeout(_limit);
      final end = timer.elapsedMicroseconds;
      final closed = stop ? await disconnected.timeout(_limit) : 0;
      expect(requests - before, 1);
      expect(output.toString(), '测试回复' * frames);
      expect(agent.unsaved, isFalse);
      final row = ledger.rows.single;
      expect(row.state, stop ? '已停止' : '成功');
      expect(row.total, stop ? null : 7);
      if (stop) expect(closed, greaterThanOrEqualTo(first!));
      return (first: first!, end: end, disconnected: closed);
    } finally {
      agent.stop();
      upstream?.destroy();
      upstream = null;
      ledger.dispose();
    }
  }

  try {
    if (cold) {
      final sample = await run();
      debugPrintSynchronously(
        'cold $protocol firstUs=${sample.first} endUs=${sample.end} '
        'RSSBytes=${ProcessInfo.currentRss}',
      );
    }
    for (var i = 0; i < _warmups; i++) {
      await run();
    }
    final samples = <_Sample>[];
    final rss = ProcessInfo.currentRss;
    final cpu = _cpuMicros();
    for (var i = 0; i < _samples; i++) {
      samples.add(await run());
    }
    final cpuTime = _cpuMicros() - cpu;
    final after = ProcessInfo.currentRss;
    final cancellation = stop
        ? 'stopUs=${_stats(samples.map((s) => s.end - s.first))} '
              'disconnectUs=${_stats(samples.map((s) => s.disconnected - s.first))} '
        : '';
    debugPrintSynchronously(
      '$protocol frames=$frames stop=$stop n=$_samples median/p95 '
      'firstUs=${_stats(samples.map((s) => s.first))} '
      'endUs=${_stats(samples.map((s) => s.end))} '
      '${cancellation}cpuTotalUs=$cpuTime RSSBytes=$after '
      'RSSChangeBytes=${after - rss} peakBytes=${ProcessInfo.maxRss}',
    );
  } finally {
    await server.close(force: true).timeout(_limit);
  }
}

void main() {
  test(
    'AIMux loopback transport benchmark',
    () async {
      await _measure('OpenAI', 'chat', 'gpt-4o-mini', cold: true);
      await _measure('OpenAI', 'responses', 'gpt-4o-mini');
      await _measure('Anthropic', 'anthropic', 'claude-sonnet-4-6');
      await _measure('Gemini', 'gemini', 'gemini-4-carbon');
      await _measure('OpenAI', 'chat', 'gpt-4o-mini', frames: 128);
      await _measure('OpenAI', 'chat', 'gpt-4o-mini', stop: true);
    },
    skip: !Platform.isWindows || Platform.environment['LUMA_TEST_AIMUX'] != '1',
  );
}
