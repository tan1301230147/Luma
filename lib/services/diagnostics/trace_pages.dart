part of 'trace_store.dart';

/// A turn is the smallest independent unit: references, retries and
/// continuations can point both ways within it. Keep only counters and a
/// fingerprint for revisiting a page, never the whole transcript.
final class TracePages {
  TracePages._(
    Thread thread,
    this._index,
    Iterable<RecordRow> rows,
    Iterable<String> secrets,
    this._failed,
  ) : _session = thread.id,
      _time = thread.time,
      _secrets = List.of(secrets) {
    final turns = thread.turns;
    if (turns is TurnPages) {
      for (final id in turns.ids) {
        final loaded = turns.loaded[id];
        _turns[id] = loaded == null ? () => turns.read(id) : () => loaded;
      }
    } else {
      for (final turn in turns) {
        _turns[turn.id] = () => turn;
      }
    }
    _ids = _turns.keys.toList();
    for (final row in rows) {
      if (row.sessionId != _session) continue;
      final key = _turns.containsKey(row.turnId) ? row.turnId : null;
      (_bills[key] ??= {}).add(row.id);
    }
  }

  final RolloutPages _index;
  final String _session;
  final DateTime _time;
  final bool _failed;
  final List<String> _secrets;
  final _turns = <String, Turn Function()>{};
  final _bills = <String?, Set<String>>{};
  late final List<String> _ids;
  final _totals = <Json>[{}];
  final _seen = <Digest>[];
  List<String> get damage => _index.damage;
  int get length => _ids.isEmpty ? 1 : _ids.length;

  Future<TracePreview> page(int n) async {
    RangeError.checkValidIndex(n, this, 'page', length);
    final id = _ids.isEmpty ? null : _ids[n];
    final thread = Thread('', id: _session)..time = _time;
    final raw = <Json>[];
    if (n == 0) raw.addAll(await _index.read(null));
    if (id != null) {
      thread.turns.add(_turns[id]!());
      raw.addAll(await _index.read(id));
    }
    final sums = {..._totals[n]};
    final preview = _prepare(
      thread,
      _diagnostics(raw),
      {if (n == 0) ...?_bills[null], if (id != null) ...?_bills[id]},
      _failed,
      _secrets,
      null,
      previousTotals: sums,
      includeHeader: n == 0,
      timestamp: _index.firstTimestamp,
    );
    final digest = sha256.convert(utf8.encode(preview.files.values.single));
    if (n == _seen.length) {
      _seen.add(digest);
      _totals.add(sums);
    } else if (_seen[n] != digest) {
      throw const FormatException('会话已更改，请重新打开');
    }
    return preview;
  }

  /// The platform picker requires bytes. Only materialize the complete
  /// sanitized snapshot after an explicit save.
  Future<TracePreview> collect() async {
    final body = StringBuffer();
    late String name;
    var requests = 0, missing = 0, usage = 0, incomplete = 0;
    for (var n = 0; n < length; n++) {
      final part = await page(n);
      if (n == 0) name = part.files.keys.single;
      body.write(part.files.values.single);
      requests += part.requests;
      missing += part.missing;
      usage += part.missingUsage;
      incomplete += part.incomplete;
    }
    return TracePreview(
      {name: body.toString()},
      requests,
      missing,
      usage,
      incomplete,
      _failed,
    );
  }
}
