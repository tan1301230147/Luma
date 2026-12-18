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

  test('One corrupt row leaves valid records readable and unchanged', () async {
    await vault.putRow({'id': '123', 'state': '成功'});
    await vault.file('row-124').writeAsString('{');
    await vault.save('row-125', {'id': '123'});
    await vault.save('row-126', []);
    expect(await vault.loadRows(), [
      {'id': '123', 'state': '成功'},
    ]);
    expect(vault.damagedRowCount, 3);
    expect(await vault.file('row-124').readAsString(), '{');
    await vault.clearRows();
    expect(await vault.loadRows(), isEmpty);
    expect(vault.damagedRowCount, 0);
  });
}
