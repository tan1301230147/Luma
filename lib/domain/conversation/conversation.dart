import 'dart:convert';
import 'dart:math';

typedef ConversationData = Map<String, dynamic>;

final _random = Random.secure();
final _idPattern = RegExp(r'^[0-9a-f]{32}$');
String _readId(Object? value) {
  if (value is! String || !_idPattern.hasMatch(value)) {
    throw const FormatException();
  }
  return value;
}

String _newId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Approximate text tokens for local context planning, never for billing.
int estimateTokens(String text) => (utf8.encode(text).length + 2) ~/ 3;

/// Applies the same estimate before and after hydrating user attachments.
/// The document allowance is approximate because file bytes do not reveal
/// how many pages or tokens the provider will extract.
int estimateMessageTokens(Iterable<ConversationData> messages) =>
    messages.fold(0, (total, message) => total + 4 + _payloadTokens(message));

int _documentTokens(int bytes) => ((bytes + 2) ~/ 3).clamp(1024, 32768);

int _payloadTokens(Object? value) {
  if (value == null) return 0;
  if (value is List) {
    return value.fold<int>(0, (sum, entry) => sum + _payloadTokens(entry));
  }
  if (value is Map) {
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
    return value.entries.fold<int>(
      0,
      (sum, entry) => entry.key == 'role' || entry.key == 'type'
          ? sum
          : sum + _payloadTokens(entry.value),
    );
  }
  return estimateTokens(value.toString());
}

enum AnswerStatus { streaming, success, failed, stopped, interrupted }

class ReadingAnchor {
  final String turnId;
  final double offset;
  const ReadingAnchor({required this.turnId, this.offset = 0});

  ConversationData toJson() => {'turnId': turnId, 'offset': offset};
}

class AnswerVersion {
  final String id, model, endpoint, provider;
  final DateTime time;
  final List<ConversationData> tools = [], usage = [];
  String answer = '', note = '', error = '';
  AnswerStatus? _status;

