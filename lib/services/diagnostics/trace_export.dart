part of 'trace_store.dart';

final class TracePreview {
  final Map<String, String> files;
  final int requests, missing, missingUsage, incomplete;
  final bool writeFailed;
  TracePreview(
    this.files,
    this.requests,
    this.missing,
    this.missingUsage,
    this.incomplete,
    this.writeFailed,
  );
}

Json _message(String role, String text, String at, Json meta) => event(
  'response_item',
  {
    'type': 'message',
    'role': role,
    'content': [
      {
        'type': role == 'assistant' ? 'output_text' : 'input_text',
        'text': text,
      },
    ],
  },
  at,
  meta,
);

Iterable<Json> _userMessages(String text, String at, Json meta) sync* {
  yield event(
    'event_msg',
    {
      'type': 'user_message',
      'message': text,
      'images': [],
      'local_images': [],
      'text_elements': [],
    },
    at,
    meta,
  );
  yield _message('user', text, at, meta);
}

Iterable<Json> _responses(Json trace, Json identity) sync* {
  final at = trace['ended'] as String;
  final searches = <String, Json>{};
  var summary = '';
  final collector = ReasoningSummary((s) => summary = s);
  void search(Object? item, Object? index) {
    if (item is! Json || item['type'] != 'web_search_call') return;
    final key = item['id']?.toString() ?? 'index-$index';
    searches[key] = {
      ...?searches[key],
      for (final k in ['id', 'action', 'status'])
        if (item[k] != null) k: item[k],
    };
  }

  final frames = trace['events'] as List;
  if (trace['providerResponse']['body'] case final Map body
      when frames.isEmpty && body['output'] is List) {
    frames.add({
      'data': {'type': 'response.completed', 'response': body},
    });
  }
  for (final frame in frames) {
    final d = frame['data'];
    if (d is! Json) continue;
    final body = d['response'] is Map ? d['response'] as Map : d;
    collector.observe(d, body);
    search(d['item'], d['output_index']);
    if (body['output'] case final List items) {
      for (final (i, item) in items.indexed) {
        search(item, i);
      }
    }
  }
  for (final item in searches.values) {
    yield event(
      'response_item',
      {'type': 'web_search_call', ...item},
      at,
      identity,
    );
  }
  if (summary.isNotEmpty) {
    yield event(
      'response_item',
      {
        'type': 'reasoning',
        'summary': [
          {'type': 'summary_text', 'text': summary.toString()},
        ],
      },
      at,
      identity,
    );
  }
  final text = trace['providerResponse']['text'];
  if (text is String && text.isNotEmpty) {
    yield _message('assistant', text, at, identity);
  }
  final state = trace['billing']['state'];
  final request = trace['request'] is Map ? trace['request'] as Map : const {};
  final reasoning = request['reasoning'] is Map
      ? request['reasoning'] as Map
      : const {};
  yield event(
    state == '失败' ? 'event_msg' : 'turn_context',
    state == '失败'
        ? {'type': 'error', 'message': trace['reason'] ?? '请求失败'}
        : {
            'model': identity['model'],
            'turn_id': identity['turnId'],
            'effort': ?reasoning['effort'],
            'summary': ?reasoning['summary'],
          },
    at,
    {
      ...identity,
      for (final k in [
        'status',
        'ended',
        'truncated',
        'incomplete',
        'contextReuse',
        'reason',
        'redacted',
      ])
        if (trace[k] != null) k: trace[k],
      'state': state,
      if (request['text'] case {'verbosity': 'high'}) 'verbosity': 'high',
      if (frames.isNotEmpty) 'firstEventUs': frames.first['timeUs'],
      'declaredTools': [
        if (request['tools'] case final List tools)
          for (final tool in tools.whereType<Map>())
            {
              for (final k in ['type', 'search_context_size'])
                if (tool[k] is String) k: tool[k],
            },
      ],
      'cache': ?trace['providerResponse']['cache'],
    },
  );
}

