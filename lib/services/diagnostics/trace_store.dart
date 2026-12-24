import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import '../../data.dart';
import '../../file_vault.dart';
import '../../infrastructure/storage/native_storage.dart';
import '../../meter.dart';
import 'provider_response.dart';

part 'trace_capture.dart';
part 'trace_privacy.dart';
part 'trace_export.dart';

/// All operations on a directory, including deletion, share this queue.
/// Captures can outlive their chat. Clearing revokes every existing writer.
final class TraceStore {
  static final _instances = Expando<TraceStore>();
  static TraceStore? from(Vault vault) =>
      vault is FileVault ? _instances[vault] ??= TraceStore(vault) : null;

  TraceStore(FileVault source, {DateTime Function()? now})
    : _disk = FileVault(Directory('${source.root.path}/diagnostics')),
      _now = now ?? DateTime.now;

  final FileVault _disk;
  final DateTime Function() _now;
  final _generation = <String, int>{};
  final _failed = <String>{};
  static const retention = Duration(days: 7);
  Future<void> _tail = Future.value();
  bool failed(String session) => _failed.contains(session);

  TraceRun? forThread(Thread thread) => thread.temporary || !thread.debugLogging
      ? null
      : TraceRun._(this, thread, _generation[thread.id] ?? 0);

  /// Let callers releasing a profile wait for already queued file writes.
  Future<void> flush() => _tail;

  Future<T> _queue<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<String>> _list({String? clear}) async {
    final names =
        (jsonDecode((await storage(_disk.root, StorageOp.traces))!) as List)
            .cast<String>();
    final kept = <String>[];
    final cutoff = _now().subtract(retention).millisecondsSinceEpoch;
    for (final key in names) {
      final parts = key.split('-');
      if (parts.first == clear || int.parse(parts[1]) <= cutoff) {
        await storage(_disk.root, StorageOp.deleteTrace, key);
      } else if (!key.endsWith('.tmp')) {
        kept.add(key);
      }
    }
    return kept..sort();
  }

  Future<void> prune() => _queue(() async {
    await _list();
  });
  Future<void> clear(String session) {
    _generation[session] = (_generation[session] ?? 0) + 1;
    return _queue(() async {
      await _list(clear: session);
      _failed.remove(session);
    });
  }

  Future<List<Json>> read(String session) => _queue(() async {
    final traces = <Json>[];
    for (final key in await _list()) {
      if (!key.startsWith('$session-')) continue;
      try {
        final raw = await _disk.read('trace-$key');
        if (raw is! Json ||
            raw['sessionId'] != session ||
            raw['id'] != key.split('-').last) {
          throw const FormatException();
        }
        traces.add(raw);
      } catch (_) {
        _failed.add(session);
      }
    }
    return traces;
  });

  Future<TracePreview> preview(
    Thread thread,
    Iterable<RecordRow> rows, {
    String? turnId,
    String? requestId,
    Iterable<String> secrets = const [],
  }) async {
    if (thread.temporary) throw StateError('临时对话不保留调试记录');
    final traces = await read(thread.id);
    final bills = [
      for (final row in rows)
        if (row.sessionId == thread.id) row.data,
    ];
    final input = thread.toJson();
    final failedWrite = failed(thread.id);
    final keys = secrets.where((s) => s.isNotEmpty).toList();
    return Isolate.run(
      () =>
          _prepare(input, bills, traces, turnId, requestId, failedWrite, keys),
    );
  }
}

final class TraceRun {
  _Prefix? _previous;
  TraceRun._(this._store, this._thread, this._generation);
  final TraceStore _store;
  final Thread _thread;
  String get _session => _thread.id;
  final int _generation;
  bool get _active => (_store._generation[_session] ?? 0) == _generation;

  RequestTrace? begin(Meter meter, int step) {
    if (!_thread.debugLogging ||
        _thread.temporary ||
        !_active ||
        meter.sessionId != _session ||
        meter.test) {
      return null;
    }
    final at = _store._now();
    final trace = RequestTrace._(this, meter, step, at);
    RequestTrace._current[meter] = trace;
    trace._write(null);
    return trace;
  }
}
