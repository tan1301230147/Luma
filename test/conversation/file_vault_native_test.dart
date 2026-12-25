import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

void main() {
  late Directory root;
  late FileVault vault;
  File raw(String name) => File('${root.path}/$name');

  setUp(() async {
    final sandbox = await Directory.systemTemp.createTemp('luma-vault-');
    addTearDown(() => sandbox.delete(recursive: true));
    root = Directory('${sandbox.path}/合成 数据🌙/v2');
    vault = FileVault(root);
  });

  test(
    'A pending first read cannot overwrite a subsequent configuration',
    () async {
      final selected = Book.read(null).toJson();
      selected['items'][0]['label'] = '刚保存的配置';
      final initial = vault.read('gateway');
      final save = vault.save('gateway', selected);
      await initial;
      await save;
      expect(
        Book.read(await FileVault(root).read('gateway')).active.label,
        '刚保存的配置',
      );
    },
  );

  test('A linked vault root never redirects storage to its target', () async {
    final outside = await Directory(
      '${root.parent.path}/separate',
    ).create(recursive: true);
    final other = FileVault(outside);
    await other.save('theme', 'outside');
    await other.putRow({'id': '1'});
    final link = Link(root.path);
    if (Platform.isWindows) {
      // A directory junction works without the Developer Mode symlink privilege.
      final created = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'New-Item -ItemType Junction -Path $env:LUMA_LINK -Target $env:LUMA_TARGET -ErrorAction Stop | Out-Null',
        ],
        environment: {
          'LUMA_LINK': link.absolute.path,
          'LUMA_TARGET': outside.absolute.path,
        },
        stdoutEncoding: systemEncoding,
        stderrEncoding: systemEncoding,
      ).timeout(const Duration(seconds: 15));
      expect(created.exitCode, 0, reason: created.stderr as String);
    } else {
      await link.create(outside.path);
    }
    addTearDown(link.delete);
    for (final op in [
      () => vault.read('theme'),
      () => vault.save('theme', 'blocked'),
      () => vault.clearRows(),
      () => vault.conversationIds(),
    ]) {
      await expectLater(op(), throwsA(isA<FileSystemException>()));
    }
    expect(await other.read('theme'), 'outside');
    expect(await other.loadRows(), hasLength(1));
  });

  test(
    'Existing v2 configuration is read in place as editable UTF-8',
    () async {
      await root.create(recursive: true);
      final config = raw('config.json');
      const original =
          '\uFEFF{\r\n  "items": [{"label":"测试🌙","model":"m",'
          '"url":"https://example.invalid/v1","key":"synthetic",'
          '"responses":true}]\r\n}\r\n';
      await config.writeAsBytes(utf8.encode(original));
      final book = Book.read(await vault.read('gateway'));
      expect(book.active.label, '测试🌙');
      expect(book.active.key, 'synthetic');
      expect(book.active.protocol, 'responses');
      expect(await config.readAsBytes(), utf8.encode(original));

      final data = book.toJson();
      await vault.save('gateway', data);
      final expected = const JsonEncoder.withIndent('  ').convert(data);
      expect(await config.readAsBytes(), utf8.encode(expected));
      expect(await raw('gateway.json').exists(), isFalse);
      expect(await FileVault(root).read('gateway'), data);

      await config.writeAsString('{"items":[]}');
      await expectLater(vault.read('gateway'), throwsFormatException);
      expect(await config.readAsString(), '{"items":[]}');
    },
  );

  test('Large pre-encoded text is preserved byte for byte on disk', () async {
    final draft = '汉🌙e\u0301' * 200000;
    final content = '{\r\n  "draft": "$draft\\u0000尾"\r\n}\r\n';
    const name = 'Draft_v2-0';
    await vault.saveEncoded(name, content);
    final bytes = await raw('$name.json').readAsBytes();
    expect(listEquals(bytes, utf8.encode(content)), isTrue);
    final loaded = await FileVault(root).read(name);
    expect(loaded['draft'], '$draft\u0000尾');
  });

  test(
    'Invalid names cannot write or delete files outside the vault',
    () async {
      await root.create(recursive: true);
      final sibling = File('${root.parent.path}/outside.json');
      await sibling.writeAsString('42');
      for (final name in [
        '',
        '../outside',
        r'..\outside',
        'a.b',
        'a b',
        '主题',
      ]) {
        await expectLater(vault.read(name), throwsFormatException);
        await expectLater(vault.saveEncoded(name, '0'), throwsFormatException);
      }
      await expectLater(
        vault.deleteConversation('index'),
        throwsFormatException,
      );
      await expectLater(vault.deletePendingRow('abc'), throwsFormatException);
      expect(await sibling.readAsString(), '42');
      expect(await root.list().isEmpty, isTrue);
    },
  );

  test('只读取和清除合规的会话日志，保留其他目录、文件和旧记录', () async {
    final time = DateTime.utc(2026, 12, 21, 16, 5, 10).millisecondsSinceEpoch;
    final first = {'id': '100', 'state': '成功', 'time': time};
    final second = {'id': '101', 'time': time + 1200};
    await vault.putRow(first);
    await vault.putRow(second);
    const day = 'sessions/2026/12/21';
    const stamp = 'rollout-2026-12-21T16-05-10';
    const id = '01234567-0123-4567-abcd-0123456789ab';
    const name = '$stamp-$id.jsonl';
    final bad = await raw('$day/$name').writeAsBytes([0xff]);
    final unrelated = [
      'row-11.json',
      '$day/$name.bak',
      '$day/$name.123.tmp',
      '$day/$stamp-abc.jsonl',
      '$day/$stamp-${'-' * 36}.jsonl',
      'sessions/$name',
      'sessions/backup/2026/12/21/$name',
    ];
    for (final path in unrelated) {
      final file = await raw(path).create(recursive: true);
      await file.writeAsString('keep');
    }
    final folder = await Directory(
      raw('$day/$stamp-${id.replaceFirst('0', '1')}.jsonl').path,
    ).create();
    expect(await vault.loadRows(), [second, first]);
    expect(vault.damagedRowCount, 1);
    expect(await bad.readAsBytes(), [0xff]);
    await vault.clearRows();
    expect(vault.damagedRowCount, 0);
    expect(await bad.exists(), isFalse);
    final reopened = FileVault(root);
    expect(await reopened.loadRows(), isEmpty);
    expect(reopened.damagedRowCount, 0);
    expect(await folder.exists(), isTrue);
    for (final name in unrelated) {
      expect(await raw(name).readAsString(), 'keep');
    }
  });

  test('错配会话的用量事件拒绝加载与撤销且原始记录保持不变', () async {
    await vault.putRow({'id': '12', 'sessionId': 'one', 'state': '进行中'});
    final file = root.listSync(recursive: true).whereType<File>().single;
    final lines = await file.readAsLines();
    final event = jsonDecode(lines.last);
    expect(event['payload']['type'], 'token_count');
    event['luma']['sessionId'] = 'other';
    lines.last = jsonEncode(event);
    final damaged = '${lines.join('\n')}\n';
    await file.writeAsString(damaged);
    expect(await vault.loadRows(), isEmpty);
    expect(vault.damagedRowCount, 1);
    await expectLater(vault.deletePendingRow('12'), throwsFormatException);
    expect(await file.readAsString(), damaged);
  });

  test(
    'A failed replacement cleans up and queued operations keep order',
    () async {
      final blocker = await Directory(
        raw('theme.json').path,
      ).create(recursive: true);
      final failure = expectLater(
        vault.save('theme', 'blocked'),
        throwsA(isA<FileSystemException>()),
      );
      final row = {'id': '2', 'state': '进行中'};
      final writes = [
        vault.putRow({'id': '1'}),
        vault.clearRows(),
        vault.putRow(row),
      ];
      row['state'] = '成功';
      await Future.wait([failure, ...writes]);
      expect(await blocker.exists(), isTrue);
      final files = root.listSync(recursive: true).whereType<File>();
      expect(
        files.single.uri.pathSegments.last,
        matches(RegExp(r'^rollout-.*\.jsonl$')),
      );
      expect(await FileVault(root).loadRows(), [
        {'id': '2', 'state': '进行中'},
      ]);
    },
  );

  test(
    'Index recovery isolates mismatched IDs until repaired on disk',
    () async {
      final older = Thread('a', id: 'a' * 32)..time = DateTime.utc(2025);
      final newer = Thread('b', id: 'b' * 32)..time = DateTime.utc(2026);
      final broken = Thread('c', id: 'c' * 32);
      await root.create(recursive: true);
      for (final thread in [older, newer]) {
        await raw(
          'conversation-${thread.id}.json',
        ).writeAsString(jsonEncode(thread));
      }
      final mismatch = raw('conversation-${broken.id}.json');
      await mismatch.writeAsString(jsonEncode(older));
      for (final id in ['D' * 32, 'e' * 31, 'f' * 33, 'g' * 32]) {
        await raw('conversation-$id.json').writeAsString('{');
      }
      await raw('conversation-${'0' * 32}.json.123.tmp').writeAsString('{');
      await Directory(raw('conversation-${'1' * 32}.json').path).create();
      await vault.save('conversation-index', {
        'version': 2,
        'threads': [
          {'id': older.id},
          {'id': older.id},
        ],
      });

      final recovering = ConversationStore(FileVault(root));
      final visible = await recovering.load();
      expect(recovering.indexRecovered, isTrue);
      expect(recovering.damagedCount, 1);
      expect(visible.map((t) => t.id), [newer.id, older.id]);
      await recovering.save(visible);
      expect(await mismatch.readAsString(), jsonEncode(older));

      await mismatch.writeAsString(jsonEncode(broken));
      final repaired = ConversationStore(FileVault(root));
      expect((await repaired.load()).map((t) => t.id), [
        newer.id,
        older.id,
        broken.id,
      ]);
      expect(repaired.indexRecovered, isFalse);
      expect(repaired.damagedCount, 0);
    },
  );

  test(
    'Unrelated UTF-16 escapes keep index order and pending row semantics',
    () async {
      final lone = String.fromCharCode(0xd83d);
      final a = Thread('a', id: 'a' * 32)..time = DateTime.utc(2025);
      final b = Thread('b', id: 'b' * 32)..time = DateTime.utc(2026);
      final c = Thread('c', id: 'c' * 32);
      await ConversationStore(vault).save([a, b]);
      await vault.save('conversation-${c.id}', c);
      final index = await vault.read('conversation-index');
      index['threads'][0]['title'] = lone;
      await vault.save('conversation-index', index);
      final store = ConversationStore(FileVault(root));
      expect((await store.load()).map((t) => t.id), [a.id, b.id]);
      expect(store.indexRecovered, isFalse);
      await vault.putRow({'id': '12', 'state': '进行中', 'label': lone});
      await vault.deletePendingRow('12');
      expect(await vault.loadRows(), isEmpty);
    },
  );

  test(
    'A stale temporary file is preserved without blocking later saves',
    () async {
      await vault.save('theme', 'old');
      final temp = File('${vault.file('theme').path}.$pid.tmp');
      await temp.writeAsString('occupied');
      await vault.save('theme', 'new');
      expect(await temp.readAsString(), 'occupied');
      expect(await FileVault(root).read('theme'), 'new');
      expect(await root.list().length, 2);
    },
  );
}
