import 'dart:convert';
import 'dart:io';

import '../../data.dart';
import '../../meter.dart';

/// Messages are suitable for display and persistence. Provider text is untrusted.
class Problem implements Exception {
  final String message, code;
  const Problem(this.message, {this.code = 'request'});
  @override
  String toString() => message;
}

class ConnectionProblem extends Problem {
  final bool streaming;
  final int? retryAfter;
  const ConnectionProblem(
    super.message, {
    this.streaming = false,
    this.retryAfter,
    super.code = 'connection',
  });
}

int? retryDelay(String? header) {
  if (header == null) return null;
  final seconds = int.tryParse(header);
  if (seconds != null) return seconds >= 0 ? seconds : null;
  try {
    return (HttpDate.parse(header).difference(DateTime.now()).inMilliseconds /
            1000)
        .ceil();
  } on Exception {
    return null;
  }
}

String describe(Object error) {
  if (error is BudgetExceeded) return error.message;
  if (error is Problem) return error.message;
  final msg = error.toString().toLowerCase();
  if (msg.contains('401') ||
      msg.contains('403') ||
      msg.contains('unauthor') ||
      msg.contains('api key')) {
    return '鉴权失败，请检查 API Key 和访问权限';
  }
  if (msg.contains('429')) return '请求受限，请检查额度或稍后重试';
  if (msg.contains('404')) return '找不到接口，请核对供应商路径、协议与模型 ID';
  if (msg.contains('timeout') || msg.contains('timed out')) {
    return '等待回复超时，请检查网络后重试';
  }
  if (msg.contains('400') || msg.contains('422')) return '供应商拒绝请求，请核对模型或尝试关闭工具';
  return '请求未完成，请检查供应商、网络与流式协议';
}

const incomplete = Problem('回复未完成，已保留收到的内容', code: 'incomplete');
Problem? finishProblem(Object? reason) => switch (reason) {
  'max_output_tokens' ||
  'max_tokens' ||
  'length' => const Problem('已达到输出长度上限，回复未完成。可调高输出上限或继续生成', code: 'length'),
  'content-filter' ||
  'content_filter' ||
  'safety' => const Problem('供应商的内容过滤已中止回复', code: 'content_filter'),
  'incomplete' || 'cancelled' || 'canceled' => incomplete,
  'error' || 'failed' => const Problem('供应商未能完成回复', code: 'provider'),
  _ => null,
};

/// Never echo message, request body, URLs or unrecognized provider fields.
Problem providerProblem(Object? error, {int? status}) {
  final prefix = status == null ? '' : 'HTTP $status · ';
  final details = error is Map ? error : const {};
  final code = details['code'] ?? details['type'];
  if (status == 429 &&
      (const {
            'insufficient_quota',
            'billing_hard_limit_reached',
            'quota_exceeded',
            'insufficient_balance',
            'credit_balance_too_low',
          }.contains(code) ||
          RegExp(
            r'insufficient.quota|exceeded your current quota|insufficient.balance|credit balance|余额不足|额度耗尽',
            caseSensitive: false,
          ).hasMatch('${details['message'] ?? error}'))) {
    return Problem('$prefix供应商账户额度不足', code: 'quota');
  }
  if (status == 413 ||
      code == 'image_too_large' ||
      code == 'request_too_large') {
    return Problem('$prefix请求内容过大，请减少附件或缩小图片后重试', code: 'size');
  }
  if (code == 'context_length_exceeded') {
    return Problem(
      '${prefix}context_length_exceeded · 超出模型上下文长度，请缩短输入',
      code: 'context_length',
    );
  }
  // Some compatible endpoints return plain text. Do not treat truncated
  // JSON, HTML, or nested values as the provider's error message.
  final messageText = error is String && !RegExp(r'^\s*[{\[<]').hasMatch(error)
      ? error
      : details['message'];
  if (messageText is String) {
    final rejected = RegExp(
      r'unsupported tool type:\s*([a-z_]+)\b',
      caseSensitive: false,
    ).firstMatch(messageText)?.group(1)?.toLowerCase();
    if (rejected != null &&
        const {'web_search', 'tool_search', 'function'}.contains(rejected)) {
      return Problem(
        '$prefix供应商不支持「${toolLabels[rejected]}」，请在模型的 API 工具中关闭后重试',
        code: rejected,
      );
    }
  }
  if (const [401, 403, 404, 429].contains(status)) {
    return Problem(prefix + describe('HTTP $status'), code: 'http');
  }
  final param = details['param'];
  final field =
      param is String &&
          RegExp(
            r'^tools(?:\[\d{1,3}\]|\.\d{1,3})?(?:\.(?:type|container(?:\.type)?|name))?$',
          ).hasMatch(param)
      ? '$param · '
      : '';
  final known =
      const {
        'invalid_request_error',
        'unsupported_value',
        'invalid_value',
        'invalid_type',
        'unknown_parameter',
        'unsupported_parameter',
        'model_not_found',
        'server_error',
        'rate_limit_exceeded',
        'insufficient_quota',
      }.contains(code)
      ? '$code · '
      : '';
  final reason = finishProblem(code);
  if (reason != null) return reason;
  final message = status == null ? '供应商未能完成回复' : describe('HTTP $status');
  return Problem(
    '$prefix$known$field$message',
    code: status == null ? 'provider' : 'http',
  );
}

/// Inspect a bounded prefix of an error body only. A broken error stream
/// must not obscure the HTTP status or result in a second network request.
Future<Problem> httpProblem(HttpClientResponse response, Gateway g) async {
  final bytes = <int>[];
  try {
    await for (final chunk in response.timeout(const Duration(seconds: 5))) {
      bytes.addAll(chunk.take(16384 - bytes.length));
      if (bytes.length >= 16384) break;
    }
  } on Exception {
    // Status and any already received diagnostic remain usable.
  }
  return httpProblemText(
    utf8.decode(bytes, allowMalformed: true),
    response.statusCode,
    g,
  );
}

Problem httpProblemText(String raw, int status, Gateway g) {
  Object? error = raw;
  try {
    final body = jsonDecode(raw);
    if (body is Map) error = body['error'] ?? body;
  } on FormatException {
    // Some compatible endpoints send text or HTML.
  }
  return providerProblem(error, status: status);
}
