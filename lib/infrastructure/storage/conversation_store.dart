import 'dart:io';

import '../../data.dart';
import 'rollout.dart';

/// Orders membership changes and captures edits before asynchronous I/O.
/// All backends use the same event writer and replay code.
class ConversationStore {
  ConversationStore(Vault vault) : _sessions = vault.sessions;

  final SessionRepository _sessions;
  final _known = <String, HistoryReplay>{};
  final _damaged = <String>{};
  int get damagedCount => _damaged.length;
  bool indexRecovered = false;
  bool tornTail = false;

  Future<void> _tail = Future.value();
  int _pending = 0;
  Set<String>? _retainedThroughoutQueue;
  Future<T> _queue<T>(Future<T> Function() run) {
    _pending++;
    final result = _tail.then((_) => run()).whenComplete(() {
      if (--_pending == 0) _retainedThroughoutQueue = null;
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  List<Json> _index(Iterable<Thread> threads) => [
    for (final t in threads)
      {
        'id': rolloutId(t.id),
        'thread_name': t.customTitle,
        'updated_at': t.time.toUtc().toIso8601String(),
      },
  ];

  Future<List<Thread>> load() => _queue(() async {
    _damaged.clear();
    _known.clear();
    indexRecovered = false;
    tornTail = false;
    Map<String, Json>? index;
    try {
      index = await _sessions.index();
    } on FileSystemException {
      indexRecovered = true;
    }
    final order = index?.keys.toList();
    _known.addAll(await _sessions.histories(_damaged, index));
    final loaded = <Thread>[];
    for (final id in _known.keys.toList()) {
      try {
        final replay = _known[id]!;
        final t = replay.resume();
        if (t == null || t.temporary || t.id != id) {
          throw const FormatException();
        }
        if (replay.listing == null && t.turns.isNotEmpty) {
          replay.listing = _listing(t);
        }
        loaded.add(t);
        tornTail = tornTail || replay.damaged;
      } on Object catch (error) {
        if (error is! FormatException &&
            error is! TypeError &&
            error is! ArgumentError &&
            error is! StateError) {
          rethrow;
        }
        _known.remove(id);
        _damaged.add(id);
      }
    }
    if (order != null &&
        order.length == loaded.length &&
        order.every(_known.containsKey)) {
      final positions = {for (final (i, id) in order.indexed) id: i};
      loaded.sort((a, b) => positions[a.id]!.compareTo(positions[b.id]!));
    } else if (loaded.isNotEmpty || order != null) {
      indexRecovered = true;
      loaded.sort((a, b) => b.time.compareTo(a.time));
    }
    if (indexRecovered || _known.values.any((r) => r.rebuildIndex)) {
      try {
        await _sessions.writeIndex(_index(loaded));
      } on FileSystemException {
        // The journal remains usable even when its disposable index is locked.
      }
    }
    return loaded;
  });

  Json _listing(Thread thread) {
    final turns = thread.turns;
    String clip(String text) =>
        text.length > 160 ? text.substring(0, 160) : text;
    final initial = thread.initialListing;
    final references = <String, List<dynamic>>{};
    if (turns is TurnPages && initial != null) {
      final old = initial['references'] as Json;
      for (final id in turns.ids) {
        if (!turns.loaded.containsKey(id) && old[id] is List) {
          references[id] = old[id];
        }
      }
    }
    for (final t in turns is TurnPages ? turns.loaded.values : turns) {
      final files = [
        for (final a in t.attachments) a['id'],
        for (final v in t.versions)
          for (final image in v.images) image['id'],
      ];
      if (files.isNotEmpty) references[t.id] = files;
    }
    final first =
        turns is TurnPages && !turns.loaded.containsKey(turns.ids.first)
        ? initial!['first'] as String
        : clip(turns.first.question.trim().replaceAll(RegExp(r'\s+'), ' '));
    final last = turns is TurnPages ? turns.loaded[turns.ids.last] : turns.last;
    final status = last?.versions[last.lastRequestIndex].status;
    return {
      'first': first.isEmpty ? '新对话' : first,
      'preview': last == null
          ? initial!['preview']
          : clip(
              last.answer.isNotEmpty
                  ? last.answer
                  : last.error.isNotEmpty
                  ? last.error
                  : last.question,
            ),
      'model': last?.model ?? initial!['model'],
      'status': status == null
          ? initial!['status']
          : status == AnswerStatus.streaming
          ? 'interrupted'
          : status.name,
      'references': references,
      'files': references.values.expand((v) => v).toList(),
    };
  }

  // Freeze only mutable containers. Long immutable messages can be shared
  // with the queued operation without encoding every previous turn again.
  Object? _freeze(Object? value) => switch (value) {
    Map map => <String, dynamic>{
      for (final e in map.entries) e.key as String: _freeze(e.value),
    },
    List list => [for (final item in list) _freeze(item)],
    _ => value,
  };

  Json _capture(Thread thread, bool full) {
    final turns = thread.turns;
    final paged = turns is TurnPages && !full;
    final selected = paged ? turns.loaded.values : turns;
    final listing = thread.listing;
    final snapshot = <String, dynamic>{
      ...thread.metadata(),
      'turns': [for (final t in selected) t.toJson()],
      if (paged) 'order': turns.ids,
    };
    if (listing != null) {
      snapshot['listing'] = listing;
    } else if (turns.isNotEmpty) {
      snapshot['listing'] = _listing(thread);
    }
    return _freeze(snapshot) as Json;
  }

  Future<void> save(List<Thread> threads, {Thread? changed}) async {
    final keep = threads.where((t) => !t.temporary).toList();
    final ids = keep.map((t) => t.id).toSet();
    if (ids.length != keep.length ||
        ids.any((id) => !RegExp(r'^[a-f0-9]{32}$').hasMatch(id))) {
      throw const FormatException();
    }
    final entries = _index(keep);
    final snapshots = {
      for (final t in keep)
        if (changed == null ||
            changed.id == t.id ||
            !_known.containsKey(t.id) ||
            _retainedThroughoutQueue?.contains(t.id) == false)
          t.id: _capture(
            t,
            !_known.containsKey(t.id) ||
                _retainedThroughoutQueue?.contains(t.id) == false,
          ),
    };
    _retainedThroughoutQueue =
        _retainedThroughoutQueue?.intersection(ids) ?? ids;
    return _queue(() async {
      if (_damaged.any(ids.contains)) throw const FormatException();
      for (final entry in snapshots.entries) {
        final id = entry.key;
        final data = entry.value;
        final replay = _known[id] ?? HistoryReplay();
        final batch = replay.changes(data);
        if (replay.session == null) {
          final at = batch.first['timestamp'] as String;
          batch.insert(
            0,
            event(
              'session_meta',
              {
                'id': rolloutId(id),
                'timestamp': at,
                'originator': 'luma',
                if (data['forkedFrom'] case final String parent)
                  'forked_from_id': rolloutId(parent),
                'model_provider': batch.first['luma']['provider'] ?? 'custom',
              },
              at,
              {'sessionId': id, 'format': 'rollout'},
            ),
          );
        }
        await _sessions.commit(id, batch, data['archived'], replay);
        batch.forEach(replay.accept);
        replay.listing = data['listing'];
        _known[id] = replay;
      }
      await _sessions.writeIndex(entries);
      for (final id in _known.keys.toSet().difference(ids)) {
        await _sessions.deleteThread(id);
        _known.remove(id);
      }
    });
  }
}
