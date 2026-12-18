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
const interpreterError = Problem(
  '代码解释器执行失败，请检查模型、容器和工具权限',
  code: 'code_interpreter',
);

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
Problem providerProblem(
  Object? error, {
  int? status,
  bool interpreter = false,
}) {
  final prefix = status == null ? '' : 'HTTP $status · ';
  if (const [401, 403, 404, 429].contains(status)) {
    return Problem(prefix + describe('HTTP $status'), code: 'http');
  }
  final details = error is Map ? error : const {};
  final code = details['code'] ?? details['type'];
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
        'context_length_exceeded',
        'insufficient_quota',
      }.contains(code)
      ? '$code · '
      : '';
  final text = error.toString().toLowerCase();
  final reason = finishProblem(code);
  if (reason != null) return reason;
  if (text.contains('code_interpreter') ||
      text.contains('code interpreter') ||
      (interpreter &&
          (text.contains('container') || text.contains('tools[')))) {
    return Problem(
      '$prefix$known$field供应商拒绝代码解释器，请检查模型、Responses 协议和容器权限，或关闭该工具后手动重试',
      code: 'code_interpreter',
    );
  }
  if (code == 'context_length_exceeded') {
    return Problem('$prefix$known超出模型上下文长度，请缩短输入', code: 'context_length');
  }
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
  final raw = utf8.decode(bytes, allowMalformed: true);
  Object? error = raw;
  try {
    final body = jsonDecode(raw);
    if (body is Map) error = body['error'] ?? body;
  } on FormatException {
    // Some compatible endpoints send text or HTML.
  }
  return providerProblem(
    error,
    status: response.statusCode,
    interpreter: g.uses('code_interpreter'),
  );
}
