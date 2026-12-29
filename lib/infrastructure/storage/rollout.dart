import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../../data.dart';
import 'native_storage.dart';

part 'rollout_history.dart';

const _fields = {
  'in': 'input_tokens',
  'out': 'output_tokens',
  'cache': 'cached_input_tokens',
  'write': 'cache_write_input_tokens',
  'reasoningTokens': 'reasoning_output_tokens',
  'total': 'total_tokens',
};
String rolloutId(String session) {
  if (RegExp(r'^[0-9a-f]{32}$').hasMatch(session)) {
    return '${session.substring(0, 8)}-${session.substring(8, 12)}-${session.substring(12, 16)}-${session.substring(16, 20)}-${session.substring(20)}';
  }
  final h = sha256.convert(utf8.encode('luma:$session')).toString();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-a${h.substring(17, 20)}-${h.substring(20, 32)}';
}

Json event(String type, Json payload, String at, Json meta) => {
  'timestamp': DateTime.fromMillisecondsSinceEpoch(
    DateTime.parse(at).millisecondsSinceEpoch,
    isUtc: true,
  ).toIso8601String(),
  'type': type,
  'payload': payload,
  'luma': meta,
};

/// Rebuild counters for a selected request/turn, never carry another turn's usage.
void accumulate(Json line, Json sums) {
  final payload = line['payload'];
  if (payload['type'] != 'token_count') return;
  final info = payload['info'];
  if (info == null) return;
  final last = info['last_token_usage'];
  for (final k in _fields.values) {
    final previous = sums.containsKey(k) ? sums[k] : 0;
    sums[k] =
        last[k] is int &&
            previous is int &&
            last[k] <= 0x7fffffffffffffff - previous
        ? previous + (last[k] as int)
        : null;
  }
  info['total_token_usage'] = {
    for (final k in sums.keys)
      if (sums[k] != null) k: sums[k],
  };
}

abstract interface class SessionRepository {
  Future<Map<String, Json>?> index();
  Future<Map<String, HistoryReplay>> histories(
    Set<String> invalid,
    Map<String, Json>? index,
  );
  Future<void> commit(
    String id,
    List<Json> batch,
    bool archive,
    HistoryReplay replay,
  );
  Future<void> writeIndex(List<Json> entries);
  Future<void> deleteThread(String id);
}

class RolloutLog implements SessionRepository {
  RolloutLog(this.root);
  final Directory root;
  // Discardable per-session counters. Rebuild after a restart or an external edit.
  final _paths = <String, File>{};
  final _usage =
      <
        String,
        ({
          int size,
          DateTime modified,
          Json totals,
          Map<String, bool> finalRows,
        })
      >{};
  Future<void> _checkFile(File f) async {
    var parent = f.parent;
    for (var i = 0; i < (_archived(f) ? 2 : 5); i++) {
      await _check(parent, FileSystemEntityType.directory);
      parent = parent.parent;
    }
    await _check(f, FileSystemEntityType.file);
  }

  Future<File?> _known(String session) async {
    final f = _paths[session];
    if (f == null) return null;
    await _checkFile(f);
    if (await f.exists()) return f;
    _paths.remove(session);
    _usage.remove(session);
    return null;
  }

  static final _queues = <String, Future<void>>{};
  Future<T> _serial<T>(Future<T> Function() fn) {
    final key = root.absolute.path;
    final task = (_queues[key] ?? Future<void>.value()).then((_) => fn());
    final tail = task.then<void>((_) {}, onError: (Object _) {});
    _queues[key] = tail;
    tail.whenComplete(() {
      if (identical(_queues[key], tail)) _queues.remove(key);
    });
    return task;
  }

  static final _name = RegExp(
    r'^rollout-\d{4}-\d\d-\d\dT\d\d-\d\d-\d\d-([a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12})\.jsonl$',
  );
  Future<void> _check(
    FileSystemEntity entry,
    FileSystemEntityType expected,
  ) async {
    final type = await FileSystemEntity.type(entry.path, followLinks: false);
    if (type != FileSystemEntityType.notFound && type != expected) {
      throw const FileSystemException('日志路径不可用');
    }
  }

