import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../native_core.dart';
import '../../services/diagnostics/trace_store.dart';

final class _Batch extends Struct {
  external Pointer<Uint8> bytes;
  @UintPtr()
  external int length;
  @Int32()
  external int kind;
}

final _new = openCore()
    .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
      'luma_exchange_new_v1',
    );
final _step = openCore()
    .lookupFunction<
      Uint8 Function(Pointer<Void>, Uint8, Uint16),
      int Function(Pointer<Void>, int, int)
    >('luma_exchange_step_v1', isLeaf: true);
final _feed = openCore()
    .lookupFunction<
      _Batch Function(Pointer<Void>, Pointer<Uint8>, UintPtr),
      _Batch Function(Pointer<Void>, Pointer<Uint8>, int)
    >('luma_exchange_feed_v1');
final _free = openCore()
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'luma_exchange_free_v1',
    );

/// One owner per armed model step. Never retain a borrowed Rust slice across
/// callbacks (a stop or a new step can synchronously close this instance).
class NativeExchange {
  Pointer<Void> _handle = _new();
  Pointer<Uint8> _input = nullptr;
  int _capacity = 0;
  StreamIterator<List<int>>? _reader;

  bool accept({required bool post, required bool path, required bool token}) =>
      _step(_handle, 1, (post ? 1 : 0) | (path ? 2 : 0) | (token ? 4 : 0)) == 1;

  bool forward(int status) => switch (_step(_handle, 2, status)) {
    2 => true,
    3 => false,
    _ => throw const FormatException(),
  };

  _Batch _push(List<int> chunk) {
    if (_handle == nullptr || chunk.length > 64 * 1024 * 1024) {
      throw const FormatException();
    }
    if (_capacity < chunk.length) {
      final next = malloc<Uint8>(chunk.length);
      if (_input != nullptr) malloc.free(_input);
      _input = next;
      _capacity = chunk.length;
    }
    if (chunk.isNotEmpty) _input.asTypedList(chunk.length).setAll(0, chunk);
    return _feed(_handle, _input, chunk.length);
  }

  List<String> events(List<int> chunk) {
    final batch = _push(chunk);
    if (batch.kind != 0) throw const FormatException();
    if (batch.length == 0) return const [];
    final bytes = batch.bytes.asTypedList(batch.length);
    final view = ByteData.sublistView(bytes);
    final lines = <String>[];
    for (var pos = 0; pos < bytes.length;) {
      final size = view.getUint32(pos, Endian.little);
      pos += 4;
      lines.add(
        size == 0
            ? '[DONE]'
            : utf8.decode(
                Uint8List.sublistView(bytes, pos, pos + size),
                allowMalformed: true,
              ),
      );
      pos += size;
    }
    return lines;
  }

  Future<String> diagnostic(
    Stream<List<int>> response, {
    RequestTrace? trace,
  }) async {
    String? read(List<int> chunk) {
      final batch = _push(chunk);
      if (batch.kind == 2) return null;
      if (batch.kind != 1) throw const FormatException();
      return batch.length == 0
          ? ''
          : utf8.decode(
              batch.bytes.asTypedList(batch.length),
              allowMalformed: true,
            );
    }

    final reader = _reader = StreamIterator(
      response.timeout(const Duration(seconds: 5)),
    );
    String? prefix;
    final elapsed = Stopwatch()..start();
    try {
      while (await reader.moveNext() && _handle != nullptr) {
        final chunk = reader.current;
        if (chunk.isEmpty) continue;
        trace?.receive(chunk);
        prefix ??= read(chunk);
        if (prefix != null &&
            (trace?.more != true || elapsed.elapsed.inSeconds >= 5)) {
          return prefix;
        }
      }
      if (_handle != nullptr) trace?.end();
    } on Exception {
      // The previously received diagnostic remains usable on a broken socket.
    } finally {
      _reader = null;
      await reader.cancel();
    }
    return _handle == nullptr ? '' : prefix ?? read(const []) ?? '';
  }

  void close() {
    if (_handle == nullptr) return;
    // HttpClientRequest.abort cannot cancel a response after its headers.
    unawaited(_reader?.cancel());
    _free(_handle);
    _handle = nullptr;
    if (_input != nullptr) malloc.free(_input);
    _input = nullptr;
  }
}
