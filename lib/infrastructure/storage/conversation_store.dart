import 'dart:convert';
import 'dart:io';

import '../../data.dart';
import '../../file_vault.dart';

/// V2 files are independent of the legacy history file. In-memory Vault
/// implementations keep using a single list for injected test fixtures.
class ConversationStore {
  ConversationStore(this.vault);

  final Vault vault;
  static const _index = 'conversation-index';
  static final _id = RegExp(r'^[0-9a-f]{32}$');
  final _known = <String>{}, _damaged = <String>{};
  int get damagedCount => _damaged.length;
  bool indexRecovered = false;

  Future<void> _tail = Future.value();
  int _pending = 0;
  Set<String>? _retainedThroughoutQueue;

  Future<T> _queue<T>(Future<T> Function() run) {
    _pending++;
    final result = _tail.then((_) => run()).whenComplete(() {
      if (--_pending == 0) _retainedThroughoutQueue = null;
    });
    // The caller receives the error, while later saves can still proceed.
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<String>?> _readIndex(FileVault disk) async {
    try {
      return await disk.readConversationIndex();
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Thread? _parse(Object? data, {String? id}) {
    try {
      if (data is! Json || (id != null && data['id'] != id)) return null;
      final thread = Thread.from(data);
      if (thread.temporary) return null;
      thread.recoverInterrupted();
      return thread;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  Future<List<Thread>> load() => _queue(() async {
    final disk = vault;
    _damaged.clear();
    _known.clear();
    indexRecovered = false;
    final loaded = <Thread>[];
    if (disk is! FileVault) {
      final data = (await vault.read('history')) as List? ?? const [];
      for (final (index, entry) in data.indexed) {
        final thread = _parse(entry);
        if (thread == null) {
          _damaged.add(index.toString());
        } else {
          loaded.add(thread);
        }
      }
      return loaded;
    }
    final index = await _readIndex(disk);
    final ids = index ?? await disk.conversationIds();
    indexRecovered = index == null && ids.isNotEmpty;
    for (final id in ids) {
      try {
        final thread = _parse(await disk.read('conversation-$id'), id: id);
        if (thread == null) {
          _damaged.add(id);
        } else {
          loaded.add(thread);
          _known.add(id);
        }
      } on FormatException {
        _damaged.add(id);
      } on FileSystemException {
        _damaged.add(id);
      }
    }
    if (indexRecovered) loaded.sort((a, b) => b.time.compareTo(a.time));
    return loaded;
  });

  /// Pass [changed] when only one conversation was edited. The supplied
  /// ordered list remains authoritative for membership and deletions.
  Future<void> save(List<Thread> threads, {Thread? changed}) async {
    final disk = vault;
    final keep = threads.where((t) => !t.temporary).toList();
    final ids = keep.map((t) => t.id).toSet();
    if (ids.length != keep.length || !ids.every(_id.hasMatch)) {
      throw const FormatException();
    }
    // Earlier queued writes may delete a thread about to be restored.
    // Capture its contents before the caller can edit it again.
    final saveAll = disk is! FileVault || changed == null;
    final snapshots = {
      for (final t in keep)
        if (saveAll ||
            changed.id == t.id ||
            !_known.contains(t.id) ||
            _retainedThroughoutQueue?.contains(t.id) == false)
          t.id: jsonEncode(t),
    };
    if (disk is! FileVault) {
      return _queue(
        () => vault.save('history', snapshots.values.map(jsonDecode).toList()),
      );
    }
    // A removal may already be queued before the initial write of an ID
    // finishes. Only IDs present in every queued save are safe to skip.
    _retainedThroughoutQueue =
        _retainedThroughoutQueue?.intersection(ids) ?? ids;
    final entries = [
      for (final t in keep)
        {
          'id': t.id,
          'title': t.title,
          'time': t.time.toIso8601String(),
          'pinned': t.pinned,
          'archived': t.archived,
        },
    ];
    return _queue(() async {
      if (_damaged.any(ids.contains)) throw const FormatException();
      for (final snapshot in snapshots.entries) {
        await disk.saveEncoded('conversation-${snapshot.key}', snapshot.value);
        // The index or another file can fail after this file was replaced.
        // Track actual files so the next save can delete or restore them.
        _known.add(snapshot.key);
      }
      // A repaired file should be discoverable on the next load. Never
      // overwrite or remove an unreadable conversation on an ordinary save.
      await disk.save(_index, {
        'version': 2,
        'threads': [
          ...entries,
          for (final id in _damaged) {'id': id},
        ],
      });
      for (final id in _known.difference(ids)) {
        await disk.deleteConversation(id);
        _known.remove(id);
      }
    });
  }
}
