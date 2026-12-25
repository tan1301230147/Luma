part of 'rollout.dart';

/// Only messages carry text. The extension on the last event commits the
/// batch and records client state which the protocol does not represent.
final class HistoryReplay {
  Json? state;
  final _turns = <String, Json>{};
  final _messages = <String, String>{};
  final _compactions = <String, String>{};
  final _pending = <Json>[];
  bool damaged = false, rebuildIndex = false;
  String? session;
  File? file;
  Json? stamp, listing;
  final _ranges = <String, List<List<int>>>{};
  List<int>? _tail;
  final _unread = <String>{};

  void locate(Json line, int offset, int size) {
    final m = line['luma'] as Json;
    if (m['history'] != true) return;
    final span = [offset, size];
    if (m.containsKey('state')) _tail = span;
    if (m['turnId'] case final String id) {
      (_ranges[id] ??= []).add(span);
    }
  }

  Json? cache() {
    if (damaged || stamp == null || _tail == null) return null;
    final data = <String, dynamic>{
      ...stamp!,
      'tail': _tail,
      'ranges': _ranges,
      'listing': listing,
    };
    return {
      ...data,
      'checksum': sha256.convert(utf8.encode(jsonEncode(data))).toString(),
    };
  }

  // A cache contains offsets, never an independent message history. Validate
  // the file stamp and the actual commit before trusting its page directory.
  Future<bool> restoreIndex(File f, String id, Json entry) async {
    final data = {...entry};
    final checksum = data.remove('checksum');
    if (checksum != sha256.convert(utf8.encode(jsonEncode(data))).toString()) {
      return false;
    }
    final stat = await f.stat();
    if (data['size'] != stat.size ||
        data['modified'] != stat.modified.microsecondsSinceEpoch) {
      return false;
    }
    final span = (data['tail'] as List).cast<int>();
    if (span.length != 2 ||
        span[0] < 0 ||
        span[1] <= 0 ||
        span[0] + span[1] > stat.size) {
      return false;
    }
    final stream = f.openRead(span[0], span[0] + span[1]);
    final line = jsonDecode(await stream.transform(utf8.decoder).join());
    if (line is! Json) return false;
    final m = line['luma'];
    if (m is! Json ||
        m['sessionId'] != id ||
        m['history'] != true ||
        m['state'] is! Json ||
        m['state']['id'] != id ||
        m['state']['temporary'] != false) {
      return false;
    }
    final ranges = data['ranges'] as Json;
    for (final tid in (m['state']['order'] as List).cast<String>()) {
      final spans = (ranges[tid] as List)
          .map((e) => (e as List).cast<int>())
          .toList();
      if (spans.isEmpty ||
          spans.any(
            (pair) =>
                pair.length != 2 ||
                pair[0] < 0 ||
                pair[1] <= 0 ||
                pair[0] + pair[1] > stat.size,
          )) {
        return false;
      }
      _ranges[tid] = spans;
      _unread.add(tid);
    }
    listing = data['listing'] as Json?;
    if (_unread.isNotEmpty &&
        (listing == null ||
            listing!['references'] is! Json ||
            listing!['files'] is! List ||
            listing!['preview'] is! String ||
            listing!['first'] is! String ||
            listing!['model'] is! String ||
            !AnswerStatus.values.any((s) => s.name == listing!['status']))) {
      return false;
    }
    file = f;
    stamp = {
      'size': stat.size,
      'modified': stat.modified.microsecondsSinceEpoch,
    };
    session = id;
    _tail = span;
    state = m['state'] as Json;

    return true;
  }

  void loadTurn(String id) {
    if (!_unread.contains(id)) return;
    final source = file!;
    var dir = source.parent;
    final depth =
        source.parent.uri.pathSegments.where((s) => s.isNotEmpty).last ==
            'archived_sessions'
        ? 2
        : 5;
    for (var level = 0; level < depth; level++) {
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException('会话目录不可用');
      }
      dir = dir.parent;
    }
    if (FileSystemEntity.typeSync(source.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('会话文件不可用');
    }
    final handle = source.openSync();
    try {
      for (final span in _ranges[id]!) {
        handle.setPositionSync(span[0]);
        final line = jsonDecode(utf8.decode(handle.readSync(span[1]))) as Json;
        final m = line['luma'];
        if (m['sessionId'] != session ||
            m['turnId'] != id ||
            m['history'] != true) {
          throw const FormatException();
        }
        _apply(line);
      }
      _unread.remove(id);
    } finally {
      handle.closeSync();
    }
  }

