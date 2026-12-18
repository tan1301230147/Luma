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
  @override
  Future<void> save(String name, Object data) {
    final content = const JsonEncoder.withIndent('  ').convert(data);
    final write = _writes.then((_) async {
      await root.create(recursive: true);
      final target = file(name);
      final temp = File('${target.path}.$pid.tmp');
      await temp.writeAsString(content, flush: true);
      await temp.rename(target.path);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<List<File>> _rows() async => root
      .list()
      .where(
        (e) =>
            e is File &&
            RegExp(r'^row-[0-9]+\.json$').hasMatch(e.uri.pathSegments.last),
      )
      .cast<File>()
      .toList();
  @override
  Future<List> loadRows() async {
    final files = (await _rows())..sort((a, b) => b.path.compareTo(a.path));
    return [
      for (final f in files)
        await read(f.uri.pathSegments.last.split('.').first),
    ];
  }

  @override
  Future<void> putRow(Json row) => save('row-${row['id']}', row);
  @override
  Future<void> clearRows() async {
    await _writes;
    for (final f in await _rows()) {
      await f.delete();
    }
  }
}
