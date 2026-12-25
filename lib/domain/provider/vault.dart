import 'package:flutter/services.dart';
import '../../infrastructure/storage/rollout.dart' show SessionRepository;

typedef Json = Map<String, dynamic>;

abstract class Vault {
  static const channel = MethodChannel('luma/files');
  SessionRepository get sessions => throw UnsupportedError('此存储不支持会话');
  int get damagedRowCount => 0;
  Future<List> loadRows();
  Future<void> putRow(Json row) => throw UnimplementedError();
  Future<void> deletePendingRow(String id) => throw UnimplementedError();
  Future<void> clearRows() => throw UnimplementedError();
  Future<dynamic> read(String name);
  Future<void> save(String name, Object data);

  /// Persist both validated documents or leave both originals intact.
  Future<void> migrateProfiles(Json config, Json assistants) =>
      throw UnsupportedError('当前存储不支持同时更新供应商与助手');
}
