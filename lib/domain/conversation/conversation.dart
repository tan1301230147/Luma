import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'native_context.dart';

part 'context.dart';

typedef ConversationData = Map<String, dynamic>;

final _random = Random.secure();
final _idPattern = RegExp(r'^[0-9a-f]{32}$');
String _readId(Object? value) {
  if (value is! String || !_idPattern.hasMatch(value)) {
    throw const FormatException();
  }
  return value;
}

String _newId() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 0x40;
  bytes[8] = (bytes[8] & 63) | 0x80;
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Approximate text tokens for local context planning, never for billing.
int estimateTokens(String text) => (utf8.encode(text).length + 2) ~/ 3;

/// Applies the same estimate before and after hydrating user attachments.
/// The document allowance is approximate because file bytes do not reveal
/// how many pages or tokens the provider will extract.
int estimateMessageTokens(Iterable<ConversationData> messages) => messages.fold(
  0,
  (total, message) => _sum(total, _sum(4, _payloadTokens(message))),
);

const _maxTokens = 0x7fffffffffffffff;

int _sum(int a, int b) => b > _maxTokens - a ? _maxTokens : a + b;

int _documentTokens(int bytes) =>
    ((bytes.clamp(0, 98304) + 2) ~/ 3).clamp(1024, 32768);

int _payloadTokens(Object? value, {bool envelope = true}) {
  if (value == null) return 0;
  if (value is List) {
    return value.fold<int>(
      0,
      (sum, entry) => _sum(sum, _payloadTokens(entry, envelope: envelope)),
    );
  }
  if (value is Map) {
    if (envelope) {
      final size = value['size'];
      if (size is int && size >= 0) {
        switch (value['kind']) {
          case 'image':
            return 1536;
          case 'text':
            return size;
          case 'document':
            return _documentTokens(size);
        }
      }
      switch (value['type']) {
        case 'input_image':
        case 'image_url':
        case 'image':
          return 1536;
        case 'input_file':
        case 'file':
          final file = value['file'] is Map ? value['file'] as Map : value;
          final data = file['file_data'] ?? file['data'];
          return _documentTokens(data is String ? data.length * 3 ~/ 4 : 0);
      }
    }
    return value.entries.fold<int>(0, (sum, entry) {
      final key = entry.key;
      if (envelope &&
          (key == 'role' || key == 'type') &&
          entry.value is String) {
        return sum;
      }
      // Generic tool arguments, schemas and results are opaque data. Their
      // keys can be named "role", "type" or "size" without denoting a message.
      final parts = envelope && (key == 'attachments' || key == 'content');
      return _sum(sum, _payloadTokens(entry.value, envelope: parts));
    });
  }
  return estimateTokens(value.toString());
}

enum AnswerStatus { streaming, success, failed, stopped, interrupted }

const _partialStatuses = {
  AnswerStatus.failed,
  AnswerStatus.stopped,
  AnswerStatus.interrupted,
};

/// A continuation only appends text. Keep its UTF-16 boundary instead of
/// serializing a second copy of the answer.
class _Continuation {
  final int offset;
  final AnswerStatus status;
  final String error;
  int matched = 0;
  bool replayChecked = false;
  final DateTime? finishedAt;
  _Continuation(this.offset, this.status, this.error, this.finishedAt);

  ConversationData toJson() => {
    'offset': offset,
    if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
    'status': status.name,
    'error': error,
  };

  static _Continuation? read(Object? data, String answer, {int? before}) {
    if (data == null) return null;
    if (data is! ConversationData) throw const FormatException();
    final offset = data['offset'], error = data['error'];
    final status = _partialStatuses
        .where((state) => state.name == data['status'])
        .firstOrNull;
    if (offset is! int || status == null || error is! String) {
      throw const FormatException();
    }
    if (offset <= 0 ||
        offset > answer.length ||
        answer.substring(0, offset).trim().isEmpty) {
      throw const FormatException();
    }
    // Reject a boundary inside a UTF-16 surrogate pair.
    if (offset < answer.length &&
        (answer.codeUnitAt(offset - 1) & 0xfc00) == 0xd800 &&
        (answer.codeUnitAt(offset) & 0xfc00) == 0xdc00) {
      throw const FormatException();
    }
    if (before != null &&
        (offset >= before || answer.substring(offset, before).trim().isEmpty)) {
      throw const FormatException();
    }
    return _Continuation(offset, status, error, _finishedAt(data));
  }
}

class ReadingAnchor {
  final String turnId;
  final double offset;
  const ReadingAnchor({required this.turnId, this.offset = 0});

  ConversationData toJson() => {'turnId': turnId, 'offset': offset};
}