  bool _archived(File file) =>
      file.parent.uri.pathSegments.where((s) => s.isNotEmpty).last ==
      'archived_sessions';

  Stream<File> _files([String? session]) async* {
    await _check(root, FileSystemEntityType.directory);
    final id = session == null ? null : rolloutId(session);
    for (final archived in [false, true]) {
      final dir = Directory(
        '${root.path}/${archived ? "archived_sessions" : "sessions"}',
      );
      await _check(dir, FileSystemEntityType.directory);
      if (!await dir.exists()) continue;
      await for (final f in dir.list(
        recursive: !archived,
        followLinks: false,
      )) {
        if (f is! File) continue;
        final parts = f.uri.pathSegments
            .skip(dir.uri.pathSegments.length - 1)
            .toList();
        if (!archived &&
            (parts.length != 4 ||
                !RegExp(
                  r'^\d{4}/\d\d/\d\d$',
                ).hasMatch(parts.take(3).join('/')))) {
          continue;
        }
        final match = _name.firstMatch(parts.last);
        if (match != null && (id == null || match.group(1) == id)) yield f;
      }
    }
  }

  Future<Directory> _directory(Iterable<String> parts) async {
    var dir = root;
    await _check(dir, FileSystemEntityType.directory);
    for (final part in parts) {
      dir = Directory('${dir.path}/$part');
      await _check(dir, FileSystemEntityType.directory);
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _file(String session, String at) async {
    final existing =
        await _known(session) ??
        (await _files(session).take(1).toList()).firstOrNull;
    if (existing != null) return _paths[session] = existing;
    final date = at.substring(0, 10);
    final dir = await _directory(['sessions', ...date.split('-')]);
    final stamp = at.substring(0, 19).replaceAll(':', '-');
    final file = File('${dir.path}/rollout-$stamp-${rolloutId(session)}.jsonl');
    await _check(file, FileSystemEntityType.file);
    return _paths[session] = file;
  }

  final _activeHistory = <String, WeakReference<HistoryReplay>>{};
  bool manages(String id) => _activeHistory[id]?.target != null;
  int generation = 0;
  int damaged = 0;

  // Decode lines independently so a torn UTF-8 sequence cannot discard a
  // complete event in the same filesystem chunk.
  Stream<List<int>> _lines(File f) async* {
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in f.openRead()) {
      int start = 0;
      for (int i = 0; i < chunk.length; i++) {
        if (chunk[i] != 10) continue;
        buffer.add(chunk.sublist(start, i));
        yield buffer.takeBytes();
        start = i + 1;
      }
      if (start < chunk.length) buffer.add(chunk.sublist(start));
    }
    if (buffer.isNotEmpty) yield buffer.takeBytes();
  }

  Stream<Json> _read(
    File f, {
    HistoryReplay? history,
    void Function(Json, int, List<int>, int)? locate,
    void Function(int)? onDamage,
  }) async* {
    var number = 0;
    var offset = 0;
    await for (final raw in _lines(f)) {
      number++;
      final start = offset;
      offset += raw.length + 1;
      if (raw.isEmpty) continue;
      try {
        final line = jsonDecode(utf8.decode(raw));
        if (line is! Json ||
            line['payload'] is! Json ||
            line['luma'] is! Json) {
          throw const FormatException();
        }
        if (line['type'] == 'session_meta') {
          if (line['luma']['format'] != 'rollout') return;
          final id = line['luma']['sessionId'];
          if (id is! String || line['payload']['id'] != rolloutId(id)) {
            damaged++;
            onDamage?.call(number);
            return;
          }
        }
        final session = line['luma']['sessionId'];
        final info = line['payload']['info'];
        if (info != null &&
            (info is! Json || info['last_token_usage'] is! Json)) {
          throw const FormatException();
        }
        if (session != null &&
            (session is! String ||
                !f.path.endsWith('${rolloutId(session)}.jsonl'))) {
          throw const FormatException();
        }
        if (info != null) {
          final usage = info['last_token_usage'] as Json;
          for (final key in _fields.values) {
            if (usage.containsKey(key) &&
                (usage[key] is! int || usage[key] < 0)) {
              throw const FormatException();
            }
          }
        }
        history?.locate(line, start, raw.length);
        locate?.call(line, start, raw, number);
        yield line;
      } on FormatException {
        damaged++;
        onDamage?.call(number);
      }
    }
  }

  // Reuse the ledger's mandatory scan for long files. Never persist these
  // offsets, and bound the cache independently of the number of sessions.
  final _directories = <String, _RolloutDirectory>{};

  void _remember(_RolloutDirectory entry) {
    _directories.remove(entry.file.path);
    if (entry.count > 32768) return;
    _directories[entry.file.path] = entry;
    while (_directories.length > 32 ||
        _directories.values.fold<int>(0, (n, e) => n + e.count) > 32768) {
      _directories.remove(_directories.keys.first);
    }
  }

  Future<RolloutPages> pages(String session) => _serial(() async {
    final indexes = <_RolloutDirectory>[];
    final broken = <String>[];
    String? first;
    await for (final f in _files(session)) {
      final stat = await f.stat();
      var entry = _directories[f.path];
      if (entry == null || !entry.matches(stat)) {
        entry = _RolloutDirectory(f, stat);
        await _read(
          f,
          locate: entry.locate,
          onDamage: entry.broken.add,
        ).drain<void>();
        _remember(entry);
      }
      indexes.add(entry);
      first ??= entry.first;
      for (final number in entry.broken) {
        broken.add('文件 ${indexes.length} 第 $number 行');
      }
    }
    return RolloutPages(
      first,
      broken,
      (id) => _serial(() async {
        final result = <Json>[];
        for (final entry in indexes) {
          final spans = entry.ranges[id];
          if (spans == null) continue;
          await _checkFile(entry.file);
          final handle = await entry.file.open();
          try {
            for (final span in spans) {
              await handle.setPosition(span.offset);
              final bytes = await handle.read(span.length);
              if (sha256.convert(bytes) != span.digest) {
                throw const FormatException('日志已更改，请重新打开');
              }
              result.add(jsonDecode(utf8.decode(bytes)) as Json);
            }
          } finally {
            await handle.close();
          }
        }
        return result;
      }),
    );
  });

  Future<List<Json>> read(String session) => _serial(() async {
    damaged = 0;
    final lines = <Json>[];
    await for (final file in _files(session)) {
      lines.addAll(await _read(file).toList());
    }
    return lines;
  });
  // A history transaction and its request diagnostics share one journal.
  // Redact only the requested family. Never unlink an unreadable history.
  Future<void> clear([String? session]) => _serial(() async {
    if (session == null) generation++;
    for (final f in await _files(session).toList()) {
      final before = damaged;
      final entries = await _read(f).toList();
      if (damaged != before) throw const FormatException('会话记录损坏，已保留原文件');
      if (entries.isEmpty) continue;
      final retained = entries
          .where(
            (line) =>
                line['type'] == 'session_meta' ||
                line['luma']['history'] == true,
          )
          .toList();
      if (retained.every((e) => e['type'] == 'session_meta')) {
        await f.delete();
      } else if (retained.length != entries.length) {
        final active =
            _activeHistory[entries.first['luma']['sessionId']]?.target;
        active?.detach();
        await storage(
          f.parent,
          StorageOp.replaceJournal,
          f.uri.pathSegments.last.split('.').first,
          retained.map((e) => '${jsonEncode(e)}\n').join(),
        );
        if (active != null) {
          active._ranges.clear();
          var offset = 0;
          for (final line in retained) {
            final size = utf8.encode(jsonEncode(line)).length;
            active.locate(line, offset, size);
            offset += size + 1;
          }
        }
      }
    }
    _paths.clear();
    _usage.clear();
    damaged = 0;
  });

  File get _index => File('${root.path}/session_index.jsonl');

  Future<void> _move(String id, File f, bool archive) async {
    if (_archived(f) == archive) return;
    final name = f.uri.pathSegments.last;
    final dir = await _directory(
      archive
          ? ['archived_sessions']
          : ['sessions', ...name.substring(8, 18).split('-')],
    );
    final target = File('${dir.path}/$name');
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException('目标会话已存在');
    }
    _paths[id] = await f.rename(target.path);
  }

