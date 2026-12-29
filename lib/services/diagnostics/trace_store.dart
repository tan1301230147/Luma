import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import '../../data.dart';
import '../../file_vault.dart';
import '../../infrastructure/storage/rollout.dart';
import '../../meter.dart';
import '../agent/reasoning_summary.dart';
import 'provider_response.dart';

part 'trace_capture.dart';
part 'trace_privacy.dart';
part 'trace_export.dart';
part 'trace_pages.dart';
part 'trace_archive.dart';

/// All operations on a directory, including deletion, share this queue.
/// Captures can outlive their chat. Clearing revokes every existing writer.
final class TraceStore {
  static final _instances = Expando<TraceStore>();
  static TraceStore? from(Vault vault) =>
      vault is FileVault ? _instances[vault] ??= TraceStore(vault) : null;

  TraceStore(FileVault source, {DateTime Function()? now})
    : _disk = source,
      _now = now ?? DateTime.now;

  final FileVault _disk;
  final DateTime Function() _now;
  final _generation = <String, int>{};
  final _failed = <String>{};
  Future<void> _tail = Future.value();
  bool failed(String session) => _failed.contains(session);

  TraceRun? forThread(Thread thread) => thread.temporary
      ? null
      : TraceRun._(
          this,
          thread,
          _generation[thread.id] ?? 0,
          _disk.log.generation,
        );

  /// Let callers releasing a profile wait for already queued file writes.
  Future<void> flush() => _tail;

  Future<T> _queue<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> clear(String session) {
    _generation[session] = (_generation[session] ?? 0) + 1;
    return _queue(() async {
      await _disk.log.clear(session);
      _failed.remove(session);
    });
  }

  Future<List<Json>> read(String session) => _queue(
    () async => _requests(_diagnostics(await _disk.log.read(session))),
  );

  Future<TracePages> openPages(
    Thread thread,
    Iterable<RecordRow> rows, {
    Iterable<String> secrets = const [],
  }) async {
    if (thread.temporary) throw StateError('临时对话不保留日志');
    final index = await _queue(() => _disk.log.pages(thread.id));
    return TracePages._(thread, index, rows, secrets, failed(thread.id));
  }

  Future<TracePreview> preview(
    Thread thread,
    Iterable<RecordRow> rows, {
    String? requestId,
    Iterable<String> secrets = const [],
  }) async {
    if (thread.temporary) throw StateError('临时对话不保留日志');
    final events = _diagnostics(await _queue(() => _disk.log.read(thread.id)));
    final corrupt = _disk.log.damaged > 0;
    final ids = thread.turns is TurnPages
        ? (thread.turns as TurnPages).ids.toSet()
        : thread.turns.map((t) => t.id).toSet();
    final selected = events.where((e) {
      final m = e['luma'];
      if (requestId == null &&
          m['turnId'] != null &&
          !ids.contains(m['turnId'])) {
        return false;
      }
      return e['type'] == 'session_meta' ||
          requestId == null ||
          m['id'] == requestId;
    }).toList();
    final bills = rows
        .where(
          (r) =>
              r.sessionId == thread.id &&
              (requestId == null || r.id == requestId),
        )
        .map((r) => r.id)
        .toSet();
    if (requestId != null &&
        !bills.contains(requestId) &&
        selected.length <= 1) {
      throw StateError('找不到该请求');
    }
    return _prepare(
      thread,
      selected,
      bills,
      failed(thread.id) || corrupt,
      secrets,
      requestId,
    );
  }
}

final class TraceRun {
  _Prefix? _previous;
  RequestTrace? _last;
  void endTurn({bool stopped = false, bool failed = false}) {
    final last = _last;
    if (last == null || !_active) return;
    _last = null;
    if (_store._disk.log.manages(_session)) return;
    final meta = last._identity;
    unawaited(
      _store
          ._queue(() async {
            if (!_active) return;
            await _store._disk.log.append(_session, [
              event(
                'event_msg',
                {
                  'type': stopped
                      ? 'turn_aborted'
                      : failed
                      ? 'error'
                      : 'task_complete',
                  if (stopped) 'reason': 'interrupted',
                  if (failed) 'message': '请求未完成',
                  'turn_id': meta['turnId'],
                },
                _store._now().toUtc().toIso8601String(),
                meta,
              ),
            ], existing: true);
          })
          .catchError((Object _) {
            if (_active) _store._failed.add(_session);
          }),
    );
  }

  TraceRun._(this._store, this._thread, this._generation, this._epoch);
  final int _epoch;
  final TraceStore _store;
  final Thread _thread;
  String get _session => _thread.id;
  final int _generation;
  bool get _active =>
      _epoch == _store._disk.log.generation &&
      (_store._generation[_session] ?? 0) == _generation;

  // Ask has no chat messages or turn lifecycle. Only the validated result
  // belongs in diagnostics, never the source excerpt or raw wire response.
  void recordAsk(Meter meter, RecordRow row, {String? result, String? reason}) {
    if (!_active ||
        _thread.temporary ||
        meter.sessionId != _session ||
        meter.askPurpose == null) {
      return;
    }
    final scrub = _Scrubber([meter.g.key]);
    final model = scrub.text(meter.g.model);
    final at = _store._now().toUtc().toIso8601String();
    final detail = event(
      'turn_context',
      {
        'model': model,
        'turn_id': meter.turnId,
        if (meter.g.effort.isNotEmpty) 'effort': meter.g.effort,
      },
      at,
      {
        'version': 1,
        'step': 0,
        'model': model,
        'id': meter.id,
        'sessionId': _session,
        'turnId': meter.turnId,
        'mode': 'ask',
        'purpose': meter.askPurpose!.wire,
        'started': meter.started.toUtc().toIso8601String(),
        'ended': at,
        'state': row.state,
        'status': ?meter.status,
        'reason': ?reason,
        'incomplete': false,
        'maxOutputTokens': meter.g.outputBudget,
        if (result != null) 'result': scrub.text(result),
      },
    );
    unawaited(
      _store
          ._queue(() async {
            if (_active) {
              await _store._disk.log.append(_session, [detail], existing: true);
            }
          })
          .catchError((Object _) {
            if (_active) _store._failed.add(_session);
          }),
    );
  }

  RequestTrace? begin(Meter meter, int step) {
    if (_thread.temporary ||
        !_active ||
        meter.sessionId != _session ||
        meter.test) {
      return null;
    }
    final at = _store._now();
    final trace = RequestTrace._(this, meter, step, at);
    RequestTrace._current[meter] = trace;
    trace._first = _last == null;
    _last = trace;
    trace._write(null);
    return trace;
  }
}