DateTime? _finishedAt(ConversationData data) {
  final value = data['finishedAt'];
  return value is String ? DateTime.tryParse(value) : null;
}

class AnswerVersion {
  final String id, model, endpoint, provider;
  final String? providerId, protocol;
  final bool? usedKey;
  final DateTime time;
  DateTime? finishedAt;
  final List<ConversationData> tools = [], usage = [], images = [];
  // Session-only, never serialized with a saved conversation.
  ({String id, String output})? initialClock;
  // Public display text per local request, separate from the assistant message.
  final reasoningSummaries = <String, String>{};
  String _answer = '', note = '', error = '';
  String? compacted;
  final _pendingText = StringBuffer();
  int? _cachedTokens;
  int get _answerTokens => _cachedTokens ??= estimateTokens(answer);
  String get answer {
    if (_pendingText.isNotEmpty) {
      _answer += _pendingText.toString();
      _pendingText.clear();
    }
    return _answer;
  }

  set answer(String text) {
    _pendingText.clear();
    _answer = text;
    _cachedTokens = null;
  }

  AnswerStatus? _status;
  _Continuation? _continuation, _undoContinuation;

  AnswerVersion(
    this.model, {
    required this.endpoint,
    required this.provider,
    this.providerId,
    this.protocol,
    this.usedKey,
    String? id,
    DateTime? time,
    AnswerStatus? status,
  }) : id = id ?? _newId(),
       time = time ?? DateTime.now(),
       _status = status;

  AnswerStatus get status =>
      _status ??
      (error.isNotEmpty
          ? AnswerStatus.failed
          : answer.isEmpty
          ? AnswerStatus.streaming
          : AnswerStatus.success);
  bool get successful =>
      status == AnswerStatus.success &&
      error.isEmpty &&
      answer.trim().isNotEmpty;

  // A full long replay can span frames. Keep a possible match out of the UI
  // until decided, but include unresolved text in every recovery snapshot.
  void appendText(String delta) {
    if (delta.isEmpty) return;
    _cachedTokens = null;
    final start = _continuation;
    if (start == null || start.replayChecked || start.offset < 16) {
      _pendingText.write(delta);
      return;
    }
    final remaining = start.offset - start.matched;
    if (delta.length < remaining && answer.startsWith(delta, start.matched)) {
      start.matched += delta.length;
      return;
    }
    start.replayChecked = true;
    if (delta.length >= remaining &&
        delta.startsWith(answer.substring(start.matched))) {
      _pendingText.write(delta.substring(remaining));
    } else {
      answer = _savedText + delta;
    }
    start.matched = 0;
  }

  String get _savedText {
    final matched = _continuation?.matched ?? 0;
    return matched == 0 ? answer : answer + answer.substring(0, matched);
  }

  String _finishText() {
    final previous = _continuation;
    if (previous == null) return answer.trim().isEmpty ? '未收到有效回答' : '';
    answer = _savedText;
    _continuation = null;
    if (answer.trimRight().length <= previous.offset) {
      answer = answer.substring(0, previous.offset);
      return '未收到新的续写内容';
    }
    _undoContinuation = previous;
    return '';
  }

  ConversationData toJson() => {
    'id': id,
    'model': model,
    'endpoint': endpoint,
    'provider': provider,
    if (providerId != null) 'providerId': providerId,
    if (protocol != null) 'protocol': protocol,
    if (usedKey != null) 'usedKey': usedKey,
    if (_continuation != null) 'continuation': _continuation!.toJson(),
    if (_undoContinuation != null)
      'undoContinuation': _undoContinuation!.toJson(),
    'time': time.toIso8601String(),
    if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
    'status': status.name,
    'answer': _savedText,
    'compacted': ?compacted,
    if (reasoningSummaries.isNotEmpty)
      'reasoningSummaries': Map.of(reasoningSummaries),
    'note': note,
    'error': error,
    if (images.isNotEmpty) 'images': images,
    'tools': tools,
    'usage': usage,
  };

