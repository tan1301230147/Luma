import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';
import '../protocols/aimux_sdk_test.dart' show sdkReply;

void main() {
  for (final error in [false, true]) {
    test(
      'Real AIMux captures request and response before diagnostic cutoff, error=$error',
      () async {
        final root = await Directory.systemTemp.createTemp('trace-test-');
        addTearDown(() => root.delete(recursive: true));
        final vault = FileVault(root);
        final ledger = Ledger(vault);
        addTearDown(ledger.dispose);
        final store = TraceStore.from(vault)!;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        const key = 'token-unique-synthetic-001';
        final g = Gateway(
          url: 'http://127.0.0.1:${server.port}/v1',
          key: key,
          model: 'gpt-4o-mini',
          protocol: 'chat',
          tools: false,
          apiTools: const [],
        );
        final t = Thread(g.url)..turns.add(Turn('合成问答', g.model));
        final agent = Agent(ledger)..trace = store.forThread(t);
        int count = 0;
        late Json sent;
        server.listen((r) async {
          count++;
          sent = jsonDecode(await utf8.decoder.bind(r).join());
          r.response.headers.set('x-request-id', 'req_safe');
          r.response.headers.set('set-cookie', 'dont-save-cookie');
          r.response.headers.set('x-extra', 'dont-save-ext');
          r.response.headers.contentType = error
              ? ContentType.json
              : ContentType('text', 'event-stream');
          r.response.statusCode = error ? 400 : 200;
          final text = error
              ? jsonEncode({
                  'error': {
                    'code': 'invalid_request_error',
                    'message': '$key ${'好' * 7000} 错误尾部',
                    'apiKey': 'dont-save-field',
                  },
                })
              : sdkReply('chat', g.model);
          final bytes = utf8.encode(text);
          r.response.add(bytes.sublist(0, 17));
          await r.response.flush();
          r.response.add(bytes.sublist(17));
          await r.response.close();
        });
        final response = agent.run(
          g,
          [
            {'role': 'user', 'content': '合成问答'},
          ],
          (_) {},
          (_) {},
          sessionId: t.id,
          turnId: t.turns.first.id,
          attemptId: t.turns.first.current.id,
        );
        if (error) {
          await expectLater(response, throwsA(isA<Problem>()));
        } else {
          await response;
        }
        final trace = (await store.read(t.id)).single;
        expect(count, 1);
        expect(trace['id'], ledger.rows.single.id);
        expect(trace['status'], error ? 400 : 200);
        expect(trace['incomplete'], false);
        expect(trace['headers']['x-request-id'], 'req_safe');
        expect(trace['request'], sent);
        final pack = await store.preview(t, ledger.rows);
        final dir = 'requests/${ledger.rows.single.id}';
        final meta = jsonDecode(pack.files['$dir/meta.json']!);
        expect(meta['target']['method'], 'POST');
        expect(meta['target']['url'], '${g.url}/chat/completions');
        expect(meta['target']['protocol'], 'chat');
        expect(pack.files['$dir/prompts.json'], contains(g.instructions));
        expect(pack.files['$dir/response.txt'], isNotEmpty);
        expect(pack.files.values.join(), isNot(contains(key)));
        expect(trace['billing']['state'], error ? '失败' : '成功');
        expect(jsonEncode(trace), isNot(contains(key)));
        expect(jsonEncode(trace), isNot(contains('dont-save')));
        if (error) {
          expect(trace['response'], contains('错误尾部'));
        } else {
          expect(trace['events'], isNotEmpty);
          expect(trace['events'].last['data'], '[DONE]');
        }
      },
      skip: Platform.environment['LUMA_TEST_AIMUX'] != '1',
    );
  }
}
