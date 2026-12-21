import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';

const _limit = Duration(seconds: 8);
const _model = 'gpt-4o-mini';

void main() {
  final sdk = Platform.environment['LUMA_TEST_AIMUX'] == '1';
  group('AIMux SDK parallel streams', () {
    late _Run a, b;

    setUp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final dir = await Directory.systemTemp.createTemp('luma-parallel-');
      addTearDown(() => dir.delete(recursive: true));
      final ledger = Ledger(FileVault(dir));
      addTearDown(ledger.dispose);
      a = _Run('A', ledger);
      b = _Run('B', ledger);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join().timeout(_limit);
        final run = [a, b].singleWhere((r) => body.contains('问题${r.id}'));
        expect(
          request.headers.value('authorization'),
          'Bearer synthetic-${run.id}',
        );
        // Observe a client disconnect even when the upstream sends no more data.
        final socket = await request.response
            .detachSocket(writeHeaders: false)
            .timeout(_limit);
        run.request.complete(socket);
      });

      // Both real SDK requests must reach the same upstream before it replies.
      await a.start(server.port);
      await b.start(server.port);
      expect(a.row.id, isNot(b.row.id));
      expect(a.row.state, '进行中');
      expect(b.row.state, '进行中');
    });

    test('B can finish while A is waiting for its first byte', () async {
      await b.finish(8);
      expect(a.output.toString(), isEmpty);
      expect(a.row.state, '进行中');
      await a.finish(4);
      expect(a.output.toString(), '尾段A');
      expect(b.output.toString(), '尾段B');
      expect(a.row.total, 7);
      expect(b.row.total, 11);
    });

    test(
      'stopping A interrupts a silent HTTP error body without affecting B',
      () async {
        a._response.write(
          'HTTP/1.1 400 Bad Request\r\nContent-Length: 100\r\n'
          'Connection: close\r\nx-request-id: req_A\r\n\r\n{',
        );
        await a._response.flush().timeout(_limit);
        await b.firstChunk();
        a.agent.stop();
        await Future.wait([
          a.done,
          a.disconnected,
        ]).timeout(const Duration(seconds: 1));
        expect(a.row.data['requestId'], 'req_A');
        expect(a.row.state, '已停止');
        await b.finish(8);
        expect(b.row.total, 11);
      },
    );

    for (final streaming in [false, true]) {
      test(
        'stopping A ${streaming ? 'mid-stream' : 'before headers'} leaves B running',
        () async {
          if (streaming) await a.firstChunk();
          await b.firstChunk();
          a.agent.stop();
          // Do not send another byte to unblock either request.
          await a.done.timeout(_limit);
          await a.disconnected.timeout(_limit);
          expect(a.row.state, '已停止');
          expect(a.row.data['requestId'], streaming ? 'req_A' : null);
          expect(a.row.data['responseId'], streaming ? 'chatcmpl-A' : null);
          expect(b.row.state, '进行中');
          await b.finish(8);
          expect(a.output.toString(), streaming ? '首段A' : '');
          expect(a.row.total, isNull);
          expect(b.output.toString(), '首段B尾段B');
          expect(b.row.total, 11);
        },
      );
    }

    test('stopping B ignores an in-flight delta while A finishes', () async {
      await a.firstChunk();
      await b.firstChunk();
      // Queue the delta and stop before yielding to the SDK's event loop.
      b._send('迟到B');
      b.agent.stop();
      await b.done.timeout(_limit);
      await b.disconnected.timeout(_limit);
      await a.finish(4);
      expect(b.row.state, '已停止');
      expect(b.output.toString(), '首段B');
      expect(b.row.total, isNull);
      expect(a.output.toString(), '首段A尾段A');
      expect(a.row.total, 7);
    });
  }, skip: sdk ? false : 'Requires native AIMux libraries (LUMA_TEST_AIMUX=1)');
}

class _Run {
  final String id;
  final Ledger ledger;
  final Agent agent;
  final output = StringBuffer();
  final request = Completer<Socket>();
  final _first = Completer<void>();
  late final Future<void> done;
  late final Socket _response;
  late final Future<void> disconnected;
  bool _sentHeaders = false;

  _Run(this.id, this.ledger) : agent = Agent(ledger);

  RecordRow get row => ledger.forSession(id).single;

  Future<void> start(int port) async {
    addTearDown(agent.stop);
    done = agent.run(
      Gateway(
        url: 'http://127.0.0.1:$port/v1',
        key: 'synthetic-$id',
        model: _model,
        protocol: 'chat',
        tools: false,
        apiTools: const [],
      ),
      [
        {'role': 'user', 'content': '问题$id'},
      ],
      (text) {
        output.write(text);
        if (!_first.isCompleted) _first.complete();
      },
      (_) {},
      sessionId: id,
      turnId: 'turn_$id',
      attemptId: 'attempt_$id',
    );
    _response = await request.future.timeout(_limit);
    addTearDown(_response.destroy);
    // A reset with an unread delta can reach both sides of the socket.
    // Only the read side tells us that the peer actually disconnected.
    disconnected = _allowStoppedReset(_response.drain<void>());
    unawaited(_allowStoppedReset(_response.done));
  }

  Future<void> _allowStoppedReset(Future<void> operation) async {
    try {
      await operation;
    } on SocketException {
      if (!agent.stopped) rethrow;
    }
  }

  void _send(String text, {int? input}) {
    if (!_sentHeaders) {
      _sentHeaders = true;
      _response.write(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: text/event-stream\r\n'
        'Connection: close\r\n'
        'x-request-id: req_$id\r\n\r\n',
      );
    }
    final chunk = {
      'id': 'chatcmpl-$id',
      'object': 'chat.completion.chunk',
      'created': 1700000000,
      'model': _model,
      'choices': [
        {
          'index': 0,
          'delta': {'content': text},
          'finish_reason': input == null ? null : 'stop',
        },
      ],
      if (input != null)
        'usage': {
          'prompt_tokens': input,
          'completion_tokens': 3,
          'total_tokens': input + 3,
        },
    };
    _response.add(utf8.encode('data: ${jsonEncode(chunk)}\n\n'));
  }

  Future<void> firstChunk() async {
    _send('首段$id');
    await _response.flush().timeout(_limit);
    await _first.future.timeout(_limit);
    expect(output.toString(), '首段$id');
  }

  Future<void> finish(int input) async {
    _send('尾段$id', input: input);
    _response.write('data: [DONE]\n\n');
    await _response.close().timeout(_limit);
    await done.timeout(_limit);
    expect(row.state, '成功');
    expect(row.turnId, 'turn_$id');
    expect(row.attemptId, 'attempt_$id');
    expect(row.data['requestId'], 'req_$id');
    expect(row.data['responseId'], 'chatcmpl-$id');
  }
}