  factory AnswerVersion.from(ConversationData data) {
    final version =
        AnswerVersion(
            data['model'],
            id: _readId(data['id']),
            endpoint: data['endpoint'],
            provider: data['provider'],
            providerId: data['providerId'],
            protocol: data['protocol'],
            usedKey: data['usedKey'],
            time: DateTime.parse(data['time']),
            status: AnswerStatus.values.byName(data['status']),
          )
          ..finishedAt = _finishedAt(data)
          ..answer = data['answer']
          ..compacted = data['compacted']
          ..reasoningSummaries.addAll(
            Map<String, String>.from(data['reasoningSummaries'] ?? const {}),
          )
          ..note = data['note']
          ..error = data['error']
          ..images.addAll(
            List<ConversationData>.from(data['images'] ?? const []),
          )
          ..tools.addAll(List<ConversationData>.from(data['tools']))
          ..usage.addAll(List<ConversationData>.from(data['usage']));
    version._continuation = _Continuation.read(
      data['continuation'],
      version.answer,
    );
    if (version._continuation != null &&
        version.status != AnswerStatus.streaming) {
      throw const FormatException();
    }
    version._undoContinuation = _Continuation.read(
      data['undoContinuation'],
      version.answer,
      before: version._continuation?.offset ?? version.answer.length,
    );
    return version;
  }
}

class Turn {
  final String id, question;
  late final int _questionTokens = estimateTokens(question);
  final List<ConversationData> attachments;
  final List<AnswerVersion> versions;
  int _index = 0;
  int? _fallback;
  int? _lastRequestIndex;
  String? _approvedEndpoint;

  Turn(
    this.question,
    String model, {
    String endpoint = '',
    String provider = '',
    String? providerId,
    String? protocol,
    bool? usedKey,
    List<ConversationData> attachments = const [],
    AnswerStatus? status,
  }) : id = _newId(),
       attachments = List.of(attachments),
       versions = [
         AnswerVersion(
           model,
           endpoint: endpoint,
           provider: provider,
           providerId: providerId,
           protocol: protocol,
           usedKey: usedKey,
           status: status,
         ),
       ];

  Turn._(this.id, this.question, this.attachments, this.versions);

  int get versionIndex => _index;
  int get lastRequestIndex => _lastRequestIndex ?? versions.length - 1;
  AnswerVersion get current => versions[_index];
  String get model => current.model;
  String get endpoint => current.endpoint;
  String get provider => current.provider;
  String get answer => current.answer;
  set answer(String value) => current.answer = value;
  String get note => current.note;
  set note(String value) => current.note = value;
  String get error => current.error;
  set error(String value) => current.error = value;
  List<ConversationData> get tools => current.tools;
  List<ConversationData> get usage => current.usage;
  AnswerStatus get status => current.status;
  bool get continuing => current._continuation != null;
  bool get canContinue =>
      _partialStatuses.contains(status) && answer.trim().isNotEmpty;
  bool get canUndoContinuation =>
      status != AnswerStatus.streaming && current._undoContinuation != null;

  void beginContinuation() {
    if (!canContinue) throw StateError('当前回答无法续写');
    _fallback = null;
    _approvedEndpoint = null;
    _lastRequestIndex = _index;
    current
      .._continuation = _Continuation(
        answer.length,
        status,
        error,
        current.finishedAt,
      )
      .._status = AnswerStatus.streaming
      ..error = '';
  }

  void undoContinuation() {
    if (!canUndoContinuation) return;
    final previous = current._undoContinuation!;
    current
      ..answer = answer.substring(0, previous.offset)
      ..finishedAt = previous.finishedAt
      .._status = previous.status
      ..error = previous.error
      .._undoContinuation = null;
  }

  void regenerate(
    String model, {
    required String endpoint,
    String provider = '',
    String? providerId,
    String? protocol,
    bool? usedKey,
  }) {
    final previous = current.successful
        ? _index
        : versions.lastIndexWhere((v) => v.successful);
    _fallback = previous < 0 ? null : previous;
    _approvedEndpoint = null;
    _lastRequestIndex = null;
    versions.add(
      AnswerVersion(
        model,
        endpoint: endpoint,
        provider: provider,
        providerId: providerId,
        protocol: protocol,
        usedKey: usedKey,
        status: AnswerStatus.streaming,
      ),
    );
    _index = versions.length - 1;
  }

  void selectVersion(int index) {
    RangeError.checkValidIndex(index, versions);
    if (_index != index) _approvedEndpoint = null;
    _index = index;
  }

  bool requiresConfirmation(String target) =>
      endpoint.isNotEmpty && endpoint != target && _approvedEndpoint != target;

  void finish({String error = '', bool stopped = false}) {
    final continuing = current._continuation != null;
    final textError = current._finishText();
    if (!continuing || textError.isEmpty) current.finishedAt = DateTime.now();
    if (error.isEmpty) error = textError;
    current.error = stopped ? '已停止生成' : error;
    current._status = stopped
        ? AnswerStatus.stopped
        : error.isNotEmpty
        ? AnswerStatus.failed
        : AnswerStatus.success;
    if (!current.successful && _fallback != null) _index = _fallback!;
    _fallback = null;
  }

