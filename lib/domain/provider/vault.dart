import 'package:flutter/services.dart';

typedef Json = Map<String, dynamic>;

abstract class Vault {
  static const channel = MethodChannel('luma/files');
  int get damagedRowCount => 0;
  Future<List> loadRows();
  Future<void> putRow(Json row) => throw UnimplementedError();
  Future<void> clearRows() => throw UnimplementedError();
  Future<dynamic> read(String name);
  Future<void> save(String name, Object data);
}
