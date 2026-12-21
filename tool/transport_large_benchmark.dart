// Windows: flutter test --no-pub tool/transport_large_benchmark.dart -r expanded
// Exercise Transport without AIMux. The upstream reuses one 64 KiB buffer and
// the client counts bytes, so neither endpoint assembles a second image.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';
import 'package:luma_agent/transport.dart';

const _limit = Duration(seconds: 10);
const _imageSize = 14 * 1024 * 1024;
const _blockSize = 64 * 1024;
const _samples = 20;
final _head = ascii.encode(
  'data: {"type":"response.completed","response":{"id":"resp_image",'
  '"output":[{"type":"image_generation_call","id":"image",'
  '"status":"completed","result":"',
);
final _tail = ascii.encode(
  '"}],"usage":{"input_tokens":4,"output_tokens":3,"total_tokens":7}}}\n\n',
);

Stream<List<int>> _event(List<int> block) async* {
  yield _head;
  for (var i = 0; i < _imageSize; i += _blockSize) {
    yield block;
  }
  yield _tail;
}

Future<int> _transfer(Gateway gateway, HttpClient client) async {
  final state = StreamState(Meter(gateway, false), ToolActivity((_) {}), 0);
  final clock = Stopwatch()..start();
  final transport = await Transport.open(gateway).timeout(_limit);
  var bytes = 0;
  try {
    transport.begin(state, test: false);
    final request = await client
        .postUrl(Uri.parse('${transport.url}/responses'))
        .timeout(_limit);
    request.headers.set('authorization', 'Bearer ${transport.token}');
    request.write('{}');
    final response = await request.close().timeout(_limit);
    expect(response.statusCode, 200);
    await for (final chunk in response.timeout(_limit)) {
      bytes += chunk.length;
    }
  } finally {
    await transport.close().timeout(_limit);
  }
  clock.stop();
  expect(bytes, _head.length + _imageSize + _tail.length);
  expect(state.failure, isNull);
  expect(state.ended, isTrue);
  expect(state.images['image']?.length, _imageSize);
  expect(state.meter.total, 7);
  return clock.elapsedMicroseconds;
}

void main() {
  test(
    'Responses 14 MiB single-line SSE transport',
    () async {
      final block = ascii.encode('A' * _blockSize);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>().timeout(_limit);
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        response.bufferOutput = false;
        response.contentLength = _head.length + _imageSize + _tail.length;
        await response.addStream(_event(block)).timeout(_limit);
        await response.close().timeout(_limit);
      });
      final gateway = Gateway(
        url: 'http://127.0.0.1:${server.port}/v1',
        protocol: 'responses',
        apiTools: const ['image_generation'],
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final before = ProcessInfo.currentRss;
      final cold = await _transfer(gateway, client);
      debugPrintSynchronously(
        'coldUs=$cold beforeBytes=$before coldPeakBytes=${ProcessInfo.maxRss}',
      );
      for (var i = 0; i < 2; i++) {
        await _transfer(gateway, client);
      }
      final times = <int>[];
      for (var i = 0; i < _samples; i++) {
        times.add(await _transfer(gateway, client));
      }
      times.sort();
      final median = (times[_samples ~/ 2 - 1] + times[_samples ~/ 2]) / 2;
      debugPrintSynchronously(
        'n=$_samples medianUs=$median p95Us=${times[(_samples * .95).ceil() - 1]} '
        'rssBytes=${ProcessInfo.currentRss} peakBytes=${ProcessInfo.maxRss}',
      );
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