  void recoverInterrupted() {
    for (final version in versions) {
      if (version.status == AnswerStatus.streaming) {
        version._finishText();
        version._status = AnswerStatus.interrupted;
        version.error = '上次生成已中断';
      }
    }
    if (status == AnswerStatus.interrupted && _fallback != null) {
      _index = _fallback!;
    }
    _fallback = null;
  }

  ConversationData toJson() => {
    'id': id,
    'question': question,
    'attachments': attachments,
    'versions': versions.map((v) => v.toJson()).toList(),
    'versionIndex': _index,
    if (_lastRequestIndex != null && _lastRequestIndex != versions.length - 1)
      'lastRequestIndex': _lastRequestIndex,
    'fallback': _fallback,
    'approvedEndpoint': _approvedEndpoint,
  };

  factory Turn.from(ConversationData data) {
    final turn =
        Turn._(
            _readId(data['id']),
            data['question'],
            List<ConversationData>.from(data['attachments']),
            (data['versions'] as List)
                .map((v) => AnswerVersion.from(v))
                .toList(),
          )
          .._fallback = data['fallback']
          .._lastRequestIndex = data['lastRequestIndex']
          ..selectVersion(data['versionIndex'])
          .._approvedEndpoint = data['approvedEndpoint'];
    if (turn.versions.map((v) => v.id).toSet().length != turn.versions.length) {
      throw const FormatException();
    }
    final last = turn.lastRequestIndex;
    if (last < 0 || last >= turn.versions.length) {
      throw const FormatException();
    }
    final fallback = turn._fallback;
    for (final (index, version) in turn.versions.indexed) {
      if (version._continuation != null &&
          (index != last || index != turn._index || fallback != null)) {
        throw const FormatException();
      }
    }
    if (fallback != null &&
        (fallback < 0 ||
            fallback >= turn._index ||
            !turn.versions[fallback].successful)) {
      throw const FormatException();
    }
    return turn;
  }
}

/// The reader fetches only pages that are accessed. Mutation and event
/// generation still operate on the same Turn objects as the chat view.
class TurnPages extends ListBase<Turn> {
  TurnPages(List<String> ids, this.read) : ids = List.of(ids);
  final List<String> ids;
  final Turn Function(String) read;
  final loaded = <String, Turn>{};
  @override
  int get length => ids.length;
  @override
  set length(int value) {
    if (value > length) throw UnsupportedError('请逐轮追加');
    for (final id in ids.skip(value)) {
      loaded.remove(id);
    }
    ids.length = value;
  }

  @override
  Turn operator [](int index) {
    final id = ids[index];
    return loaded.putIfAbsent(id, () => read(id));
  }

  @override
  void operator []=(int index, Turn turn) {
    ids[index] = turn.id;
    loaded[turn.id] = turn;
  }

  @override
  void add(Turn element) {
    ids.add(element.id);
    loaded[element.id] = element;
  }

  @override
  void addAll(Iterable<Turn> iterable) => iterable.forEach(add);
}

class Thread {
  final String id, url;
  List<Turn> _turns = [];
  List<Turn> get turns => _turns;
  ConversationData? _listing;
  ConversationData? get initialListing => _listing;
  void deferTurns(TurnPages pages, ConversationData listing) {
    _turns = pages;
    _listing = listing;
  }

  ConversationData? get listing {
    if (_turns case final TurnPages pages
        when pages.loaded.isEmpty && pages.isNotEmpty) {
      return _listing;
    }
    return null;
  }

  int indexOfTurn(String? id) {
    if (id == null) return -1;
    if (_turns case final TurnPages pages) return pages.ids.indexOf(id);
    return turns.indexWhere((turn) => turn.id == id);
  }

  DateTime time = DateTime.now();
  bool temporary, pinned = false, archived = false;
  late bool debugLogging = !temporary;
  String _title = '', draft = '';
  String? assistantId, forkedFrom;
  double? lineHeight;
  List<String> tags = [];
  List<ConversationData> draftAttachments = [];
  ReadingAnchor? anchor;

  Thread(this.url, {this.temporary = false, String? id}) : id = id ?? _newId();

