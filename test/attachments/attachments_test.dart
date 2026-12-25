import '../support/rollout_fixture.dart';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/services/attachments/attachments.dart';

void main() {
  late Directory root;
  const id = '21212121212121212121212121212121';
  final bytes = utf8.encode('要点\n第二行');
  final metadata = <String, dynamic>{
    'id': id,
    'name': '摘要.md',
    'mimeType': 'text/markdown',
    'kind': 'text',
    'size': bytes.length,
  };

  setUp(() async {
    root = await Directory.systemTemp.createTemp('luma_attachment_test_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/session_attachments').create();
  });

  Future<List<Json>> request(Thread thread, Gateway gateway) =>
      hydrateAttachmentMessages(
        thread.context(),
        gateway: gateway,
        store: AttachmentStore(root),
      );

  AttachmentSource source(String name, List<int> data, {int? size}) => (
    name: name,
    length: () async => size ?? data.length,
    open: () => Stream.value(data),
  );

  test(
    'Generated image survives reload but is not sent back in follow-up history',
    () async {
      const encoded =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final store = AttachmentStore(root);
      final images = await store.importFiles(
        generatedImages([encoded, 'data:image/png;base64,$encoded']),
      );
      final turn = Turn('画图', 'model')..answer = '已生成 2 张图片';
      turn.current.images.addAll(images);
      final thread = Thread('https://example.invalid')
        ..turns.add(turn)
        ..turns.add(Turn('继续', 'model'));
      final saved = encodeSession(thread);
      expect(saved, isNot(contains(encoded)));
      final restored = replaySession(saved);
      expect(
        await store.read(restored.turns.first.current.images.last),
        base64Decode(encoded),
      );
      expect(
        jsonEncode(restored.context()),
        isNot(contains(images.first['id'])),
      );
      expect(
        () => generatedImages(['https://example.invalid']),
        throwsA(isA<AttachmentException>()),
      );
    },
  );
  test('Office archive type must match the selected extension', () async {
    final store = AttachmentStore(root);
    final archive = Archive()
      ..add(ArchiveFile.bytes('[Content_Types].xml', utf8.encode('<Types/>')))
      ..add(ArchiveFile.bytes('word/document.xml', utf8.encode('<document/>')));
    final data = ZipEncoder().encodeBytes(archive);
    await expectLater(
      store.importFiles([source('表格.xlsx', data)]),
      throwsA(isA<AttachmentException>()),
    );
    final files = await store.importFiles([source('报告.docx', data)]);
    final messages = await hydrateAttachments(
      '',
      files,
      gateway: const Gateway(),
      store: store,
    );
    expect(messages.single['filename'], '报告.docx');
    expect(messages.single['file_data'], endsWith(base64Encode(data)));
  });

  test(
    'a cancelled or rejected batch rolls back and retry stores only fresh copies',
    () async {
      final store = AttachmentStore(root);
      final files = [source('记录.md', bytes), source('备注.txt', bytes)];
      var cancelled = false;
      await expectLater(
        store.importFiles(
          files,
          progress: (name, index, fraction) {
            if (index == 1 && fraction > 0) cancelled = true;
          },
          cancelled: () => cancelled,
        ),
        throwsA(
          isA<AttachmentException>().having(
            (e) => e.cancelled,
            'cancelled',
            true,
          ),
        ),
      );
      expect(await store.directory.list().toList(), isEmpty);
      for (final bad in [
        source('x.mp4', bytes),
        source('x.ogg', bytes),
        source('x.png', bytes),
        source('x.pdf', bytes),
        source('x.jpg', [0xff, 0xd8]),
        source('x.txt', [0xff, 0xff]),
        source('x.js', [0]),
        source('x.rs', []),
        source('x.dart', bytes, size: 256 * 1024 + 1),
        source('x.png', bytes, size: 10 * 1024 * 1024 + 1),
        source('y.md', bytes, size: 2),
      ]) {
        await expectLater(
          store.importFiles([files.first, bad]),
          throwsA(isA<AttachmentException>()),
          reason: bad.name,
        );
        expect(await store.directory.list().toList(), isEmpty);
      }
      final saved = await store.importFiles(files);
      expect(saved.first['id'], isNot(saved.last['id']));
      expect(await store.read(saved.last), bytes);
      expect((await store.directory.list().toList()).length, 2);
    },
  );

  test('unsafe references cannot read or delete the original file', () async {
    final source = await File('${root.path}/original.md').writeAsBytes(bytes);
    final store = AttachmentStore(root);
    for (final bad in [
      {...metadata, 'id': '../original.md'},
      {...metadata, 'name': '../original.md'},
      {...metadata, 'name': 'foo\\bar.md'},
      {...metadata, 'name': 'foo\nbar.md'},
      {...metadata, 'mimeType': 'image/png'},
    ]) {
      await expectLater(store.read(bad), throwsA(isA<AttachmentException>()));
      await deleteAttachments([bad], store: store);
      expect(await source.readAsBytes(), bytes);
    }
  });

  test(
    'image-only requests honor model settings, byte counts, and protocol',
    () async {
      final store = AttachmentStore(root);
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final image = (await store.importFiles([
        source('图.PNG', base64Decode(png)),
      ])).single;
      final thread = Thread('https://example.test')
        ..turns.add(Turn('', 'test', attachments: [image]));
      final disabled = const Gateway().withOptions(
        const ModelOptions(supportsImages: false),
      );
      await expectLater(
        request(thread, disabled),
        throwsA(isA<AttachmentException>()),
      );
      expect(
        attachmentProblem(List.filled(9, image), const Gateway()),
        isNotNull,
      );
      expect(
        attachmentProblem(
          List.filled(3, {...image, 'size': 8 * 1024 * 1024}),
          const Gateway(),
        ),
        isNotNull,
      );
      const url = 'data:image/png;base64,$png';
      for (final responses in [false, true]) {
        final body = (await request(
          thread,
          Gateway(responses: responses),
        )).single;
        expect(
          (body['content'] as List).single,
          responses
              ? {'type': 'input_image', 'image_url': url}
              : {
                  'type': 'image_url',
                  'image_url': {'url': url},
                },
        );
      }
    },
  );

  test(
    'saved draft reopens with metadata and sends file text in both protocols',
    () async {
      await File('${root.path}/session_attachments/$id').writeAsBytes(bytes);
      final draft = Thread('https://example.test')
        ..draftAttachments = [metadata];
      final history = encodeSession(draft);
      expect(history, isNot(contains('第二行')));
      final restored = replaySession(history);
      restored.turns.add(
        Turn('请翻译', 'test', attachments: restored.draftAttachments),
      );
      for (final responses in [true, false]) {
        final body = (await request(
          restored,
          Gateway(responses: responses),
        )).single;
        expect(body.containsKey('attachments'), isFalse);
        final parts = body['content'] as List;
        final type = responses ? 'input_text' : 'text';
        expect(parts.first, {'type': type, 'text': '请翻译'});
        expect(parts.last['type'], type);
        expect(parts.last['text'], contains('摘要.md'));
        expect(parts.last['text'], contains('要点\n第二行'));
        expect(jsonEncode(body), isNot(contains(id)));
        expect(restored.turns.single.attachments.single, metadata);
      }
    },
  );

  test('missing attachment stops the whole request', () async {
    final thread = Thread('https://example.test')
      ..turns.add(Turn('请翻译', 'test', attachments: [metadata]));
    await expectLater(
      request(thread, const Gateway()),
      throwsA(isA<AttachmentException>()),
    );
  });

  test(
    'multi-turn limits and stop requests are enforced before binary reads',
    () async {
      final file = {
        ...metadata,
        'name': '文档.pdf',
        'size': 9 * 1024 * 1024,
        'kind': 'document',
        'mimeType': 'application/pdf',
      };
      final history = <Json>[
        for (var i = 0; i < 4; i++)
          {
            'role': 'user',
            'content': '翻译',
            'attachments': [file],
          },
      ];
      final store = AttachmentStore(root);
      final g = const Gateway().withOptions(
        const ModelOptions(supportsFiles: true),
      );
      await expectLater(
        hydrateAttachmentMessages(history, gateway: g, store: store),
        throwsA(
          isA<AttachmentException>().having(
            (e) => e.message,
            'cap',
            contains('32 MiB'),
          ),
        ),
      );
      await expectLater(
        hydrateAttachmentMessages(
          history,
          gateway: g,
          store: store,
          cancelled: () => true,
        ),
        throwsA(
          isA<AttachmentException>().having(
            (e) => e.cancelled,
            'cancelled',
            true,
          ),
        ),
      );
      final disabled = g.withOptions(const ModelOptions(supportsFiles: false));
      expect(attachmentProblem([file], disabled), isNotNull);
      expect(attachmentProblem([metadata], disabled), isNull);
    },
  );

  test('removing the last reference deletes only the managed file', () async {
    final source = await File('${root.path}/摘要.md').writeAsBytes(bytes);
    final file = await File(
      '${root.path}/session_attachments/$id',
    ).writeAsBytes(bytes);
    final branch = Thread('https://example.test')
      ..draftAttachments = [metadata];
    final original = Thread('https://example.test')
      ..turns.add(Turn('请翻译', 'test', attachments: [metadata]));
    final all = [original, branch];
    all.remove(original);
    await deleteAttachments(
      original.turns.single.attachments,
      retained: all.expand((e) => e.draftAttachments),
      store: AttachmentStore(root),
    );
    expect(await file.exists(), isTrue);
    all.remove(branch);
    await deleteAttachments(
      branch.draftAttachments,
      retained: all.expand((e) => e.draftAttachments),
      store: AttachmentStore(root),
    );
    expect(await file.exists(), isFalse);
    expect(await source.readAsBytes(), bytes);
  });

  test(
    'startup preserves drafts and unknown files but drops interrupted imports',
    () async {
      final store = AttachmentStore(root);
      final saved = await store.importFiles([
        source('保留.md', bytes),
        source('临时.md', bytes),
      ]);
      final unknown = await File(
        '${store.directory.path}/readme.md',
      ).writeAsBytes(bytes);
      final draft = Thread('https://example.test')
        ..draftAttachments = [saved.first];
      final restored = restartSession(draft);
      await pruneAttachments(restored.draftAttachments, store: store);
      expect(await store.read(restored.draftAttachments.single), bytes);
      expect(await unknown.readAsBytes(), bytes);
      await expectLater(
        store.read(saved.last),
        throwsA(isA<AttachmentException>()),
      );
    },
  );

  test(
    'Claude and Gemini are hydrated before native protocol translation',
    () async {
      final pdf = ascii.encode('%PDF-1.7\n%%EOF');
      await File('${root.path}/session_attachments/$id').writeAsBytes(pdf);
      final attachment = {
        ...metadata,
        'name': '摘要.pdf',
        'size': pdf.length,
        'kind': 'document',
        'mimeType': 'application/pdf',
      };
      final thread = Thread('https://example.test')
        ..turns.add(Turn('', 'test', attachments: [attachment]));
      for (final protocol in ['anthropic', 'gemini', 'chat', 'responses']) {
        final g = Gateway(
          protocol: protocol,
          responses: protocol == 'responses',
        ).withOptions(const ModelOptions(supportsFiles: true));
        final body = (await request(thread, g)).single;
        final part = (body['content'] as List).single;
        final file = {
          'filename': '摘要.pdf',
          'file_data': 'data:application/pdf;base64,${base64Encode(pdf)}',
        };
        expect(
          part,
          protocol == 'chat'
              ? {'type': 'file', 'file': file}
              : {'type': 'input_file', ...file},
        );
        expect(
          attachmentProblem([
            {
              ...attachment,
              'name': '摘要.docx',
              'mimeType':
                  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            },
          ], g),
          protocol == 'responses' ? isNull : isNotNull,
        );
      }
    },
  );
}
