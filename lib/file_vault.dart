import 'dart:convert';
import 'dart:io';
import 'data.dart';
import 'infrastructure/storage/native_storage.dart';

// Only the local Windows build uses dist/<versioned folder>/Luma.exe.
// Keep credentials and conversations in the workspace, outside the bundle.
Directory windowsTerraDirectory(File executable) {
  final repo = executable.parent.parent.parent;
  final root = Directory('${repo.path}/docs/测试规范/Terra/profile/Luma');
  if (!File('${root.path}/v2/config.json').existsSync()) {
    throw const FileSystemException('未找到本地 Terra 配置，请从项目的 dist 版本目录启动。');
  }
  return root;
}

Directory desktopDirectory() {
  if (Platform.isWindows && const bool.fromEnvironment('LUMA_LOCAL_TERRA')) {
    return windowsTerraDirectory(File(Platform.resolvedExecutable));
  }
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE']!;
  final base = Platform.isWindows
      ? env['APPDATA'] ?? home
      : Platform.isMacOS || Platform.isIOS
      ? '$home/Library/Application Support'
      : env['XDG_CONFIG_HOME'] ?? '$home/.config';
  return Directory('$base/Luma');
}

class FileVault extends Vault {
  final Directory root;
  FileVault(this.root);
  File file(String name) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name)) {
      throw const FormatException();
    }
    return File('${root.path}/${name == "gateway" ? "config" : name}.json');
  }

  @override
  Future<dynamic> read(String name) async {
    var raw = await storage(root, StorageOp.read, name);
    if (raw == null && name == 'gateway') {
      // An explicit save may have queued while the first read was in flight.
      // Recheck inside that queue before installing the first-run defaults.
      await _enqueue(() async {
        raw = await storage(root, StorageOp.read, name);
        if (raw == null) {
          await storage(
            root,
            StorageOp.write,
            name,
            _encode(Book.read(null).toJson()),
          );
        }
      });
    }
    if (raw == null) return null;
    final decoded = jsonDecode(raw!);
    if (name != 'gateway') return decoded;
    final validated = parseConfig(decoded);
    if (!validated.items.any((g) => g.needsToolMigration)) {
      return validated.toJson();
    }
    // Retain legacy fields until the paired migration can commit, but resolve
    // provider identity from the validated, normalized URL just as on import.
    for (final (i, item) in validated.items.indexed) {
      decoded['items'][i]['url'] = item.url;
      decoded['items'][i]['id'] = item.id;
    }
    return decoded;
  }

  Future<void> _writes = Future.value();

  Future<void> _enqueue(Future<void> Function() run) {
    final write = _writes.then((_) => run());
    _writes = write.catchError((Object _) {});
    return write;
  }

  String _encode(Object data) =>
      const JsonEncoder.withIndent('  ').convert(data);

  @override
  Future<void> save(String name, Object data) =>
      saveEncoded(name, _encode(data));

  /// Already encoded before queuing, so subsequent edits cannot change it.
  Future<void> saveEncoded(String name, String content) => _enqueue(() async {
    await storage(root, StorageOp.write, name, content);
  });

  @override
  Future<void> migrateProfiles(Json config, Json assistants) {
    final pair = '${_encode(config)}\u0000${_encode(assistants)}';
    return _enqueue(() async {
      await storage(root, StorageOp.migrateProfiles, '', pair);
    });
  }

  Future<List<String>?> readConversationIndex() async {
    final result = await storage(root, StorageOp.readIndex);
    return result == null ? null : (jsonDecode(result) as List).cast<String>();
  }

  Future<List<String>> _ids(StorageOp operation) async =>
      (jsonDecode((await storage(root, operation))!) as List).cast<String>();

  Future<List<String>> conversationIds() => _ids(StorageOp.conversations);

  Future<void> deleteConversation(String id) => _enqueue(() async {
    await storage(root, StorageOp.deleteConversation, id);
  });

  int _damagedRowCount = 0;
  @override
  int get damagedRowCount => _damagedRowCount;

  @override
  Future<List> loadRows() async {
    final ids = await _ids(StorageOp.rows);
    final rows = <Json>[];
    _damagedRowCount = 0;
    for (final id in ids) {
      try {
        final row = await read('row-$id');
        if (row is! Json || row['id'] != id) {
          throw const FormatException();
        }
        rows.add(row);
      } on FormatException {
        _damagedRowCount++;
      } on FileSystemException {
        _damagedRowCount++;
      }
    }
    return rows;
  }

  @override
  Future<void> putRow(Json row) => save('row-${row['id']}', row);
  @override
  Future<void> deletePendingRow(String id) => _enqueue(() async {
    await storage(root, StorageOp.deletePendingRow, id);
  });

  @override
  Future<void> clearRows() => _enqueue(() async {
    await storage(root, StorageOp.clearRows);
    _damagedRowCount = 0;
  });
}
