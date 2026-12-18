import '../../../data.dart';
import '../../../services/agent/problem.dart';
import '../../../services/agent/stream.dart';

/// AIMux owns the request schema and routing. Modify only the optional model
/// settings omitted by the SDK, leaving conversation parts untouched.
void applyGeminiOptions(Json body, Gateway g, bool test) {
  final level = g.effort;
  body['generationConfig'] = {
    ...?body['generationConfig'] as Map?,
    'maxOutputTokens': g.outputBudget,
    if (level.isNotEmpty)
      'thinkingConfig': {'thinkingLevel': level.toUpperCase()},
  };
  if (test) {
    body.remove('tools');
    body.remove('toolConfig');
    return;
  }
  const options = {
    'web_search': 'googleSearch',
    'web_fetch': 'urlContext',
    'code_interpreter': 'codeExecution',
  };
  final tools = <Json>[...?(body['tools'] as List?)?.whereType<Json>()];
  var hosted = false;
  for (final option in options.entries) {
    if (g.uses(option.key)) {
      hosted = true;
      if (!tools.any((t) => t.containsKey(option.value))) {
        tools.add({option.value: <String, dynamic>{}});
      }
    }
  }
  if (tools.isNotEmpty) body['tools'] = tools;
  if (hosted && tools.any((t) => t.containsKey('functionDeclarations'))) {
    body['toolConfig'] = {
      ...?body['toolConfig'] as Map?,
      'includeServerSideToolInvocations': true,
    };
  }
}

void _meter(StreamState stream, Json event) {
  final meter = stream.meter;
  final usageCounts = stream.geminiUsage;
  if (event['responseId'] is String) meter.responseId = event['responseId'];
  if (event['modelVersion'] is String) {
    meter.returnedModel = event['modelVersion'];
  }
  final usage = event['usageMetadata'];
  if (usage is! Json) return;
  for (final key in const [
    'promptTokenCount',
    'cachedContentTokenCount',
    'toolUsePromptTokenCount',
    'candidatesTokenCount',
    'thoughtsTokenCount',
    'totalTokenCount',
  ]) {
    final value = meter.count(usage[key]);
    if (value != null) usageCounts[key] = value;
  }
  final prompt = usageCounts['promptTokenCount'];
  final candidates = usageCounts['candidatesTokenCount'];
  final thoughts = usageCounts['thoughtsTokenCount'];
  // The prompt includes cached tokens. Tool-use prompts and thoughts are
  // distinct counters. Each event is a cumulative snapshot, not a delta.
  meter.raw({
    'cost_usd': ?usage['cost_usd'],
    if (prompt != null)
      'input_tokens': prompt + (usageCounts['toolUsePromptTokenCount'] ?? 0),
    if (candidates != null || thoughts != null)
      'output_tokens': (candidates ?? 0) + (thoughts ?? 0),
    'cache_read_input_tokens': ?usageCounts['cachedContentTokenCount'],
    'total_tokens': ?usageCounts['totalTokenCount'],
  });
}