  @override
  Future<void> commit(
    String id,
    List<Json> batch,
    bool archive,
    HistoryReplay replay,
  ) => _serial(() async {
    if (replay.session != null &&
        await _known(id) == null &&
        await _files(id).isEmpty) {
      throw const FileSystemException('会话已不存在，无法追加');
    }
    if (batch.isNotEmpty) await _append(id, batch, history: replay);
    final f =
        await _known(id) ?? (await _files(id).take(1).toList()).firstOrNull;
    if (f == null) throw const FileSystemException('会话不存在');
    await _move(id, f, archive);
    replay.file = _paths[id] ?? f;
    final stat = await replay.file!.stat();
    replay.stamp = {
      'size': stat.size,
      'modified': stat.modified.microsecondsSinceEpoch,
    };
    _activeHistory[id] = WeakReference(replay);
  });

  @override
  Future<void> writeIndex(List<Json> entries) => _serial(() async {
    for (final item in entries) {
      final id = (item['id'] as String).replaceAll('-', '');
      final cache = _activeHistory[id]?.target?.cache();
      if (cache != null) item['cache'] = cache;
    }
    await storage(
      root,
      StorageOp.replaceJournal,
      'session_index',
      entries.map((e) => '${jsonEncode(e)}\n').join(),
    );
  });

