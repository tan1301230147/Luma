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
    final path = responses ? '/responses' : '/chat/completions';
    final target = Uri.parse(transport.url + path);
    final req = await client.postUrl(target);
    req.headers.set('Authorization', 'Bearer ${transport.token}');
    req.write('{}');
    final res = await req.close().timeout(const Duration(seconds: 3));
    return utf8.decoder.bind(res).join().timeout(const Duration(seconds: 3));
  }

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
