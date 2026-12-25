import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/file_vault.dart';

void main() {
  test('Rollout 按会话追加，累计量不重复，重启按实际分项读取', () async {
    final root = await Directory.systemTemp.createTemp('rollout-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    for (final i in [1, 2]) {
      final row = {
        'id': '$i',
        'time': 1798074000000 + i,
        'sessionId': 'demo',
        'turnId': 't$i',
        'model': 'gpt-5',
        'state': '成功',
        'in': 100 * i,
        'cache': 40 * i,
        'write': 10 * i,
        'out': 30 * i,
        'total': 130 * i,
      };
      await vault.putRow(row);
      await vault.putRow(row);
    }
    final file = root.listSync(recursive: true).whereType<File>().single;
    expect(file.path, endsWith('.jsonl'));
    final lines = (await file.readAsLines())
        .map((s) => jsonDecode(s) as Map)
        .toList();
    expect(lines.first['type'], 'session_meta');
    final info = lines.last['payload']['info'];
    expect(info['total_token_usage']['total_tokens'], 390);
    expect(info['total_token_usage']['cache_write_input_tokens'], 30);
    expect(info['last_token_usage']['input_tokens'], 200);
    expect(await FileVault(root).loadRows(), hasLength(2));
    final fixture = Platform.environment['LUMA_ROLLOUT_FIXTURE'];
    if (fixture != null) {
      await file.copy('$fixture/${file.uri.pathSegments.last}');
    }
  });
  test('半个中文字符和错误计数不影响相邻请求，缺失缓存不伪装成零', () async {
    final root = await Directory.systemTemp.createTemp('tail-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final row = {'id': '1', 'sessionId': 'abc', 'in': 32, 'out': 4};
    await vault.putRow(row);
    final f = root.listSync(recursive: true).whereType<File>().single;
    final bad = jsonDecode((await f.readAsLines()).last);
    bad['payload']['info']['last_token_usage']['input_tokens'] = 'invalid';
    await f.writeAsBytes([
      ...utf8.encode(jsonEncode(bad)),
      10,
      0xe4,
      0xb8,
    ], mode: FileMode.append);
    await vault.putRow({...row, 'id': '2', 'cache': 0});
    expect(await vault.loadRows(), hasLength(2));
    expect(vault.damagedRowCount, 2);
    final info = (await vault.log.read('abc')).last['payload']['info'];
    expect(info['total_token_usage'].containsKey('cached_input_tokens'), false);
    expect(info['total_token_usage']['input_tokens'], 64);
  });
}