// Never pass local checkpoints, drafts or attachment paths to an export.
// Resolve request references against their original version, including a
// completed continuation that was later undone.
List<Json> _diagnostics(List<Json> events) {
  final texts = <String, List<String>>{};
  for (final e in events) {
    final meta = e['luma'] as Json;
    if (meta['history'] != true || e['payload']['type'] != 'message') continue;
    final key = meta['attemptId'] ?? meta['turnId'];
    (texts[key] ??= []).add(e['payload']['content'][0]['text']);
  }
  final result = <Json>[];
  for (final e in events) {
    final meta = e['luma'] as Json;
    if (meta['history'] == true) {
      if (const {
        'task_started',
        'task_complete',
        'turn_aborted',
        'error',
      }.contains(e['payload']['type'])) {
        result.add({
          ...e,
          'luma': {'turnId': meta['turnId'], 'attemptId': meta['attemptId']},
        });
      }
      continue;
    }
    final q = meta.remove('questionRef');
    final a = meta.remove('answerRef');
    if (a is Json) {
      final offset = a['start'];
      final length = a['length'];
      var resolved = false;
      for (final text in texts[meta['attemptId']] ?? const <String>[]) {
        if (offset is! int ||
            length is! int ||
            offset < 0 ||
            length < 0 ||
            offset > text.length - length) {
          continue;
        }
        final part = text.substring(offset, offset + length);
        if (_digest(part).toString() != a['digest']) continue;
        result.add(_message('assistant', part, e['timestamp'], meta));
        resolved = true;
        break;
      }
      if (!resolved) meta['incomplete'] = true;
    }
    result.add(e);
    if (q != null) {
      final question = texts[meta['turnId']]
          ?.where((text) => _digest(text).toString() == q)
          .firstOrNull;
      if (question != null) {
        result.addAll(_userMessages(question, e['timestamp'], meta));
      } else {
        meta['incomplete'] = true;
      }
    }
  }
  return result;
}

List<Json> _requests(List<Json> events) {
  final records = <String, Json>{};
  for (final e in events) {
    final meta = e['luma'] as Json;
    if (meta['step'] == null) continue;
    final r = records.putIfAbsent(meta['id'], () => {'incomplete': true});
    r.addAll({...meta}..remove('tool'));
    final p = e['payload'];
    if (meta['state'] != null) r['billing'] = {'state': meta['state']};
    if (p['type'] == 'message') r[p['role']] = p['content'][0]['text'];
    if (meta['tool'] case final Json data) {
      final tools = r.putIfAbsent('tools', () => <Json>[]) as List<Json>;
      final t =
          tools.where((t) => t['id'] == data['id']).firstOrNull ??
          (<String, dynamic>{});
      if (t.isEmpty) tools.add(t);
      t.addAll(data);
      if (p['arguments'] != null) t['arguments'] = jsonDecode(p['arguments']);
      if (p['output'] != null &&
          data['status'] == 'completed' &&
          data['omitted']?.contains('result') != true) {
        t['result'] = p['output'];
      }
    }
  }
  return records.values.toList();
}

// Preserve the order of real events within a turn, including tools and
// retries. Only whole-turn exports may fill gaps from conversation history.
Iterable<Json> _withHistory(
  List<Json> events,
  Iterable<Turn> turns,
  _Scrubber scrub,
) sync* {
  final groups = <String, List<Json>>{};
  for (final line in events) {
    final turn = line['luma']['turnId'];
    if (turn is String) {
      (groups[turn] ??= []).add(line);
    } else {
      yield line;
    }
  }
  for (final turn in turns) {
    final lines = groups.remove(turn.id) ?? const <Json>[];
    final meta = {'turnId': turn.id};
    final answers = <String, List<Json>>{};
    final omit = <Json>{};
    var hasQuestion = false;
    for (final line in lines) {
      final p = line['payload'];
      // A continuation captures the same question for single-request
      // inspection. It is not another user submission in the conversation.
      if (hasQuestion &&
          line['luma']['continuation'] == true &&
          (p['type'] == 'user_message' ||
              p['type'] == 'message' && p['role'] == 'user')) {
        omit.add(line);
        continue;
      }
      if (p['type'] != 'message') continue;
      if (p['role'] == 'user') hasQuestion = true;
      final attempt = line['luma']['attemptId'];
      if (p['role'] == 'assistant' && attempt is String) {
        (answers[attempt] ??= []).add(line);
      }
    }
    if (!hasQuestion) {
      yield* _userMessages(
        turn.question,
        turn.versions.first.time.toUtc().toIso8601String(),
        meta,
      );
    }
    final before = <Json, List<Json>>{};
    var pending = <Json>[];
    for (final v in turn.versions) {
      final answer = scrub.text(v.answer);
      final captured = answers[v.id] ?? const <Json>[];
      void supplement(String text) {
        if (text.isEmpty) return;
        pending.add(
          _message('assistant', text, v.time.toUtc().toIso8601String(), {
            ...meta,
            'attemptId': v.id,
          }),
        );
      }

      // A continuation shares the version ID. Match each recorded fragment
      // against the visible answer, filling only the gaps between fragments.
      var offset = 0;
      for (final line in captured) {
        final text = scrub.text(line['payload']['content'][0]['text']);
        final start = answer.indexOf(text, offset);
        if (start < 0) {
          // An undone continuation remains available in its request export.
          if (answer.isNotEmpty &&
              (line['luma']['continuation'] == true ||
                  v.usage.any((link) => link['missing'] == true))) {
            omit.add(line);
            continue;
          }
          // A wire response may differ from the displayed text. Prefer the
          // sanitized event if we cannot establish which part is missing.
          offset = answer.length;
        } else {
          supplement(answer.substring(offset, start));
          offset = start + text.length;
        }
        if (pending.isNotEmpty) {
          before[line] = pending;
          pending = [];
        }
      }
      supplement(answer.substring(offset));
    }
    final terminal = lines
        .where(
          (e) => const {
            'task_complete',
            'turn_aborted',
          }.contains(e['payload']['type']),
        )
        .lastOrNull;
    for (final line in lines) {
      if (identical(line, terminal)) continue;
      if (before[line] case final extra?) yield* extra;
      if (!omit.contains(line)) yield line;
    }
    yield* pending;
    if (terminal != null) yield terminal;
  }
  // Reverted turns are not part of a whole-thread transcript.
}