  @override
  Future<Map<String, Json>?> index() async {
    await _check(root, FileSystemEntityType.directory);
    await _check(_index, FileSystemEntityType.file);
    if (!await _index.exists()) return null;
    try {
      final ids = <String, Json>{};
      for (final line in await _index.readAsLines()) {
        final row = jsonDecode(line);
        if (row is! Json || row['id'] is! String) return null;
        final id = (row['id'] as String).replaceAll('-', '');
        if (!HistoryReplay._id.hasMatch(id) ||
            rolloutId(id) != row['id'] ||
            ids.containsKey(id)) {
          return null;
        }
        ids[id] = row;
      }
      return ids;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<Map<String, HistoryReplay>> histories(
    Set<String> invalid,
    Map<String, Json>? index,
  ) => _serial(() async {
    final result = <String, HistoryReplay>{};
    await for (final f in _files()) {
      final id = RolloutLog._name
          .firstMatch(f.uri.pathSegments.last)!
          .group(1)!
          .replaceAll('-', '');
      var history = HistoryReplay();
      final before = damaged;
      try {
        var hit = false;
        if (index?[id]?['cache'] case final Json entry) {
          try {
            hit = await history.restoreIndex(f, id, entry);
          } on Object catch (e) {
            if (e is! TypeError &&
                e is! FormatException &&
                e is! ArgumentError &&
                e is! FileSystemException) {
              rethrow;
            }
          }
        }
        if (!hit) {
          history = HistoryReplay()
            ..file = f
            ..rebuildIndex = true;
          await for (final e in _read(f, history: history)) {
            history.accept(e);
          }
          final stat = await f.stat();
          history.stamp = {
            'size': stat.size,
            'modified': stat.modified.microsecondsSinceEpoch,
          };
        }
        if (history.state == null) {
          if (before != damaged || history._pending.isNotEmpty) invalid.add(id);
          continue;
        }
        if (result.containsKey(id) || invalid.contains(id)) {
          invalid.add(id);
          result.remove(id);
          continue;
        }
        history.state!['archived'] = _archived(f);
        history.damaged =
            history.damaged || before != damaged || history._pending.isNotEmpty;
        history._pending.clear();
        result[id] = history;
        _activeHistory[id] = WeakReference(history);
        _paths[id] = f;
      } on Object catch (error) {
        if (error is! FormatException &&
            error is! TypeError &&
            error is! ArgumentError &&
            error is! FileSystemException &&
            error is! StateError) {
          rethrow;
        }
        invalid.add(id);
      }
    }
    return result;
  });

  @override
  Future<void> deleteThread(String session) => _serial(() async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(session)) {
      throw const FormatException();
    }
    _activeHistory.remove(session)?.target?.detach();
    for (final file in await _files(session).toList()) {
      await file.delete();
    }
    _paths.remove(session);
    _usage.remove(session);
  });

