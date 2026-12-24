part of 'trace_store.dart';

const _wireLimit = 8 * 1024 * 1024;
const _chunkLimit = 65536;

/// The wire tap only owns bounded snapshots. No disk operation or JSON
/// decoding is awaited by the request or executed in the content callback.
final class RequestTrace {
  static final _current = Expando<RequestTrace>();
  static RequestTrace? of(Meter meter) => _current[meter];
  RequestTrace._(this._run, Meter meter, int step, this._start)
    : _secret = meter.g.key,
      _assembled = meter.g.instructions,
      _protocol = meter.g.protocol,
      _attachments = _TextAttachments(_run._thread),
      _identity = {
        'version': 1,
        'sessionId': meter.sessionId,
        'turnId': meter.turnId,
        'attemptId': meter.attemptId,
        'id': meter.id,
        'step': step,
        'started': _start.toUtc().toIso8601String(),
      };
  final TraceRun _run;
  final DateTime _start;
  final String _secret;
  final String _assembled, _protocol;
  final _TextAttachments _attachments;
  String? _url;
  final Json _identity;
  Uint8List? _body;
  final _response = BytesBuilder(copy: false);
  final _chunks = <(int, int)>[];
  final _headers = <String, String>{};
  bool _truncated = false, _ended = false, _finished = false;
  int? _status;
  bool get capturing => _run._active && !_finished;
  bool get more =>
      capturing &&
      _response.length < _wireLimit &&
      _chunks.length < _chunkLimit;

  void sent(Uint8List body, {Uri? endpoint}) {
    if (!capturing) return;
    if (endpoint != null) {
      // Do not retain arbitrary query parameters or user information.
      _url =
          '${endpoint.origin}${endpoint.path}${endpoint.query == 'alt=sse' ? '?alt=sse' : ''}';
    }
    if (body.length > _wireLimit) {
      _truncated = true;
      return;
    }
    _body = body;
  }

  void headers(int status, HttpHeaders headers) {
    if (!capturing) return;
    _status = status;
    for (final k in ['content-type', 'x-request-id', 'request-id']) {
      final value = headers[k]?.firstOrNull;
      if (value != null) _headers[k] = value;
    }
  }

  void receive(List<int> bytes) {
    if (!capturing || bytes.isEmpty) return;
    if (!more) {
      _truncated = true;
      return;
    }
    final room = _wireLimit - _response.length;
    _response.add(bytes.length > room ? bytes.sublist(0, room) : bytes);
    if (bytes.length > room) _truncated = true;
    _chunks.add((_response.length, DateTime.now().microsecondsSinceEpoch));
  }

  void end() {
    _ended = true;
  }

  void finish(Json bill, {String? reason}) {
    if (_finished) return;
    _finished = true;
    if (!_run._active) return;
    final input = _TraceInput(_secret, _body, _response.takeBytes(), _chunks, {
      ..._identity,
      'target': {'method': 'POST', 'protocol': _protocol, 'url': ?_url},
      'assembledInstructions': _assembled,
      'status': _status,
      'headers': _headers,
      'billing': bill,
      'reason': ?reason,
      'incomplete': !_ended || _body == null || _truncated,
      'truncated': _truncated,
      'ended': DateTime.now().toUtc().toIso8601String(),
    }, _attachments);
    _body = null;
    _write(input);
    _writeTools();
  }

  // The model request is already billed when approvals and tools run. Keep
  // these events on that request even if the next one is never dispatched.
  final _tools = <Json>[];
  bool _toolsQueued = false;

  void planTools(Iterable<(String, String, String)> calls) {
    if (!_run._active) return;
    for (final (id, name, arguments) in calls) {
      _tools.add({
        'seq': _tools.length + 1,
        'requestId': _identity['id'],
        'id': id,
        'name': name,
        'arguments': arguments,
        'status': 'pending',
      });
    }
  }

  void toolStarted(int index, String type) {
    if (!_run._active) return;
    _tools[index].addAll({
      'type': type,
      'status': 'running',
      'started': DateTime.now().toUtc().toIso8601String(),
    });
    _writeTools();
  }

  void toolCompleted(int index, String result) {
    if (!_run._active) return;
    _tools[index].addAll({
      'status': 'completed',
      'result': result,
      'ended': DateTime.now().toUtc().toIso8601String(),
    });
    _writeTools();
  }

