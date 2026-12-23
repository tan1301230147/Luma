import 'dart:convert';

import 'package:luma_agent/data.dart';

class Memory extends Vault {
  final bool damaged;
  Memory({this.damaged = false});
  final values = <String, dynamic>{};
  final rows = <Json>[];
  @override
  Future<List> loadRows() async {
    if (damaged) throw const FormatException("one invalid usage row");
    return jsonDecode(jsonEncode(rows)) as List;
  }

  @override
  Future<void> save(String k, Object data) async {
    values[k] = jsonDecode(jsonEncode(data));
  }

  @override
  Future<void> migrateProfiles(Json config, Json assistants) async {
    values.addAll(
      jsonDecode(jsonEncode({'gateway': config, 'assistants': assistants})),
    );
  }

  @override
  Future<dynamic> read(String k) async => values[k];
  @override
  Future<void> putRow(Json row) async {
    final snapshot = jsonDecode(jsonEncode(row)) as Json;
    rows.removeWhere((item) => item['id'] == row['id']);
    rows.add(snapshot);
  }

  @override
  Future<void> deletePendingRow(String id) async {
    rows.removeWhere((item) => item['id'] == id && item['state'] == '进行中');
  }

  @override
  Future<void> clearRows() async => rows.clear();
}

const g = Gateway(
  url: 'https://example.invalid/v1',
  key: 'synthetic',
  model: 'm',
  models: ['m'],
);
