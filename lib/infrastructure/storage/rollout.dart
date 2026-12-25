import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../../data.dart';

const _fields = {
  'in': 'input_tokens',
  'out': 'output_tokens',
  'cache': 'cached_input_tokens',
  'write': 'cache_write_input_tokens',
  'reasoningTokens': 'reasoning_output_tokens',
  'total': 'total_tokens',
};
String rolloutId(String session) {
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

class RolloutLog {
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
  Future<File?> _known(String session) async {
    final f = _paths[session];
    if (f == null) return null;
    var parent = f.parent;
    for (var i = 0; i < 5; i++) {
      await _check(parent, FileSystemEntityType.directory);
      parent = parent.parent;
    }
    await _check(f, FileSystemEntityType.file);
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

  Stream<File> _files([String? session]) async* {
    final dir = Directory('${root.path}/sessions');
    await _check(root, FileSystemEntityType.directory);
    await _check(dir, FileSystemEntityType.directory);
    if (!await dir.exists()) return;
    final id = session == null ? null : rolloutId(session);
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is! File) continue;
      final parts = f.uri.pathSegments
          .skip(dir.uri.pathSegments.length - 1)
          .toList();
      if (parts.length != 4 ||
          !RegExp(r'^\d{4}/\d\d/\d\d$').hasMatch(parts.take(3).join('/'))) {
        continue;
      }
      final m = _name.firstMatch(f.uri.pathSegments.last);
      if (m != null && (id == null || m.group(1) == id)) yield f;
    }
  }

  Future<File> _file(String session, String at) async {
    final existing =
        await _known(session) ??
        (await _files(session).take(1).toList()).firstOrNull;
    if (existing != null) return _paths[session] = existing;
    final date = at.substring(0, 10);
    var dir = root;
    for (final part in ['sessions', ...date.split('-')]) {
      dir = Directory('${dir.path}/$part');
      await _check(dir, FileSystemEntityType.directory);
      await dir.create(recursive: true);
    }
    final stamp = at.substring(0, 19).replaceAll(':', '-');
    final file = File('${dir.path}/rollout-$stamp-${rolloutId(session)}.jsonl');
    await _check(file, FileSystemEntityType.file);
    return _paths[session] = file;
  }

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

  Stream<Json> _read(File f) async* {
    await for (final raw in _lines(f)) {
      if (raw.isEmpty) continue;
      try {
        final line = jsonDecode(utf8.decode(raw));
        if (line is! Json ||
            line['payload'] is! Json ||
            line['luma'] is! Json) {
          throw const FormatException();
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
        yield line;
      } on FormatException {
        damaged++;
      }
    }
  }

  Future<List<Json>> read(String session) => _serial(() async {
    damaged = 0;
    final lines = <Json>[];
    await for (final file in _files(session)) {
      lines.addAll(await _read(file).toList());
    }
    return lines;
  });
  Future<void> clear([String? session]) => _serial(() async {
    if (session == null) generation++;
    for (final f in await _files(session).toList()) {
      await f.delete();
    }
    _paths.clear();
    _usage.clear();
    damaged = 0;
  });
  Future<void> _append(String session, List<Json> lines) async {
    if (lines.isEmpty) return;
    final at = lines.first['timestamp'] as String;
    final f = await _file(session, at);
    if (!await f.exists() || await f.length() == 0) {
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
          {'sessionId': session},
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
    await f.writeAsString(
      '$separator${lines.map(jsonEncode).join('\n')}\n',
      mode: FileMode.append,
      flush: true,
    );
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
          for (final k in ['id', 'turnId', 'sessionId', 'provider'])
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
        await for (final line in _read(f)) {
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