  Future<void> _append(
    String session,
    List<Json> lines, {
    HistoryReplay? history,
  }) async {
    if (lines.isEmpty) return;
    final at = lines.first['timestamp'] as String;
    final f = await _file(session, at);
    final empty = !await f.exists() || await f.length() == 0;
    if (!empty && lines.first['type'] == 'session_meta') {
      lines = lines.skip(1).toList();
      if (lines.isEmpty) return;
    }
    if (lines.first['type'] != 'session_meta' && empty) {
      lines.insert(
        0,
        event(
          'session_meta',
          {
            'id': rolloutId(session),
            'timestamp': at,
            'originator': 'luma',
            'model_provider': lines.first['luma']['provider'] ?? 'custom',
          },
          at,
          {'sessionId': session, 'format': 'rollout'},
        ),
      );
    }
    final cached = _usage[session];
    if (cached != null) {
      final stat = await f.stat();
      if (stat.size != cached.size || stat.modified != cached.modified) {
        _usage.remove(session);
      }
    }
    var separator = '';
    if (await f.exists() && await f.length() > 0) {
      final handle = await f.open();
      try {
        await handle.setPosition(await handle.length() - 1);
        if (await handle.readByte() != 10) separator = '\n';
      } finally {
        await handle.close();
      }
    }
    final bytes = BytesBuilder(copy: false)..add(utf8.encode(separator));
    final base = await f.exists() ? await f.length() : 0;
    final spans = <(int, int)>[];
    for (final line in lines) {
      final encoded = utf8.encode(jsonEncode(line));
      spans.add((base + bytes.length, encoded.length));
      bytes
        ..add(encoded)
        ..addByte(10);
    }
    await f.writeAsBytes(bytes.takeBytes(), mode: FileMode.append, flush: true);
    if (history != null) {
      for (final (i, line) in lines.indexed) {
        history.locate(line, spans[i].$1, spans[i].$2);
      }
    }
    if (cached != null && _usage.containsKey(session)) {
      final stat = await f.stat();
      _usage[session] = (
        size: stat.size,
        modified: stat.modified,
        totals: cached.totals,
        finalRows: cached.finalRows,
      );
    }
  }