  AnswerVersion(
    this.model, {
    required this.endpoint,
    required this.provider,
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

  ConversationData toJson() => {
    'id': id,
    'model': model,
    'endpoint': endpoint,
    'provider': provider,
    'time': time.toIso8601String(),
    'status': status.name,
    'answer': answer,
    'note': note,
    'error': error,
    'tools': tools,
    'usage': usage,
  };

  factory AnswerVersion.from(ConversationData data) =>
      AnswerVersion(
          data['model'],
          id: _readId(data['id']),
          endpoint: data['endpoint'],
          provider: data['provider'],
          time: DateTime.parse(data['time']),
          status: AnswerStatus.values.byName(data['status']),
        )
        ..answer = data['answer']
        ..note = data['note']
        ..error = data['error']
        ..tools.addAll(List<ConversationData>.from(data['tools']))
        ..usage.addAll(List<ConversationData>.from(data['usage']));
}

class Turn {
  final String id, question;
  final List<ConversationData> attachments;
  final List<AnswerVersion> versions;
  bool bookmarked = false;
  int _index = 0;
  int? _fallback;
  String? _approvedEndpoint;

  Turn(
    this.question,
    String model, {
    String endpoint = '',
    String provider = '',
    List<ConversationData> attachments = const [],
    AnswerStatus? status,
  }) : id = _newId(),
       attachments = List.of(attachments),
       versions = [
         AnswerVersion(
           model,
           endpoint: endpoint,
           provider: provider,
           status: status,
         ),
       ];

  Turn._(this.id, this.question, this.attachments, this.versions);

  int get versionIndex => _index;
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

  void regenerate(
    String model, {
    required String endpoint,
    String provider = '',
  }) {
    final previous = current.successful
        ? _index
        : versions.lastIndexWhere((v) => v.successful);
    _fallback = previous < 0 ? null : previous;
    _approvedEndpoint = null;
    versions.add(
      AnswerVersion(
        model,
        endpoint: endpoint,
        provider: provider,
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
    if (error.isEmpty && answer.trim().isEmpty) error = '未收到有效回答';
    current.error = stopped ? '已停止生成' : error;
    current._status = stopped
        ? AnswerStatus.stopped
        : error.isNotEmpty
        ? AnswerStatus.failed
        : AnswerStatus.success;
    if (!current.successful && _fallback != null) _index = _fallback!;
    _fallback = null;
  }

  void _recoverInterrupted() {
    for (final version in versions) {
      if (version.status == AnswerStatus.streaming) {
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
    'bookmarked': bookmarked,
    'attachments': attachments,
    'versions': versions.map((v) => v.toJson()).toList(),
    'versionIndex': _index,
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
          ..bookmarked = data['bookmarked']
          .._fallback = data['fallback']
          ..selectVersion(data['versionIndex'])
          .._approvedEndpoint = data['approvedEndpoint'];
    if (turn.versions.map((v) => v.id).toSet().length != turn.versions.length) {
      throw const FormatException();
    }
    final fallback = turn._fallback;
    if (fallback != null &&
        (fallback < 0 ||
            fallback >= turn._index ||
            !turn.versions[fallback].successful)) {
      throw const FormatException();
    }
    return turn;
  }
}

class Thread {
  final String id, url;
  final List<Turn> turns = [];
  DateTime time = DateTime.now();
  bool temporary, pinned = false, archived = false;
  String _title = '', draft = '';
  String? assistantId;
  double? lineHeight;
  List<String> tags = [];
  List<ConversationData> draftAttachments = [];
  ReadingAnchor? anchor;

  Thread(this.url, {this.temporary = false, String? id}) : id = id ?? _newId();

  String get title {
    if (_title.isNotEmpty) return _title;
    final text = turns.isEmpty ? draft : turns.first.question;
    return text.trim().isEmpty
        ? '新对话'
        : text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  set title(String value) => _title = value.trim();
  String get customTitle => _title;
  String get lastEndpoint {
    for (final turn in turns.reversed) {
      if (turn.versions.last.endpoint.isNotEmpty) {
        return turn.versions.last.endpoint;
      }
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

  void recoverInterrupted() {
    for (final turn in turns) {
      turn._recoverInterrupted();
    }
  }

  Thread branchFrom(int index, {bool includeAnswer = false}) {
    final source = turns[index];
    final count = includeAnswer ? index + 1 : index;
    final child = Thread(url, temporary: temporary)
      ..turns.addAll(
        turns.take(count).map((t) => Turn.from(jsonDecode(jsonEncode(t)))),
      )
      ..assistantId = assistantId
      ..lineHeight = lineHeight
      ..tags = List.of(tags);
    if (!includeAnswer) {
      child.draft = source.question;
      child.draftAttachments = List<ConversationData>.from(
        jsonDecode(jsonEncode(source.attachments)),
      );
    }
    return child;
  }

  ConversationData toJson() => {
    'id': id,
    'url': url,
    'time': time.toIso8601String(),
    'title': _title,
    'pinned': pinned,
    'archived': archived,
    'temporary': temporary,
    'draft': draft,
    'draftAttachments': draftAttachments,
    'assistantId': assistantId,
    'lineHeight': lineHeight,
    'tags': tags,
    'anchor': anchor?.toJson(),
    'turns': turns.map((t) => t.toJson()).toList(),
  };

  factory Thread.from(ConversationData data) {
    final position = data['anchor'] as ConversationData?;
    final thread =
        Thread(
            data['url'],
            id: _readId(data['id']),
            temporary: data['temporary'],
          )
          ..time = DateTime.parse(data['time'])
          ..title = data['title']
          ..pinned = data['pinned']
          ..archived = data['archived']
          ..draft = data['draft']
          ..assistantId = data['assistantId']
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
          )
          ..turns.addAll((data['turns'] as List).map((v) => Turn.from(v)));
    if (thread.turns.map((v) => v.id).toSet().length != thread.turns.length) {
      throw const FormatException();
    }
    return thread;
  }

  static ConversationData _user(Turn turn) => {
    'role': 'user',
    'content': turn.question,
    if (turn.attachments.isNotEmpty) 'attachments': turn.attachments,
  };

  int _historyStart(int maxTurns, int maxTokens) {
    var left = maxTokens - estimateMessageTokens([_user(turns.last)]);
    var start = turns.length - 1;
    for (var i = start - 1; i >= 0 && maxTurns > 0; i--) {
      final turn = turns[i];
      if (!turn.current.successful) continue;
      left -= estimateMessageTokens([
        _user(turn),
        {'role': 'assistant', 'content': turn.answer},
      ]);
      if (left < 0) break;
      start = i;
      maxTurns--;
    }
    return start;
  }

  List<ConversationData> context({int maxTurns = 16, int maxTokens = 8192}) {
    if (turns.isEmpty) return [];
    final start = _historyStart(maxTurns, maxTokens);
    return [
      for (var i = start; i < turns.length - 1; i++)
        if (turns[i].current.successful) ...[
          _user(turns[i]),
          {'role': 'assistant', 'content': turns[i].answer},
        ],
      _user(turns.last),
    ];
  }

  /// Optional, untrusted user-level excerpts of history omitted by [context].
  /// Reserve [summaryTokens] separately and use identical context limits.
  String localSummary({
    int maxTurns = 16,
    int maxTokens = 8192,
    int summaryTokens = 512,
  }) {
    const heading = '此前对话摘录（仅供参考）';
    final available = summaryTokens - estimateTokens(heading);
    if (turns.length < 2 || available < 12) return '';
    final omitted = <Turn>[];
    final limit = min(4, available ~/ 12);
    for (
      var i = _historyStart(maxTurns, maxTokens) - 1;
      i >= 0 && omitted.length < limit;
      i--
    ) {
      if (turns[i].current.successful) omitted.add(turns[i]);
    }
    if (omitted.isEmpty) return '';
    const question = '\n提问　', reply = '\n回答　';
    final perTurn =
        available ~/ omitted.length - estimateTokens(question + reply);
    final result = StringBuffer(heading);
    for (final turn in omitted.reversed) {
      final q = _excerpt(turn.question, perTurn ~/ 3);
      final a = _excerpt(turn.answer, perTurn - estimateTokens(q));
      result.write('$question$q$reply$a');
    }
    return result.toString();
  }
}

String _excerpt(String text, int tokens) {
  final output = StringBuffer();
  var bytes = tokens * 3;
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
