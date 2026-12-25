part of 'trace_store.dart';

const _wireLimit = 8 * 1024 * 1024;
const _chunkLimit = 65536;

/// The wire tap only owns bounded snapshots. No disk operation or JSON
/// decoding is awaited by the request or executed in the content callback.
final class RequestTrace {
  static final _current = Expando<RequestTrace>();
  static RequestTrace? of(Meter meter) => _current[meter];
  RequestTrace._(this._run, Meter meter, int step, DateTime start)
    : _secret = meter.g.key,
      _attachments = _TextAttachments(_run._thread),
      _identity = {
        'version': 1,
        'model': _Scrubber([meter.g.key]).text(meter.g.model),
        'sessionId': meter.sessionId,
        'turnId': meter.turnId,
        'attemptId': meter.attemptId,
        'id': meter.id,
        'step': step,
        'started': start.toUtc().toIso8601String(),
      };
  final TraceRun _run;
  bool _first = false;
  int _startOffset = 0;

  final String _secret;
  final _TextAttachments _attachments;
  final Json _identity;
  Uint8List? _body;
  final _response = BytesBuilder(copy: false);
  final _chunks = <(int, int)>[];
  bool _truncated = false, _ended = false, _finished = false;
  int? _status;
  bool get capturing => _run._active && !_finished;
  bool get more =>
      capturing &&
      _response.length < _wireLimit &&
      _chunks.length < _chunkLimit;

  void sent(Uint8List body, {Uri? endpoint}) {
    if (!capturing) return;
    if (body.length > _wireLimit) {
      _truncated = true;
      return;
    }
    _body = body;
  }

  void headers(int status, HttpHeaders headers) {
    if (!capturing) return;
    _status = status;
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
      'status': _status,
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

  final _states = <String, String>{};
  void _writeTools() {
    if (!_finished || _tools.isEmpty || _toolsQueued || !_run._active) return;
    final store = _run._store;
    _toolsQueued = true;
    unawaited(
      store
          ._queue(() async {
            _toolsQueued = false;
            if (!_run._active) return;
            final safe = jsonDecode(
              await _encodeTools(
                jsonEncode(_identity),
                _identity,
                _secret,
                _tools,
              ),
            );
            final lines = <Json>[];
            for (final tool in (safe['tools'] as List).cast<Json>()) {
              final id = tool['id'] as String;
              final status = tool['status'] as String;
              if (_states[id] == status) continue;
              final meta = {
                ..._identity,
                if (safe['truncated'] == true) ...{
                  'truncated': true,
                  'incomplete': true,
                },
                'tool': {...tool}
                  ..remove('arguments')
                  ..remove('result'),
              };
              if (!_states.containsKey(id)) {
                lines.add(
                  event(
                    'response_item',
                    {
                      'type': 'function_call',
                      'name': tool['name'],
                      'call_id': id,
                      'arguments': jsonEncode(tool['arguments']),
                    },
                    tool['started'] ?? _identity['started'],
                    meta,
                  ),
                );
              }
              if (status != 'pending' && status != 'running') {
                lines.add(
                  event(
                    'response_item',
                    {
                      'type': 'function_call_output',
                      'call_id': id,
                      'output': tool['result'] ?? tool['error'] ?? status,
                    },
                    tool['ended'] ?? _identity['started'],
                    meta,
                  ),
                );
              }
              _states[id] = status;
            }
            if (_run._active) {
              await store._disk.log.append(
                _run._session,
                lines,
                existing: true,
              );
            }
          })
          .catchError((Object _) {
            if (_run._active) store._failed.add(_run._session);
          }),
    );
  }

  void _write(_TraceInput? input) {
    final store = _run._store;
    final index = _run._thread.indexOfTurn(_identity['turnId']);
    final turn = index < 0 ? null : _run._thread.turns[index];
    if (input == null && turn?.continuing == true) {
      _identity['continuation'] = true;
    }
    final question = turn?.question;
    final answer = turn?.versions
        .where((v) => v.id == _identity['attemptId'])
        .firstOrNull
        ?.answer;
    if (input == null) _startOffset = answer?.length ?? 0;
    final managed = store._disk.log.manages(_run._session);
    unawaited(
      store
          ._queue(() async {
            if (!_run._active) return;
            final lines = <Json>[];
            if (input == null) {
              final at = _identity['started'] as String;
              String? questionRef;
              if (_first) {
                if (!managed) {
                  lines.add(
                    event(
                      'event_msg',
                      {'type': 'task_started', 'turn_id': _identity['turnId']},
                      at,
                      _identity,
                    ),
                  );
                }
                if (question != null) {
                  final text = _Scrubber([_secret]).text(question);
                  if (managed && text == question) {
                    questionRef = _digest(text).toString();
                  } else {
                    lines.addAll(_userMessages(text, at, _identity));
                  }
                }
              }
              lines.add(
                event(
                  'turn_context',
                  {'turn_id': _identity['turnId'], 'model': _identity['model']},
                  at,
                  {..._identity, 'questionRef': ?questionRef},
                ),
              );
            } else {
              final (encoded, prefix) = await _encodeTrace(
                input,
                _identity,
                _run._previous,
              );
              _run._previous = prefix;
              // A matching request owns a range of the canonical reply. The
              // digest prevents an undo or retry from resolving to other text.
              for (final line in encoded) {
                final payload = line['payload'];
                if (managed &&
                    answer != null &&
                    payload['type'] == 'message' &&
                    payload['role'] == 'assistant') {
                  final text = payload['content'][0]['text'] as String;
                  final offset = answer.indexOf(text, _startOffset);
                  if (offset >= 0) {
                    encoded.last['luma'] = {
                      ...encoded.last['luma'] as Json,
                      'answerRef': {
                        'start': offset,
                        'length': text.length,
                        'digest': _digest(text).toString(),
                      },
                    };
                    continue;
                  }
                }
                lines.add(line);
              }
            }
            if (_run._active) {
              await store._disk.log.append(
                _run._session,
                lines,
                existing: input != null,
              );
            }
          })
          .catchError((Object _) {
            store._failed.add(_run._session);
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

Future<(List<Json>, _Prefix?)> _encodeTrace(
  _TraceInput input,
  Json identity,
  _Prefix? previous,
) => Isolate.run(() => _encode(input, identity, previous));

(List<Json>, _Prefix?) _encode(
  _TraceInput input,
  Json identity,
  _Prefix? previous,
) {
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
    _responses({
      'request': ?requestBody,
      'providerResponse': scrub.clean(
        providerResponse(response, events, trace['billing']),
      ),
      ...trace,
      'events': events,
      'redacted': scrub.count,
    }, identity).toList(),
    current,
  );
}
