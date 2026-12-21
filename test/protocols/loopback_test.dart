import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/stream.dart';
import 'package:luma_agent/transport.dart';

void main() {
  late StreamState state;
  late List<Json> activities;
  late List<String> notes;
  late int requests;

  Future<String> roundtrip(
    String body, {
    required bool responses,
    String? protocol,
    int status = 200,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    requests = 0;
    server.listen((r) async {
      requests++;
      await r.drain<void>();
      final bytes = utf8.encode(body);
      final split = bytes.indexWhere((b) => b >= 0xc0) + 1;
      r.response.statusCode = status;
      if (split > 0) {
        r.response.add(bytes.sublist(0, split));
        await r.response.flush();
      }
      r.response.add(bytes.sublist(split));
      await r.response.close();
    });
    final gateway = Gateway(
      url: 'http://127.0.0.1:${server.port}/v1',
      responses: responses,
      protocol: protocol,
    );
    final transport = await Transport.open(gateway);
    addTearDown(transport.close);
    notes = [];
    activities = [];
    state = StreamState(
      Meter(gateway, false),
      ToolActivity(notes.add, activities.add),
      0,
    );
    transport.begin(state, test: false);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final target = Uri.parse(transport.url).resolve(transport.route.localPath);
    final req = await client.postUrl(target);
    req.headers.set(
      transport.route.header,
      transport.route.credential(transport.token),
    );
    req.write('{}');
    final res = await req.close().timeout(const Duration(seconds: 3));
    return utf8.decoder.bind(res).join().timeout(const Duration(seconds: 3));
  }

  for (final protocol in ['anthropic', 'gemini']) {
    test('$protocol requires its own terminal event even with DONE', () async {
      final partial = protocol == 'anthropic'
          ? '{"type":"message_start","message":{"id":"msg_1"}}'
          : '{"candidates":[{"content":{"parts":[{"text":"partial"}]}}]}';
      final stream = 'data: $partial\n\ndata: [DONE]\n\n';
      expect(
        await roundtrip(stream, responses: false, protocol: protocol),
        stream,
      );
      expect(state.ended, isFalse);
    });
  }

  test(
    'Independent SSE records with missing blank lines keep metadata',
    () async {
      const stream =
          'data: {"choices":[{"finish_reason":"length"}]}\n'
          'data: {"usage":{"total_tokens":7}}\n'
          'data: [DONE]\n\n';
      expect(await roundtrip(stream, responses: false), stream);
      expect(state.failure?.code, 'length');
      expect(state.meter.total, 7);
      expect(state.ended, isTrue);
    },
  );

  test(
    'Multi-line data and a trailing event preserve bytes, error and usage',
    () async {
      const stream =
          '\ufeff: 元数据\r\n'
          'data: {"choices":[{"delta":{"content":"中文"},\r\n'
          'data: "finish_reason":"length"}]}\r\n\r\n'
          'data: {"usage":\n'
          'data: {"prompt_tokens":12,"completion_tokens":3}}\n\n'
          'data: [DONE]';
      expect(await roundtrip(stream, responses: false), stream.substring(1));
      expect(state.failure?.code, 'length');
      expect(state.meter.total, 15);
      expect(state.ended, isTrue);
    },
  );

  test(
    'AIMux observes truncation without changing bytes or losing tail usage',
    () async {
      const stream =
          'data: {"choices":[{"delta":{"content":"分片"},"finish_reason":"length"}]}\n\n'
          'data: {"choices":[],"usage":{"prompt_tokens":3,"completion_tokens":4}}\n\n'
          'data: [DONE]\n\n';
      expect(await roundtrip(stream, responses: false), stream);
      expect(state.failure?.code, 'length');
      expect(state.ended, isTrue);
      expect(state.meter.total, 7);
    },
  );

  test(
    'AIMux merges hosted sources across frames and deduplicates completion',
    () async {
      const stream =
          'data: {"type":"response.web_search_call.completed","item_id":"a"}\n\n'
          'data: {"type":"response.output_item.done","item":{"type":"web_search_call","id":"a","status":"completed","action":{"type":"search","query":"合成","sources":[{"url":"https://example.invalid"}]}}}\n\n'
          'data: {"type":"response.completed"}\n\n';
      expect(await roundtrip(stream, responses: true), stream);
      expect(state.failure, isNull);
      expect(state.ended, isTrue);
      expect(activities.map((a) => a['id']).toSet(), hasLength(1));
      expect(
        activities.last['sources'].single['url'],
        'https://example.invalid',
      );
      expect(activities.last['query'], '合成');
      expect(notes, ['已联网搜索']);
    },
  );

  test(
    'HTTP errors forwarded to AIMux never include upstream credentials',
    () async {
      const error = '{"error":{"message":"Invalid key synthetic-secret"}}';
      final body = await roundtrip(error, responses: true, status: 401);
      expect(body, isNot(contains('synthetic-secret')));
      expect(state.failure?.message, contains('401'));
      expect(state.meter.status, 401);
      expect(requests, 1);
    },
  );
}
