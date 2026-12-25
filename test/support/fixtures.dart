import 'dart:convert';

import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';
import 'package:luma_agent/infrastructure/storage/rollout.dart';

class _TestSessions implements SessionRepository {
  _TestSessions(this.vault);
  final Memory vault;
  final events = <String, List<Json>>{};
  @override
  Future<Map<String, Json>?> index() async => {
    for (final id in events.keys) id: {},
  };
  @override
  Future<Map<String, HistoryReplay>> histories(
    Set<String> invalid,
    Map<String, Json>? index,
  ) async {
    final result = <String, HistoryReplay>{};
    for (final entry in events.entries) {
      final replay = HistoryReplay();
      entry.value.forEach(replay.accept);
      result[entry.key] = replay;
    }
    return result;
  }

  @override
  Future<void> commit(
    String id,
    List<Json> batch,
    bool archive,
    HistoryReplay replay,
  ) async {
    (events[id] ??= []).addAll(batch);
  }

  @override
  Future<void> writeIndex(List<Json> entries) async {
    final keep = {
      for (final row in entries)
        (row['id'] as String).replaceAll('-', ''):
            events[(row['id'] as String).replaceAll('-', '')]!,
    };
    await vault.save('rollouts', keep.values.toList());
    events
      ..clear()
      ..addAll(keep);
  }

  @override
  Future<void> deleteThread(String id) async {
    events.remove(id);
  }
}

class Memory extends Vault {
  @override
  late final SessionRepository sessions = _TestSessions(this);
  Future<void> seedThreads(List<Thread> items) =>
      ConversationStore(this).save(items);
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