  String get title {
    if (_title.isNotEmpty) return _title;
    if (turns case final TurnPages pages
        when pages.isNotEmpty && !pages.loaded.containsKey(pages.ids.first)) {
      if (_listing?['first'] case final String label) return label;
    }
    final text = turns.isEmpty ? draft : turns.first.question;
    return text.trim().isEmpty
        ? '新对话'
        : text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  set title(String value) => _title = value.trim();
  String get customTitle => _title;
  String get lastEndpoint {
    for (final turn in turns.reversed) {
      final endpoint = turn.versions[turn.lastRequestIndex].endpoint;
      if (endpoint.isNotEmpty) return endpoint;
    }
    return url;
  }

  /// A manually reselected historical answer may come from an endpoint
  /// different from both the last actual request and the new destination.
  bool requiresConfirmation(String endpoint) =>
      lastEndpoint != endpoint ||
      turns.any((turn) => turn.requiresConfirmation(endpoint));

  void confirmEndpoint(String endpoint) {
    for (final turn in turns) {
      turn._approvedEndpoint = turn.endpoint == endpoint ? null : endpoint;
    }
  }

  Thread branchFrom(int index) {
    RangeError.checkValidIndex(index, turns);
    final count = index + 1;
    final child = Thread(url, temporary: temporary)
      ..forkedFrom = id
      ..debugLogging = !temporary && debugLogging
      ..turns.addAll(
        turns.take(count).map((t) => Turn.from(jsonDecode(jsonEncode(t)))),
      )
      ..assistantId = assistantId
      ..lineHeight = lineHeight
      ..tags = List.of(tags);
    // Legacy answers have no request links. Keep their origin on the copy
    // so the branch can distinguish context from its own missing charges.
    for (final turn in child.turns) {
      for (final version in turn.versions) {
        if (version.usage.isEmpty) {
          version.usage.add({'sessionId': id, 'inherited': true});
        } else {
          for (final link in version.usage) {
            link['sessionId'] ??= id;
          }
        }
      }
    }
    return child;
  }

  ConversationData metadata() => {
    'id': id,
    'url': url,
    'time': time.toIso8601String(),
    'title': _title,
    'pinned': pinned,
    'archived': archived,
    'temporary': temporary,
    if (!temporary) 'debugLogging': debugLogging,
    'draft': draft,
    'draftAttachments': draftAttachments,
    'assistantId': assistantId,
    'forkedFrom': ?forkedFrom,
    'lineHeight': lineHeight,
    'tags': tags,
    'anchor': anchor?.toJson(),
  };

  void revert({required String beforeTurnId}) {
    final boundary = indexOfTurn(beforeTurnId);
    if (temporary ||
        boundary < 0 ||
        turns.any((t) => t.status == AnswerStatus.streaming)) {
      throw StateError('无法回退当前会话');
    }
    turns.length = boundary;
    if (indexOfTurn(anchor?.turnId) < 0) anchor = null;
  }

  factory Thread.fromMetadata(ConversationData data) {
    final position = data['anchor'] as ConversationData?;
    final thread =
        Thread(
            data['url'],
            id: _readId(data['id']),
            temporary: data['temporary'],
          )
          ..time = DateTime.parse(data['time'])
          ..debugLogging = data['debugLogging']
          ..title = data['title']
          ..pinned = data['pinned']
          ..archived = data['archived']
          ..draft = data['draft']
          ..assistantId = data['assistantId']
          ..forkedFrom = data['forkedFrom']
          ..lineHeight = (data['lineHeight'] as num?)?.toDouble()
          ..tags = List<String>.from(data['tags'])
          ..anchor = position == null
              ? null
              : ReadingAnchor(
                  turnId: position['turnId'],
                  offset: (position['offset'] as num).toDouble(),
                )
          ..draftAttachments = List<ConversationData>.from(
            data['draftAttachments'],
          );
    return thread;
  }

  List<ConversationData> context({int maxTurns = 16, int maxTokens = 8192}) {
    if (turns.isEmpty) return [];
    return _planLast(maxTurns, maxTokens, 0).messages;
  }

  /// Excerpts of omitted successful history, with a separate caller budget.
  String localSummary({
    int maxTurns = 16,
    int maxTokens = 8192,
    int summaryTokens = 512,
  }) {
    if (turns.length < 2 || summaryTokens <= 0) return '';
    return _planLast(maxTurns, maxTokens, summaryTokens).summary;
  }

  _Selection _planLast(int maxTurns, int maxTokens, int summaryTokens) =>
      _selectHistory(
        turns,
        turns.length - 1,
        turns.last.question,
        turns.last.attachments,
        maxTurns,
        maxTokens,
        0,
        summaryTokens,
      );
}

String _excerpt(String text, int tokens) {
  final output = StringBuffer();
  var bytes = min(tokens, text.length) * 3;
  for (final rune in text.runes) {
    bytes -= rune <= 0x7f
        ? 1
        : rune <= 0x7ff
        ? 2
        : rune <= 0xffff
        ? 3
        : 4;
    if (bytes < 0) break;
    output.writeCharCode(rune);
  }
  return output.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}