  Future<void> append(
    String session,
    List<Json> lines, {
    bool existing = false,
  }) => _serial(() async {
    if (existing &&
        await _known(session) == null &&
        await _files(session).isEmpty) {
      throw const FileSystemException('日志已删除');
    }
    await _append(session, lines);
  });
  Future<void> put(Json row) => _serial(() async {
    final session = row['sessionId'] as String? ?? 'request-${row['id']}';
    final at = DateTime.fromMillisecondsSinceEpoch(
      row['time'] as int? ?? DateTime.now().millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();
    final f = await _file(session, at);
    final stat = await f.stat();
    final cached = _usage[session];
    final sums = <String, dynamic>{};
    final states = <String, bool>{};
    if (cached != null &&
        stat.size == cached.size &&
        stat.modified == cached.modified) {
      sums.addAll(cached.totals);
      states.addAll(cached.finalRows);
    } else if (stat.type == FileSystemEntityType.file) {
      await for (final e in _read(f)) {
        if (e['payload']['type'] != 'token_count') continue;
        final prev = e['luma'];
        if (prev['id'] is! String) continue;
        states[prev['id']] = prev['state'] != '进行中';
        accumulate(e, sums);
      }
    }
    final previous = states[row['id']];
    if (previous != null && (previous || row['state'] == '进行中')) return;
    states[row['id']] = row['state'] != '进行中';
    final data = {...row}
      ..removeWhere(
        (k, v) =>
            _fields.containsKey(k) ||
            const {
              'rates',
              'rateSource',
              'cnyExchangeRate',
              'paymentMultiplier',
            }.contains(k),
      );
    final last = {
      for (final k in _fields.keys)
        if (row[k] is int) _fields[k]!: row[k],
    };
    final entry = event(
      'event_msg',
      {
        'type': 'token_count',
        'info': last.isEmpty
            ? null
            : {
                'last_token_usage': last,
                'model_context_window': row['contextWindow'],
              },
        'rate_limits': null,
      },
      at,
      data,
    );
    accumulate(entry, sums);
    await _append(session, [
      event(
        'turn_context',
        {
          'model': row['model'] ?? 'unknown',
          'turn_id': row['turnId'] ?? row['id'],
        },
        at,
        {
          for (final k in [
            'id',
            'turnId',
            'sessionId',
            'provider',
            'mode',
            'purpose',
          ])
            if (row[k] != null) k: row[k],
        },
      ),
      entry,
    ]);
    final after = await f.stat();
    _usage[session] = (
      size: after.size,
      modified: after.modified,
      totals: sums,
      finalRows: states,
    );
    if (_usage.length > 32) _usage.remove(_usage.keys.first);
    if (_paths.length > 128) _paths.remove(_paths.keys.first);
  });
  Future<List<Json>> rows() => _serial(() async {
    damaged = 0;
    final result = <String, Json>{};
    await for (final f in _files()) {
      try {
        final stat = await f.stat();
        final index = stat.size >= 256 * 1024
            ? _RolloutDirectory(f, stat)
            : null;
        await for (final line in _read(
          f,
          locate: index?.locate,
          onDamage: index?.broken.add,
        )) {
          final payload = line['payload'];
          if (payload['type'] != 'token_count') continue;
          final row = line['luma'] as Json;
          final usage = payload['info']?['last_token_usage'];
          if (row['id'] is! String) {
            damaged++;
            continue;
          }
          if (row['withdrawn'] == true) {
            result.remove(row['id']);
            continue;
          }
          result[row['id']] = {
            ...row,
            for (final k in _fields.keys)
              if (usage?[_fields[k]] is int) k: usage[_fields[k]],
          };
        }
        if (index != null) _remember(index);
      } on FormatException {
        damaged++;
      }
    }
    return result.values.toList()
      ..sort((a, b) => b['id'].toString().compareTo(a['id']));
  });
  Future<void> discard(String id) async {
    if (!RegExp(r'^\d+$').hasMatch(id)) throw const FormatException();
    final row = (await rows()).where((r) => r['id'] == id).firstOrNull;
    if (row == null && damaged == 0) return;
    if (row == null || row['state'] != '进行中') throw const FormatException();
    await put({...row, 'withdrawn': true, 'state': '撤回'});
  }
}

final class RolloutPages {
  const RolloutPages(this.firstTimestamp, this.damage, this.read);
  final String? firstTimestamp;
  final List<String> damage;
  final Future<List<Json>> Function(String? turnId) read;
}

final class _RolloutDirectory {
  _RolloutDirectory(this.file, this.stat);
  final File file;
  final FileStat stat;
  final ranges = <String?, List<({int offset, int length, Digest digest})>>{};
  final broken = <int>[];
  String? first;
  int get count => broken.length + _valid;
  int _valid = 0;

  bool matches(FileStat current) =>
      stat.size == current.size && stat.modified == current.modified;

  void locate(Json line, int offset, List<int> bytes, int number) {
    final meta = line['luma'] as Json;
    final type = line['payload']['type'];
    if (meta['history'] == true &&
        !const {
          'message',
          'task_started',
          'task_complete',
          'turn_aborted',
          'error',
        }.contains(type)) {
      return;
    }
    final id = meta['turnId'];
    final at = line['timestamp'];
    if ((id != null && id is! String) ||
        at is! String ||
        at.length < 19 ||
        DateTime.tryParse(at) == null) {
      broken.add(number);
      return;
    }
    first ??= at;
    (ranges[id as String?] ??= []).add((
      offset: offset,
      length: bytes.length,
      digest: sha256.convert(bytes),
    ));
    _valid++;
  }
}
