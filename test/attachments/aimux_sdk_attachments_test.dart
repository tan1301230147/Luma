import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/attachments/attachments.dart';
import '../protocols/aimux_sdk_test.dart' show sdkReply;

void main() {
  const image =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  final pdf = ascii.encode(
    '%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF',
  );
  final enabled = Platform.environment['LUMA_TEST_AIMUX'] == '1';
  for (final (provider, protocol, model) in [
    ('OpenAI', 'responses', 'gpt-4o-mini'),
    ('OpenAI', 'chat', 'gpt-4o-mini'),
    ('Anthropic', 'anthropic', 'claude-sonnet-4-6'),
    ('Gemini', 'gemini', 'gemini-4-carbon'),
  ]) {
    test(
      'AIMux SDK $protocol forwards attachment bytes without local metadata',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'luma-sdk-attachments-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final store = AttachmentStore(dir);
        AttachmentSource source(String name, List<int> bytes) => (
          name: name,
          length: () async => bytes.length,
          open: () => Stream.value(bytes),
        );
        final attachments = await store.importFiles([
          source('示例.md', utf8.encode('测试文档正文')),
          source('示例.png', base64Decode(image)),
          source('示例.pdf', pdf),
        ]);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final bodies = <String>[];
        server.listen((request) async {
          final body = await utf8.decoder
              .bind(request)
              .join()
              .timeout(const Duration(seconds: 5));
          bodies.add(jsonEncode(jsonDecode(body)));
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.add(utf8.encode(sdkReply(protocol, model)));
          await request.response.close();
        });
        final g =
            Gateway(
              provider: provider,
              protocol: protocol,
              responses: protocol == 'responses',
              model: model,
              key: 'synthetic',
              url: 'http://127.0.0.1:${server.port}/v1',
              tools: false,
              apiTools: const [],
            ).withOptions(
              const ModelOptions(supportsFiles: true, supportsImages: true),
            );
        final thread = Thread(g.url)
          ..turns.add(Turn('查看附件', model, attachments: attachments));
        final messages = await hydrateAttachmentMessages(
          thread.context(),
          gateway: g,
          store: store,
        );
        final agent = Agent();
        addTearDown(agent.stop);
        final output = StringBuffer();
        await agent
            .run(g, messages, output.write, (_) {})
            .timeout(const Duration(seconds: 15));
        expect(output.toString(), '测试回复');
        final body = bodies.single;
        expect(body, contains('查看附件'));
        expect(body, contains('测试文档正文'));
        expect(body, contains(image));
        expect(body, contains(base64Encode(pdf)));
        for (final entry in attachments) {
          expect(body, isNot(contains(entry['id'])));
        }
      },
      skip: enabled
          ? false
          : 'Requires the native AIMux test libraries (LUMA_TEST_AIMUX=1)',
    );
  }
}