  void stopTools({
    required bool cancelled,
    bool rejected = false,
    String? code,
    String? error,
  }) {
    if (!_run._active || _tools.isEmpty) return;
    final ended = DateTime.now().toUtc().toIso8601String();
    final status = switch (code) {
      _ when cancelled => 'cancelled',
      _ when rejected => 'rejected',
      'stopped' || 'mcp_cancelled' => 'cancelled',
      'mcp_denied' || 'budget' => 'denied',
      'skill_python' when error == '已拒绝本地 Python 调用' => 'denied',
      _ => 'failed',
    };
    for (final tool in _tools) {
      if (tool['status'] == 'running' || rejected) {
        tool.addAll({
          'status': status,
          'ended': ended,
          'code': cancelled ? 'stopped' : code,
          'error': cancelled ? '已停止生成' : error,
        });
      } else if (tool['status'] == 'pending') {
        tool.addAll({
          'status': 'skipped',
          'ended': ended,
          'error': cancelled ? '已停止生成，未执行' : '同批前序调用未完成，未执行',
        });
      }
    }
    _writeTools();
  }

  String get _key =>
      'trace-${_run._session}-${_start.millisecondsSinceEpoch}-${_identity['id']}';

  void _writeTools() {
    if (!_finished || _tools.isEmpty || _toolsQueued || !_run._active) return;
    final store = _run._store;
    bool active() =>
        _run._active && store._now().difference(_start) < TraceStore.retention;
    // Coalesce changes while the wire capture or a prior snapshot is being
    // written. The isolate takes a copy, so later approvals cannot mutate it.
    _toolsQueued = true;
    unawaited(
      store
          ._queue(() async {
            if (!active()) return;
            final raw = await storage(store._disk.root, StorageOp.read, _key);
            _toolsQueued = false;
            if (!active()) return;
            if (raw == null) throw const FormatException();
            final content = await _encodeTools(raw, _identity, _secret, _tools);
            if (active()) await store._disk.saveEncoded(_key, content);
          })
          .catchError((Object _) {
            _toolsQueued = false;
            if (_run._active) store._failed.add(_run._session);
          }),
    );
  }

  void _write(_TraceInput? input) {
    final store = _run._store;
    final session = _run._session;
    unawaited(
      store
          ._queue(() async {
            if (!_run._active ||
                store._now().difference(_start) >= TraceStore.retention) {
              return;
            }
            if (input == null) await store._list();
            final String content;
            if (input == null) {
              content = jsonEncode({..._identity, 'incomplete': true});
            } else {
              final (encoded, prefix) = await _encodeTrace(
                input,
                _run._previous,
              );
              _run._previous = prefix;
              content = encoded;
            }
            if (_run._active) await store._disk.saveEncoded(_key, content);
          })
          .catchError((Object _) {
            store._failed.add(session);
          }),
    );
  }
}

Future<String> _encodeTools(
  String raw,
  Json identity,
  String secret,
  List<Json> tools,
) => Isolate.run(() {
  final trace = jsonDecode(raw);
  if (trace is! Json ||
      trace['sessionId'] != identity['sessionId'] ||
      trace['id'] != identity['id']) {
    throw const FormatException();
  }
  final scrub = _Scrubber([secret]);
  // Preserve the identity and order of later calls even if an early result
  // is very large. Never split a credential or JSON field before redaction.
  var remaining = _wireLimit;
  for (final key in ['id', 'name', 'arguments', 'result']) {
    for (final tool in tools) {
      final text = tool[key];
      if (text is! String) continue;
      final size = text.length > remaining
          ? text.length
          : utf8.encode(text).length;
      if (size > remaining) {
        trace['incomplete'] = trace['truncated'] = true;
        (tool['omitted'] ??= <String>[]).add(key);
        tool.remove(key);
      } else {
        remaining -= size;
        if (key == 'arguments') tool[key] = jsonDecode(text);
      }
    }
  }
  trace['tools'] = scrub.clean(tools);
  trace['redacted'] =
      (trace['redacted'] ?? 0) - (trace['toolsRedacted'] ?? 0) + scrub.count;
  trace['toolsRedacted'] = scrub.count;
  return const JsonEncoder.withIndent('  ').convert(trace);
});

class _TraceInput {
  final String secret;
  final Uint8List? request;
  final Uint8List response;
  final List<(int, int)> chunks;
  final Json meta;
  final _TextAttachments attachments;
  _TraceInput(
    this.secret,
    this.request,
    this.response,
    this.chunks,
    this.meta,
    this.attachments,
  );
}

// In-memory, per-run comparisons. Neither keys nor fingerprints go to disk.
typedef _Prefix = ({
  int length,
  Digest input,
  Digest tools,
  Digest? requestKey,
  Digest? responseKey,
});
Digest _digest(Object? value) => sha256.convert(utf8.encode(jsonEncode(value)));

Future<(String, _Prefix?)> _encodeTrace(_TraceInput input, _Prefix? previous) =>
    Isolate.run(() => _encode(input, previous));

