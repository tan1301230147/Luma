import 'dart:convert';

typedef _Object = Map<String, dynamic>;

/// Inputs are already scrubbed. Never use this view to settle a bill.
Map<String, dynamic> providerResponse(
  Object? response,
  Object? events, [
  Object? billing,
]) {
  final frames = events is List ? events.whereType<Map>() : const <Map>[];
  Object? body;
  final streams = <int, StringBuffer>{};
  final usage = <String, dynamic>{};
  void add(Object? text, [Object? index]) {
    if (text is String && text.isNotEmpty) {
      (streams[index is int ? index : 0] ??= StringBuffer()).write(text);
    }
  }

  void merge(Object? fields) {
    if (fields is _Object) usage.addAll(fields);
  }

  void parts(Object? content, [Object? index]) {
    if (content is! List) return;
    for (final part in content.whereType<Map>()) {
      if (part['thought'] != true) add(part['text'], index);
    }
  }

  void read(Map data, [Object? event]) {
    final type = data['type'] ?? event;
    if (data['response'] case final Map result) {
      if (const {
        'response.completed',
        'response.failed',
        'response.incomplete',
        'response.done',
      }.contains(type)) {
        body = result;
        merge(result['usage']);
        if (result['output'] case final List output) {
          final previous = streams.remove(0);
          for (final item in output.whereType<Map>()) {
            parts(item['content']);
          }
          if (previous != null) streams.putIfAbsent(0, () => previous);
        }
      }
    }
    if (data['error'] != null || type == 'error') body = data;
    if (type == 'response.output_text.delta') add(data['delta']);
    if (data['message'] case final Map message) merge(message['usage']);
    if (data['delta'] case {'text': final String text}) add(text);
    if (data['content_block'] case {'text': final String text}) add(text);
    parts(data['content']);
    if (data['choices'] case final List choices) {
      for (final choice in choices.whereType<Map>()) {
        final message = choice['delta'] ?? choice['message'];
        if (message is Map) add(message['content'], choice['index']);
      }
    }
    if (data['candidates'] case final List candidates) {
      for (final candidate in candidates.whereType<Map>()) {
        if (candidate['content'] case final Map content) {
          parts(content['parts'], candidate['index']);
        }
      }
    }
    merge(data['usage']);
    merge(data['usageMetadata']);
  }

  if (frames.isEmpty && response is String && response.isNotEmpty) {
    try {
      body = jsonDecode(response);
    } on FormatException {
      body = response;
    }
    if (body case final Map data) {
      if (data['output'] case final List output) {
        for (final item in output.whereType<Map>()) {
          parts(item['content']);
        }
      }
      read(data);
    }
  }
  for (final frame in frames) {
    if (frame['data'] case final Map data) read(data, frame['event']);
  }
  return {
    'stream': frames.isNotEmpty,
    if (streams.containsKey(0)) 'text': streams[0].toString(),
    if (streams.keys.any((i) => i != 0))
      'alternatives': {
        for (final i in streams.keys)
          if (i != 0) '$i': streams[i].toString(),
      },
    if (billing is Map)
      'tokens': {
        for (final key in [
          'in',
          'fresh',
          'cache',
          'write',
          'toolInput',
          'toolCache',
          'instructionInput',
          'instructionCache',
          'out',
          'reasoningTokens',
          'total',
        ])
          if (billing[key] is int) key: billing[key],
      },
    'cache': ?_cache(usage),
    if (body == null && usage.isNotEmpty) 'usage': usage,
    'body': ?body,
  };
}

_Object? _cache(_Object usage) {
  if (usage case {
    'input_tokens_details': {'cached_tokens': final int reported},
    'attribution': {
      'items': final Map items,
      'request_fields': final Map fields,
    },
  }) {
    var sum = 0;
    for (final group in [items, fields]) {
      for (final entry in group.values) {
        if (entry case {'cached_tokens': final int cached} when cached >= 0) {
          sum += cached;
        } else {
          return null;
        }
      }
    }
    return {
      'reported': reported,
      'attributed': sum,
      'difference': sum - reported,
    };
  }
  return null;
}