// Check the selected file itself. An in-memory bill can outlive a failed
// write, and a reservation can survive without a terminal token_count.
({int details, int usage}) _missingRecords(
  String sessionId,
  Iterable<Turn> turns,
  List<Json> events,
  Set<String> bills,
  List<Json> records,
  String? requestId,
) {
  final detailed = records.map((r) => r['id'] as String).toSet();
  final expected = {...bills, ...detailed};
  final measured = <String>{};
  final attempts = <String>{};
  for (final e in events) {
    final m = e['luma'];
    if (m['attemptId'] case final String attempt) attempts.add(attempt);
    if (e['payload']['type'] != 'token_count' || m['id'] is! String) continue;
    if (m['withdrawn'] == true) {
      expected.remove(m['id']);
      continue;
    }
    expected.add(m['id']);
    if (m['state'] != '进行中' && e['payload']['info'] != null) {
      measured.add(m['id']);
    }
  }
  var unknown = 0;
  for (final turn in turns) {
    for (final v in turn.versions) {
      for (final link in v.usage) {
        if (link['sessionId'] != sessionId) continue;
        if (link['id'] case final String id) {
          if (requestId == null || requestId == id) expected.add(id);
        } else if (requestId == null && link['missing'] == true) {
          unknown++;
        }
      }
      if (requestId == null &&
          v.usage.isEmpty &&
          v.answer.isNotEmpty &&
          !attempts.contains(v.id)) {
        unknown++;
      }
    }
  }
  return (
    details: expected.difference(detailed).length,
    usage: expected.difference(measured).length + unknown,
  );
}

TracePreview _prepare(
  Thread thread,
  List<Json> events,
  Set<String> bills,
  bool failed,
  Iterable<String> secrets,
  String? requestId, {
  Json? previousTotals,
  bool includeHeader = true,
  String? timestamp,
}) {
  final records = _requests(events);
  final turns = thread.turns;
  final missing = _missingRecords(
    thread.id,
    turns,
    events,
    bills,
    records,
    requestId,
  );
  final at =
      timestamp ??
      events.firstOrNull?['timestamp'] as String? ??
      (turns.firstOrNull?.versions.first.time ?? thread.time)
          .toUtc()
          .toIso8601String();
  final id = rolloutId(thread.id);
  if (includeHeader && events.isEmpty) {
    events.add(
      event(
        'session_meta',
        {'id': id, 'timestamp': at, 'originator': 'luma'},
        at,
        {'sessionId': thread.id},
      ),
    );
  }
  final sums = previousTotals ?? <String, dynamic>{};
  final scrub = _Scrubber(secrets);
  final out = StringBuffer();
  final output = requestId == null
      ? _withHistory(events, turns, scrub)
      : events;
  for (final line in output) {
    accumulate(line, sums);
    out.writeln(jsonEncode(scrub.clean(line)));
  }
  final name = 'rollout-${at.substring(0, 19).replaceAll(':', '-')}-$id.jsonl';
  return TracePreview(
    {name: out.toString()},
    records.length,
    missing.details,
    missing.usage,
    records
        .where(
          (r) =>
              r['incomplete'] == true ||
              (r['tools'] as List?)?.any(
                    (t) => {'running', 'pending'}.contains(t['status']),
                  ) ==
                  true,
        )
        .length,
    failed,
  );
}