(String, _Prefix?) _encode(_TraceInput input, _Prefix? previous) {
  _Prefix? current;
  Digest? responseKey;
  final comparison = <String, dynamic>{};
  Object? cleanFrame(Object? frame, _Scrubber scrub) {
    if (frame is Map) {
      final response = frame['response'] ?? frame;
      if (response is Map && response['prompt_cache_key'] is String) {
        responseKey = _digest(response['prompt_cache_key']);
      }
    }
    return scrub.clean(frame);
  }

  final scrub = _Scrubber([input.secret]);
  final trace = scrub.clean(input.meta) as Json;
  final request = input.request;
  if (request != null) {
    final decoded = jsonDecode(utf8.decode(request));
    if (decoded case {'input': final List messages}) {
      final key = decoded['prompt_cache_key'];
      final tools = _digest(decoded['tools']);
      final requestKey = key is String ? _digest(key) : null;
      current = (
        length: messages.length,
        input: _digest(messages),
        tools: tools,
        requestKey: requestKey,
        responseKey: null,
      );
      comparison['requestKeySent'] = requestKey != null;
      if (previous != null) {
        comparison['sameTools'] = tools == previous.tools;
        comparison['sameInputPrefix'] =
            messages.length >= previous.length &&
            _digest(messages.sublist(0, previous.length)) == previous.input;
        if (requestKey != null && previous.requestKey != null) {
          comparison['sameRequestKey'] = requestKey == previous.requestKey;
        }
      }
    }
    input.attachments.omitBodies(decoded, scrub);
    trace['request'] = scrub.clean(decoded);
  }
  final raw = utf8.decode(input.response, allowMalformed: true);
  final events = <Json>[];
  final body = StringBuffer();
  int chunk = 0, offset = 0;
  int arrival() {
    if (input.chunks.isEmpty) return 0;
    while (chunk < input.chunks.length - 1 && offset > input.chunks[chunk].$1) {
      chunk++;
    }
    return input.chunks[chunk].$2;
  }

  void record(String data, String? name) {
    if (data.isEmpty) return;
    dynamic value;
    if (data == '[DONE]') {
      value = data;
    } else {
      try {
        value = cleanFrame(jsonDecode(data), scrub);
      } on FormatException {
        if (data.contains('\n')) {
          for (final line in const LineSplitter().convert(data)) {
            record(line.trim(), name);
          }
          return;
        }
        value = '[无法解析的事件已省略]';
        trace['incomplete'] = true;
      }
    }
    events.add({
      'seq': events.length + 1,
      'timeUs': arrival(),
      if (name != null) 'event': scrub.text(name),
      'data': value,
    });
  }

  if (RegExp(r'^data:', multiLine: true).hasMatch(raw)) {
    final parts = <String>[];
    String? name;
    void flush() {
      if (parts.isNotEmpty) record(parts.join('\n').trim(), name);
      parts.clear();
      name = null;
    }

    for (final line in RegExp(r'[^\r\n]*(?:\r\n?|\n|$)').allMatches(raw)) {
      final original = line.group(0)!;
      offset += utf8.encode(original).length;
      final value = original.trimRight();
      if (value.isEmpty) {
        flush();
      } else if (value.startsWith('data:')) {
        parts.add(value.substring(5).trimLeft());
      } else if (value.startsWith('event:')) {
        name = value.substring(6).trim();
      }
    }
    flush();
    scrub.deltas(events);
    for (final event in events) {
      if (event['event'] case final String name) body.writeln('event: $name');
      final value = event['data'];
      body.writeln('data: ${value == '[DONE]' ? value : jsonEncode(value)}\n');
    }
  } else if (raw.isNotEmpty) {
    try {
      body.write(jsonEncode(cleanFrame(jsonDecode(raw), scrub)));
    } on FormatException {
      if (raw.trimLeft().startsWith('{') || raw.trimLeft().startsWith('[')) {
        body.write('[不完整的 JSON 已省略]');
        trace['incomplete'] = true;
      } else {
        body.write(scrub.text(raw));
      }
    }
  }
  final response = body.toString();
  final requestBody = trace.remove('request');
  if (current != null && trace['incomplete'] == false) {
    if (responseKey != null && previous?.responseKey != null) {
      comparison['sameResponseKey'] = responseKey == previous!.responseKey;
    }
    current = (
      length: current.length,
      input: current.input,
      tools: current.tools,
      requestKey: current.requestKey,
      responseKey: responseKey,
    );
    trace['contextReuse'] = comparison;
  } else {
    current = null;
  }
  return (
    const JsonEncoder.withIndent('  ').convert({
      'request': ?requestBody,
      'providerResponse': scrub.clean(
        providerResponse(response, events, trace['billing']),
      ),
      ...trace,
      'response': response,
      'events': events,
      'chunks': input.chunks.map((c) => [c.$1, c.$2]).toList(),
      'redacted': scrub.count,
    }),
    current,
  );
}
