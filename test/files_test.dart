import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';
import 'package:luma_agent/file_vault.dart';
import 'protocols/synthetic_api.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/meter.dart';

void main() {
  test('Windows 快速包按程序位置复用 Terra 配置和原会话', () async {
    final repo = await Directory.systemTemp.createTemp('luma-local-');
    addTearDown(() => repo.delete(recursive: true));
    final data = Directory('${repo.path}/docs/测试规范/Terra/profile/Luma/v2');
    final exe = File('${repo.path}/dist/Luma-Windows-x64-2.1.0+109/Luma.exe');
    await exe.create(recursive: true);
    expect(
      () => windowsTerraDirectory(exe),
      throwsA(isA<FileSystemException>()),
    );
    await data.create(recursive: true);
    final original = FileVault(data);
    await original.read('gateway');
    await ConversationStore(original).save([Thread('a')..draft = 'saved']);
    for (final version in ['2.1.0+109', '2.1.1+110']) {
      final app = File('${repo.path}/dist/Luma-Windows-x64-$version/Luma.exe');
      await app.create(recursive: true);
      final root = windowsTerraDirectory(app);
      final vault = FileVault(Directory('${root.path}/v2'));
      expect(
        await FileSystemEntity.identical(data.path, vault.root.path),
        isTrue,
      );
      expect((await ConversationStore(vault).load()).single.draft, 'saved');
      expect(await vault.read('gateway'), await original.read('gateway'));
    }
  });

  test('可编辑 JSON 配置与会话 JSONL 分开保存，清空用量保留配置', () async {
    final dir = await Directory.systemTemp.createTemp('luma-test-');
    addTearDown(() => dir.delete(recursive: true));
    final v = FileVault(dir);
    await v.read('gateway');
    final file = v.file('gateway');
    final example = jsonDecode(
      await File('config.example.json').readAsString(),
    );
    expect(parseConfig(example).active.model, defaultModel);
    example['items'][0]['label'] = 'My gateway';
    await file.writeAsString(jsonEncode(example));
    expect(Book.read(await v.read('gateway')).active.name, 'My gateway');
    await v.save('gateway', example);
    expect(jsonDecode(await file.readAsString()), example);
    final at = DateTime.utc(2026, 12, 21, 16, 5, 10).millisecondsSinceEpoch;
    final first = {'id': '100', 'state': '成功', 'time': at, 'sessionId': 'demo'};
    final next = {
      'id': '101',
      'state': '已停止',
      'time': at + 1000,
      'sessionId': 'demo',
    };
    await v.putRow(first);
    await v.putRow(next);
    expect(await FileVault(dir).loadRows(), [next, first]);
    final folder = Directory('${dir.path}/sessions/2026/12/21');
    final log = folder.listSync().whereType<File>().single;
    expect(
      log.uri.pathSegments.last,
      matches(
        RegExp(
          r'^rollout-2026-12-21T16-05-10-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.jsonl$',
        ),
      ),
    );
    final lines = (await log.readAsLines()).map(jsonDecode);
    expect(lines.first['type'], 'session_meta');
    expect(
      lines
          .where((e) => e['payload']['type'] == 'token_count')
          .map((e) => e['luma']['id']),
      ['100', '101'],
    );
    expect(await v.file('row-100').exists(), isFalse);
    expect(await v.file('row-101').exists(), isFalse);
    await v.clearRows();
    expect(await FileVault(dir).loadRows(), isEmpty);
    expect(await log.exists(), isFalse);
    expect(jsonDecode(await file.readAsString()), example);
    example['items'][0]['url'] = 'http://example.invalid/v1';
    expect(() => parseConfig(example), throwsFormatException);
  });
  for (final responses in [false, true]) {
    test(
      'Desktop SSE, usage and tool continuation responses=$responses',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('luma-http-');
        addTearDown(() => dir.delete(recursive: true));
        final ledger = Ledger(FileVault(dir));
        int count = 0;
        server.listen((req) async {
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          final res = req.response;
          void send(Map obj) => res.write('data: ${jsonEncode(obj)}\n\n');
          count++;
          if (count == 1) {
            if (responses) {
              send({
                'type': 'response.output_item.done',
                'item': {
                  'type': 'function_call',
                  'name': 'local_time',
                  'call_id': 'a',
                  'arguments': '{}',
                },
              });
            } else {
              send({
                'choices': [
                  {
                    'delta': {
                      'tool_calls': [
                        {
                          'index': 0,
                          'id': 'a',
                          'function': {'name': 'local_time', 'arguments': '{}'},
                        },
                      ],
                    },
                  },
                ],
              });
            }
          } else {
            expect(
              body[responses ? 'input' : 'messages'].last[responses
                  ? 'type'
                  : 'role'],
              responses ? 'function_call_output' : 'tool',
            );
            if (responses) {
              send({'type': 'response.output_text.delta', 'delta': 'ok'});
            } else {
              send({
                'choices': [
                  {
                    'delta': {'content': 'ok'},
                  },
                ],
              });
            }
          }
          final usage = {'input_tokens': 4, 'output_tokens': 2};
          if (responses) {
            send({
              'type': 'response.completed',
              'response': {'usage': usage},
            });
          } else {
            send({'usage': usage, 'choices': []});
            res.write('data: [DONE]\n\n');
          }
          await res.close();
        });
        final g = Gateway(
          url: 'http://127.0.0.1:${server.port}/v1',
          responses: responses,
        );
        final output = StringBuffer();
        await Agent.withApi(SyntheticApi.new, ledger).run(
          g,
          [
            {'role': 'user', 'content': 'test'},
          ],
          output.write,
          (_) {},
        );
        expect(output.toString(), 'ok');
        expect(ledger.rows.map((r) => r.total), [6, 6]);
      },
    );
  }
}
