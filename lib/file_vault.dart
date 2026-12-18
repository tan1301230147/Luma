import 'dart:convert';
import 'dart:io';
import 'data.dart';

Directory desktopDirectory() {
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE']!;
  final base = Platform.isWindows
      ? env['APPDATA'] ?? home
      : Platform.isMacOS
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
    final f = file(name);
    if (!await f.exists()) {
      if (name == 'gateway') await save(name, Book.read(null).toJson());
      return null;
    }
    final decoded = jsonDecode(await f.readAsString());
    return name == 'gateway' ? parseConfig(decoded).toJson() : decoded;
  }

  Future<void> _writes = Future.value();

  Future<void> _enqueue(Future<void> Function() run) {
    final write = _writes.then((_) => run());
    _writes = write.catchError((Object _) {});
    return write;
  }

  @override
  Future<void> save(String name, Object data) =>
      saveEncoded(name, const JsonEncoder.withIndent('  ').convert(data));

  /// Already encoded before queuing, so subsequent edits cannot change it.
  Future<void> saveEncoded(String name, String content) {
    return _enqueue(() async {
      await root.create(recursive: true);
      final target = file(name);
      final temp = File('${target.path}.$pid.tmp');
      try {
        await temp.writeAsString(content, flush: true);
        await temp.rename(target.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
  }

  Future<List<File>> _files(RegExp pattern) async {
    if (!await root.exists()) return [];
    return root
        .list(followLinks: false)
        .where((e) => e is File && pattern.hasMatch(e.uri.pathSegments.last))
        .cast<File>()
        .toList();
  }

  static final _conversation = RegExp(r'^conversation-([0-9a-f]{32})\.json$');

  Future<List<String>> conversationIds() async => [
    for (final f in await _files(_conversation))
      _conversation.firstMatch(f.uri.pathSegments.last)!.group(1)!,
  ];

  Future<void> deleteConversation(String id) => _enqueue(() async {
    final name = 'conversation-$id';
    if (!_conversation.hasMatch('$name.json')) throw const FormatException();
    final target = file(name);
    if (await target.exists()) await target.delete();
  });

  Future<List<File>> _rows() => _files(RegExp(r'^row-[0-9]+\.json$'));

  int _damagedRowCount = 0;
  @override
  int get damagedRowCount => _damagedRowCount;

  @override
  Future<List> loadRows() async {
    final files = (await _rows())..sort((a, b) => b.path.compareTo(a.path));
    final rows = <Json>[];
    _damagedRowCount = 0;
    for (final f in files) {
      final name = f.uri.pathSegments.last.split('.').first;
      try {
        final row = await read(name);
        if (row is! Json || row['id'] != name.substring(4)) {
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
  Future<void> clearRows() => _enqueue(() async {
    for (final f in await _rows()) {
      await f.delete();
    }
    _damagedRowCount = 0;
  });
}