  void detach() {
    for (final id in _unread.toList()) {
      loadTurn(id);
    }
    stamp = null;
  }

  static final _id = RegExp(r'^[a-f0-9]{32}$');

  String _key(Json m) => m['attemptId'] as String? ?? m['turnId'] as String;

  void accept(Json e) {
    final m = e['luma'] as Json;
    if (e['type'] == 'session_meta') {
      final id = m['sessionId'];
      if (id is String &&
          _id.hasMatch(id) &&
          e['payload']['id'] == rolloutId(id)) {
        session = id;
      }
      return;
    }
    if (m['history'] != true) return;
    if (m['sessionId'] != session || session == null) {
      throw const FormatException();
    }
    if (m['part'] == 0 && _pending.isNotEmpty) {
      damaged = true;
      _pending.clear();
    }
    if (m['part'] != _pending.length) {
      damaged = true;
      _pending.clear();
      return;
    }
    _pending.add(e);
    if (!m.containsKey('state')) return;
    final next = m['state'] as Json;
    if (next['id'] != session || next['temporary'] != false) {
      throw const FormatException();
    }
    for (final line in _pending) {
      _apply(line);
    }
    _pending.clear();
    state = next;
  }

  void _apply(Json line) {
    final meta = line['luma'] as Json;
    final p = line['payload'] as Json;
    if (line['type'] == 'response_item' && p['type'] == 'message') {
      final role = meta.containsKey('attemptId') ? 'assistant' : 'user';
      final parts = p['content'];
      if (p['role'] != role ||
          parts is! List ||
          parts.length != 1 ||
          parts.first is! Json) {
        throw const FormatException();
      }
      _messages[_key(meta)] = p['content'][0]['text'] as String;
    } else if (line['type'] == 'compacted') {
      _compactions[_key(meta)] = p['message'] as String;
    } else if (p['type'] == 'agent_message_delta') {
      final key = _key(meta);
      final text = _messages[key] ?? '';
      if (text.length != meta['offset']) throw const FormatException();
      _messages[key] = text + (p['delta'] as String);
    }
    if (meta['turn'] case final Json turn) {
      if (turn['id'] != meta['turnId']) throw const FormatException();
      _turns[turn['id'] as String] = turn;
    }
  }

  Turn _turn(String id) {
    loadTurn(id);
    final turn = _turns[id];
    if (turn == null || !_messages.containsKey(id)) {
      throw const FormatException();
    }
    return Turn.from({
      ...turn,
      'question': _messages[id],
      'versions': [
        for (final v in (turn['versions'] as List).cast<Json>())
          {
            ...v,
            'answer': _messages[v['id']] ?? '',
            'compacted': ?_compactions[v['id']],
          },
      ],
    })..recoverInterrupted();
  }

  Thread? resume() {
    if (_pending.isNotEmpty) damaged = true;
    final data = state;
    if (data == null) return null;
    final order = (data['order'] as List).cast<String>();
    if (order.toSet().length != order.length || !order.every(_id.hasMatch)) {
      throw const FormatException();
    }
    final thread = Thread.fromMetadata(data);
    if (_unread.isNotEmpty) {
      thread.deferTurns(TurnPages(order, _turn), listing!);
    } else {
      thread.turns.addAll(order.map(_turn));
    }
    return thread;
  }

