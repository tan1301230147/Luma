import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../../native_core.dart';

// Discriminants form part of luma_storage_v1. Names are logical keys or IDs,
// never file paths. Only write and migrateProfiles take a body.
enum StorageOp {
  read,
  write,
  conversations,
  deleteConversation,
  rows,
  clearRows,
  deletePendingRow,
  readIndex,
  migrateProfiles,
  traces,
  deleteTrace,
}

final class _Result extends Struct {
  external Pointer<Uint8> bytes;
  @UintPtr()
  external int length;
  @Int32()
  external int status;
}

final _storage = openCore()
    .lookupFunction<
      _Result Function(
        Uint8,
        Pointer<Uint8>,
        UintPtr,
        Pointer<Uint8>,
        UintPtr,
        Pointer<Uint8>,
        UintPtr,
      ),
      _Result Function(
        int,
        Pointer<Uint8>,
        int,
        Pointer<Uint8>,
        int,
        Pointer<Uint8>,
        int,
      )
    >('luma_storage_v1');
final _free = openCore()
    .lookupFunction<
      Void Function(Pointer<Uint8>, UintPtr),
      void Function(Pointer<Uint8>, int)
    >('luma_storage_free_v1');

typedef _Job = (StorageOp, String, String, String);

String? _execute(_Job job) {
  final (op, path, key, content) = job;
  final root = utf8.encode(path);
  final name = utf8.encode(key);
  final data = utf8.encode(content);
  final input = malloc<Uint8>(root.length + name.length + data.length);
  try {
    final keyPtr = input + root.length;
    final dataPtr = keyPtr + name.length;
    input.asTypedList(root.length).setAll(0, root);
    keyPtr.asTypedList(name.length).setAll(0, name);
    dataPtr.asTypedList(data.length).setAll(0, data);
    final result = _storage(
      op.index,
      input,
      root.length,
      keyPtr,
      name.length,
      dataPtr,
      data.length,
    );
    try {
      return switch (result.status) {
        0 =>
          result.length == 0
              ? ''
              : utf8.decode(result.bytes.asTypedList(result.length)),
        1 => null,
        2 => throw const FormatException(),
        _ => throw const FileSystemException('本地文件读写失败'),
      };
    } finally {
      if (result.bytes != nullptr) _free(result.bytes, result.length);
    }
  } finally {
    malloc.free(input);
  }
}

void _serve(SendPort output) {
  final requests = ReceivePort();
  output.send(requests.sendPort);
  requests.listen((job) {
    if (job == null) {
      requests.close();
      return;
    }
    try {
      output.send((_execute(job as _Job), null));
    } on FormatException {
      // Never send source text from a malformed file across the isolate.
      output.send((null, const FormatException()));
    } on FileSystemException catch (error) {
      output.send((null, error));
    }
  });
}

/// Reuse a single off-UI isolate during bursts of disk I/O, including startup
/// and autosaves. A stopped worker is never reused or retried implicitly.
final class _Worker {
  static _Worker? current;
  final _replies = RawReceivePort();
  final _pending = Queue<Completer<String?>>();
  final _starting = <_Job>[];
  SendPort? _requests;
  Timer? _idle;

  _Worker() {
    _replies.handler = _receive;
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await Isolate.spawn(
        _serve,
        _replies.sendPort,
        onExit: _replies.sendPort,
        onError: _replies.sendPort,
        debugName: 'Luma storage',
      );
    } catch (_) {
      _close();
    }
  }

  Future<String?> submit(_Job job) {
    _idle?.cancel();
    final result = Completer<String?>();
    _pending.add(result);
    if (_requests case final port?) {
      port.send(job);
    } else {
      _starting.add(job);
    }
    return result.future;
  }

  void _receive(dynamic event) {
    if (event is SendPort) {
      _requests = event;
      _starting.forEach(event.send);
      _starting.clear();
    } else if (event case (String? value, Object? error)) {
      final result = _pending.removeFirst();
      if (error == null) {
        result.complete(value);
      } else {
        result.completeError(error);
      }
      if (_pending.isEmpty) _idle = Timer(const Duration(seconds: 5), _close);
    } else {
      // Exit or uncaught worker error. Fail every outstanding caller.
      _close();
    }
  }

  void _close() {
    _idle?.cancel();
    _requests?.send(null);
    _replies.close();
    if (current == this) current = null;
    while (_pending.isNotEmpty) {
      _pending.removeFirst().completeError(StateError('本地存储不可用'));
    }
  }
}

Future<String?> storage(
  Directory root,
  StorageOp operation, [
  String name = '',
  String data = '',
]) => (_Worker.current ??= _Worker()).submit((
  operation,
  root.absolute.path,
  name,
  data,
));
