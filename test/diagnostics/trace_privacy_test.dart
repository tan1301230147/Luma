import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/attachments/attachments.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

import '../protocols/aimux_sdk_test.dart' show sdkReply;

const _prose = '说明中有附件「例子.txt」\n这行是普通正文';
const _prefix = '附件「例子.txt」\n这行是问题的一部分';
const _fileText = '禁止记录这段真实附件内容';

void main() {
  late TraceStore store;
  late Thread thread;
  late Directory dir;
  const base = Gateway(url: 'https://example.invalid', key: '1');
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('luma-trace-privacy-');
    addTearDown(() => dir.delete(recursive: true));
    store = TraceStore(FileVault(dir));
    thread = Thread(base.url, id: '1' * 32)
      ..turns.add(Turn(_prefix, base.model)..answer = _prose);
  });

  Meter meter(Gateway gateway) => Meter(
    gateway,
    false,
    sessionId: thread.id,
    turnId: thread.turns.single.id,
    attemptId: thread.turns.single.current.id,
  );

  test(
    'A one-character key does not change identities, times or ZIP lookup',
    () async {
      final m = meter(base);
      final capture = store.forThread(thread)!.begin(m, 0)!;
      capture.sent(
        utf8.encode(
          jsonEncode({
            'model': 'v1.1',
            'standalone': '1',
            'password': 'sensitive-value',
            'instructions': '说明第 1 点。\nAuthorization: Bearer 1',
          }),
        ),
      );
      for (final text in ['第1点', '共11项']) {
        capture.receive(
          utf8.encode(
            'data: {"type":"response.output_text.delta","delta":"$text"}\n\n',
          ),
        );
      }
      capture.end();
      final row = m.finish('成功');
      capture.finish(row.data);
      final traces = await store.read(thread.id);
      expect(traces, hasLength(1));
      final trace = traces.single;
      expect(trace['id'], m.id);
      expect(trace['sessionId'], thread.id);
      expect(trace['request']['model'], 'v1.1');
      expect(trace['request']['standalone'], '[已脱敏]');
      expect(trace['request']['instructions'], contains('说明第 1 点。'));
      expect(trace['response'], contains('第1点'));
      expect(trace['response'], contains('共11项'));
      expect(DateTime.parse(trace['started']).isUtc, isTrue);
      expect(DateTime.parse(trace['ended']).isUtc, isTrue);
      final pack = await store.preview(
        thread,
        [row],
        requestId: m.id,
        secrets: ['1'],
      );
      final zip = ZipDecoder().decodeBytes(await pack.zip());
      Json read(String path) =>
          jsonDecode(utf8.decode(zip.findFile(path)!.content));
      final index = read('index.json');
      expect(index['sessionId'], thread.id);
      expect(index['requests'].single['id'], m.id);
      expect(read('requests/${m.id}/meta.json')['id'], m.id);
      expect(read('conversation.json')['id'], thread.id);
      expect(pack.files.values.join(), isNot(contains('Bearer 1')));
      expect(pack.files.values.join(), isNot(contains('sensitive-value')));
    },
  );

  test(
    'Attachment-like prose survives in questions, prompts, replies and tools',
    () async {
      final m = meter(
        const Gateway(key: 'synthetic-gateway-key', prompt: _prose),
      );
      final capture = store.forThread(thread)!.begin(m, 0)!;
      final messages = [
        {'role': 'system', 'content': _prefix},
        {'role': 'user', 'content': _prefix},
        {'role': 'assistant', 'content': _prose},
        {'role': 'tool', 'content': _prefix},
      ];
      capture.sent(utf8.encode(jsonEncode({'messages': messages})));
      capture.receive(
        utf8.encode('data: ${jsonEncode({'delta': _prose})}\n\n'),
      );
      capture.end();
      capture.planTools([
        ('call', 'mcp_read', jsonEncode({'query': _prefix})),
      ]);
      final row = m.finish('成功');
      capture.finish(row.data);
      capture.toolStarted(0, 'mcp');
      capture.toolCompleted(0, _prose);
      final trace = (await store.read(thread.id)).single;
      expect(trace['request']['messages'], messages);
      expect(trace['assembledInstructions'], _prose);
      expect(trace['events'].single['data']['delta'], _prose);
      expect(trace['tools'].single['arguments']['query'], _prefix);
      expect(trace['tools'].single['result'], _prose);
      final pack = await store.preview(thread, [row]);
      expect(pack.files['conversation.json'], contains('这行是问题的一部分'));
      expect(pack.files['conversation.json'], contains('这行是普通正文'));
      expect(pack.files['requests/${m.id}/prompts.json'], contains('这行是普通正文'));
    },
  );

  for (final (provider, protocol, model) in [
    ('OpenAI', 'responses', 'gpt-4o-mini'),
    ('OpenAI', 'chat', 'gpt-4o-mini'),
    ('Anthropic', 'anthropic', 'claude-sonnet-4-6'),
    ('Gemini', 'gemini', 'gemini-4-carbon'),
  ]) {
    test(
      'AIMux $protocol preserves user prose alongside a text attachment',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        late String wire;
        server.listen((request) async {
          wire = await utf8.decoder.bind(request).join();
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
          );
          request.response.add(utf8.encode(sdkReply(protocol, model)));
          await request.response.close();
        });
        final gateway = Gateway(
          provider: provider,
          protocol: protocol,
          model: model,
          key: 'synthetic-gateway-key',
          prompt: _prose,
          url: 'http://127.0.0.1:${server.port}/v1',
          tools: false,
          apiTools: const [],
        );
        final attachments = AttachmentStore(dir);
        final data = utf8.encode(_fileText);
        final imported = await attachments.importFiles([
          (
            name: '例子.txt',
            length: () async => data.length,
            open: () => Stream.value(data),
          ),
        ]);
        for (final question in [_prefix, '']) {
          thread = Thread(gateway.url)
            ..turns.add(Turn(question, model, attachments: imported));
          final messages = await hydrateAttachmentMessages(
            thread.context(),
            gateway: gateway,
            store: attachments,
          );
          final agent = Agent()..trace = store.forThread(thread);
          addTearDown(agent.stop);
          await agent
              .run(
                gateway,
                messages,
                (_) {},
                (_) {},
                sessionId: thread.id,
                turnId: thread.turns.single.id,
                attemptId: thread.turns.single.current.id,
              )
              .timeout(const Duration(seconds: 15));
          expect(wire, contains(_fileText));
          final trace = (await store.read(thread.id)).single;
          expect(jsonEncode(trace), isNot(contains(_fileText)));
          if (question.isNotEmpty) {
            expect(jsonEncode(trace['request']), contains('这行是问题的一部分'));
          }
          expect(jsonEncode(trace['request']), contains('[附件正文已省略]'));
          expect(jsonEncode(trace['request']), contains('这行是普通正文'));
          final archive = await store.preview(thread, []);
          expect(archive.files.values.join(), isNot(contains(_fileText)));
        }
      },
      skip: Platform.environment['LUMA_TEST_AIMUX'] != '1',
    );
  }
}