  /// Generate an append-only batch. A changed draft or reading anchor never
  /// causes previous answers or tool results to be written again.
  List<Json> changes(Json snapshot) {
    final id = snapshot['id'] as String;
    final turns = (snapshot['turns'] as List).cast<Json>();
    final next = {...snapshot}
      ..remove('turns')
      ..remove('listing');
    next['order'] ??= [for (final t in turns) t['id']];
    final at = DateTime.now().toUtc().toIso8601String();
    final lines = <Json>[];
    void add(String type, Json payload, Json meta, {String? time}) {
      lines.add(
        event(type, payload, time ?? at, {
          'sessionId': id,
          'history': true,
          'part': lines.length,
          ...meta,
        }),
      );
    }

    if (state == null) {
      final created = turns.isEmpty
          ? snapshot['time']
          : turns.first['versions'][0]['time'];
      add(
        'event_msg',
        {
          'type': 'thread_name_updated',
          'thread_id': rolloutId(id),
          'thread_name': snapshot['title'],
        },
        {
          'provider': turns.isEmpty
              ? 'custom'
              : turns.first['versions'][0]['provider'],
        },
        time: created,
      );
    }
    final oldOrder = state?['order'] as List? ?? const [];
    final order = next['order'] as List;
    final boundary = order.length < oldOrder.length ? order.length : -1;
    if (boundary >= 0) next['beforeTurnId'] = oldOrder[boundary];
    if (next['beforeTurnId'] == null && state?['beforeTurnId'] != null) {
      next['beforeTurnId'] = state!['beforeTurnId'];
    }
    for (final raw in turns) {
      final turn = {...raw};
      final tid = turn['id'] as String;
      loadTurn(tid);
      final question = turn.remove('question') as String;
      final versions = [
        for (final v in (turn['versions'] as List).cast<Json>()) {...v},
      ];
      turn['versions'] = versions;
      final meta = {'turnId': tid};
      final firstAt = versions.first['time'] as String;
      void message(String text, String role, Json link, String when) {
        add(
          'response_item',
          {
            'type': 'message',
            'role': role,
            'content': [
              {
                'type': role == 'user' ? 'input_text' : 'output_text',
                'text': text,
              },
            ],
          },
          link,
          time: when,
        );
      }

      var writeQuestion = _messages[tid] != question;
      final original = (_turns[tid]?['versions'] as List?) ?? const [];
      final previousById = {for (final v in original) v['id']: v};
      for (final v in versions) {
        final aid = v['id'] as String;
        final link = {...meta, 'attemptId': aid};
        final prior = previousById[aid]?['status'];
        final starting =
            prior == null || prior != 'streaming' && v['status'] == 'streaming';
        if (starting) {
          add(
            'event_msg',
            {'type': 'task_started', 'turn_id': tid},
            link,
            time: prior == null ? v['time'] : at,
          );
        }
        if (writeQuestion) {
          message(question, 'user', meta, firstAt);
          writeQuestion = false;
        }
        final text = v.remove('answer') as String;
        final previous = _messages[aid] ?? '';
        final summary = v.remove('compacted');
        if (summary != null && summary != _compactions[aid]) {
          add('compacted', {'message': summary}, {...meta, 'attemptId': aid});
        }
        if (text != previous) {
          if (v['status'] == 'streaming' && text.startsWith(previous)) {
            add(
              'event_msg',
              {
                'type': 'agent_message_delta',
                'delta': text.substring(previous.length),
              },
              {...link, 'offset': previous.length},
            );
          } else {
            message(text, 'assistant', link, v['finishedAt'] ?? v['time']);
          }
        } else if (text.isNotEmpty &&
            v['status'] != 'streaming' &&
            prior == 'streaming') {
          message(text, 'assistant', link, v['finishedAt'] ?? v['time']);
        }
        if ((prior == null || prior == 'streaming') &&
            v['status'] != 'streaming') {
          final failed = v['status'] == 'failed';
          final aborted =
              v['status'] == 'stopped' || v['status'] == 'interrupted';
          add(
            'event_msg',
            {
              'type': failed
                  ? 'error'
                  : aborted
                  ? 'turn_aborted'
                  : 'task_complete',
              'turn_id': tid,
              if (aborted) 'reason': 'interrupted',
              if (failed) 'message': '请求未完成',
            },
            link,
            time: v['finishedAt'],
          );
        }
      }
      if (jsonEncode(_turns[tid]) != jsonEncode(turn)) {
        final active =
            versions[turn['lastRequestIndex'] ?? versions.length - 1];
        add(
          'turn_context',
          {'turn_id': tid, 'model': active['model']},
          {...meta, 'turn': turn},
        );
      }
    }
    if (lines.isEmpty) {
      if (jsonEncode(next) == jsonEncode(state)) return [];
      add('event_msg', {
        'type': 'thread_name_updated',
        'thread_id': rolloutId(id),
        'thread_name': snapshot['title'],
      }, {});
    }
    final last = lines.last['luma'] as Json;
    last['state'] = next;

    return lines;
  }
}
