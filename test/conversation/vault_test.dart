import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/file_vault.dart';

void main() {
  late FileVault vault;
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('luma-vault-');
    addTearDown(() => directory.delete(recursive: true));
    vault = FileVault(Directory('${directory.path}/v2'));
  });

  test(
    'First launch has an empty ledger even before the directory exists',
    () async {
      expect(await vault.loadRows(), isEmpty);
    },
  );

  test('同一会话的损坏行和未完成尾行不影响此前及后续请求', () async {
    const first = {'id': '123', 'sessionId': 'demo', 'state': '成功'};
    const next = {'id': '124', 'sessionId': 'demo', 'state': '已停止'};
    await vault.putRow(first);
    final file = vault.root.listSync(recursive: true).whereType<File>().single;
    final original = await file.readAsString();
    const damaged = '[]\n{"payload":true}\n{';
    await file.writeAsString(damaged, mode: FileMode.append);
    expect(await vault.loadRows(), [first]);
    expect(vault.damagedRowCount, 3);
    expect(await file.readAsString(), '$original$damaged');
    await vault.putRow(next);
    expect(await file.readAsString(), startsWith('$original$damaged\n'));
    expect(await vault.loadRows(), [next, first]);
    expect(vault.damagedRowCount, 3);
    final saved = await file.readAsBytes();
    await expectLater(vault.clearRows(), throwsFormatException);
    expect(await file.readAsBytes(), saved);
    expect(await vault.loadRows(), [next, first]);
  });

  test('旧流水即便匹配请求编号也不会加载、撤销或随新日志清除', () async {
    const legacy = {'id': '125', 'state': '进行中'};
    await vault.save('row-125', legacy);
    final file = vault.file('row-125');
    final bytes = await file.readAsBytes();
    expect(await vault.loadRows(), isEmpty);
    await vault.deletePendingRow('125');
    expect(await file.readAsBytes(), bytes);
    const current = {'id': '125', 'state': '成功'};
    await vault.putRow(current);
    expect(await FileVault(vault.root).loadRows(), [current]);
    await vault.clearRows();
    expect(await file.readAsBytes(), bytes);
    expect(await FileVault(vault.root).loadRows(), isEmpty);
  });

  test('会话标识或用量字段类型损坏只隔离对应行，保留有效请求', () async {
    const first = {'id': '130', 'sessionId': 'demo', 'state': '成功', 'in': 8};
    const next = {'id': '131', 'sessionId': 'demo', 'state': '成功', 'in': 5};
    await vault.putRow(first);
    final file = vault.root.listSync(recursive: true).whereType<File>().single;
    final tokenCount = (await file.readAsLines()).last;
    for (var i = 0; i < 3; i++) {
      final line = jsonDecode(tokenCount);
      line['luma']['id'] = '${140 + i}';
      switch (i) {
        case 0:
          line['luma']['sessionId'] = 123;
        case 1:
          line['payload']['info'] = 'invalid';
        case 2:
          line['payload']['info']['last_token_usage'] = [];
      }
      await file.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append);
    }
    expect(await vault.loadRows(), [first]);
    expect(vault.damagedRowCount, 3);
    await vault.putRow(next);
    expect(await vault.loadRows(), [next, first]);
    expect(vault.damagedRowCount, 3);
  });
}