/// The SDK owns generated text, function calls and signatures. Only retain
/// counters, terminal status and activity metadata for this request.
void observeGeminiEvent(Json event, StreamState stream) {
  _meter(stream, event);
  final error = event['error'];
  if (error != null) {
    final code = error is Json ? error['code'] : null;
    stream.failure ??= providerProblem(
      error,
      status: code is int && code >= 400 && code < 600 ? code : null,
    );
    stream.ended = true;
    return;
  }
  final feedback = event['promptFeedback'];
  if (feedback is Json &&
      feedback['blockReason'] != null &&
      feedback['blockReason'] != 'BLOCK_REASON_UNSPECIFIED') {
    stream.failure ??= finishProblem('safety');
    stream.ended = true;
    return;
  }
  final candidates = event['candidates'];
  if (candidates is! List) return;
  final candidate = candidates
      .whereType<Json>()
      .where((c) => (c['index'] ?? 0) == 0)
      .firstOrNull;
  if (candidate == null) return;
  final content = candidate['content'];
  final parts = content is Json ? content['parts'] : null;
  if (parts is List && !stream.ended) {
    for (final part in parts.whereType<Json>()) {
      _hosted(stream, part);
    }
  }
  _sources(stream, candidate);
  final reason = candidate['finishReason'];
  if (reason == null || reason == '' || reason == 'FINISH_REASON_UNSPECIFIED') {
    return;
  }
  stream.ended = true;
  stream.failure ??= switch (reason) {
    'STOP' => null,
    'MAX_TOKENS' || 'CONTINUATION' => finishProblem('length'),
    'SAFETY' ||
    'BLOCKLIST' ||
    'RECITATION' ||
    'PROHIBITED_CONTENT' ||
    'SPII' ||
    'IMAGE_SAFETY' ||
    'IMAGE_PROHIBITED_CONTENT' ||
    'IMAGE_RECITATION' => finishProblem('safety'),
    'MALFORMED_FUNCTION_CALL' ||
    'UNEXPECTED_TOOL_CALL' ||
    'TOO_MANY_TOOL_CALLS' ||
    'MISSING_THOUGHT_SIGNATURE' => const Problem(
      'Gemini 工具调用未完成，请检查模型、工具选项和请求格式',
      code: 'tool',
    ),
    _ => incomplete,
  };
}

void _hosted(StreamState stream, Json part) {
  final code = part['executableCode'] ?? part['codeExecutionResult'];
  if (code is Json) {
    final done = part['codeExecutionResult'] != null;
    final failed = done && code['outcome'] != 'OUTCOME_OK';
    stream.activity.update(
      '${stream.step}:code:${code['id'] ?? stream.geminiCodeIndex}',
      'code_interpreter',
      failed
          ? 'failed'
          : done
          ? 'completed'
          : 'running',
      error: failed ? interpreterError.message : null,
    );
    if (done) stream.geminiCodeIndex++;
    if (failed) stream.failure ??= interpreterError;
  }
  final tool = part['toolCall'] ?? part['toolResponse'];
  if (tool is! Json) return;
  final type = switch (tool['toolType']) {
    'GOOGLE_SEARCH_WEB' || 'GOOGLE_SEARCH_IMAGE' => 'web_search',
    'URL_CONTEXT' => 'web_fetch',
    _ => null,
  };
  if (type != null) {
    stream.activity.update(
      '${stream.step}:$type',
      type,
      part['toolResponse'] == null ? 'running' : 'completed',
    );
  }
}

void _sources(StreamState stream, Json candidate) {
  final grounding = candidate['groundingMetadata'];
  final citations = candidate['citationMetadata'];
  final chunks = grounding is Json ? grounding['groundingChunks'] : null;
  final queries = grounding is Json ? grounding['webSearchQueries'] : null;
  final cited = citations is Json ? citations['citationSources'] : null;
  final sources = [
    if (chunks is List)
      for (final c in chunks.whereType<Json>())
        if (c['web'] is Json)
          {'url': c['web']['uri'], 'title': c['web']['title']},
    if (cited is List)
      for (final c in cited.whereType<Json>())
        {'url': c['uri'], 'title': c['title']},
  ];
  if (sources.isNotEmpty || queries is List && queries.isNotEmpty) {
    stream.activity.update(
      '${stream.step}:web_search',
      'web_search',
      'completed',
      sources: sources,
      query: queries is List ? queries.whereType<String>().join(' · ') : null,
    );
  }
  final context = candidate['urlContextMetadata'];
  final urls = context is Json ? context['urlMetadata'] : null;
  if (urls is List && urls.isNotEmpty) {
    final fetched = [
      for (final link in urls.whereType<Json>())
        if (link['urlRetrievalStatus'] == 'URL_RETRIEVAL_STATUS_SUCCESS')
          link['retrievedUrl'],
    ];
    stream.activity.update(
      '${stream.step}:web_fetch',
      'web_fetch',
      fetched.isEmpty ? 'failed' : 'completed',
      sources: fetched,
      error: fetched.isEmpty ? '网页读取失败' : null,
    );
  }
}
