import '../../data.dart';
import '../../services/agent/problem.dart';

/// The loopback accepts just the protocol and model selected for this run.
/// Both upstream and local paths are derived here, never from incoming data.
class ApiRoute {
  final String package, method, path, header;
  const ApiRoute._(
    this.package,
    this.method,
    this.path, [
    this.header = 'authorization',
  ]);

  factory ApiRoute(Gateway gateway) {
    switch (gateway.protocol) {
      case 'anthropic':
        return const ApiRoute._(
          'anthropic',
          'messages',
          '/messages',
          'x-api-key',
        );
      case 'gemini':
        final model = gateway.model.replaceFirst(RegExp(r'^models/'), '');
        if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$').hasMatch(model)) {
          throw const Problem('请检查 Gemini 模型 ID', code: 'model');
        }
        return ApiRoute._(
          'google',
          'languageModel',
          '/models/$model:streamGenerateContent?alt=sse',
          'x-goog-api-key',
        );
      case 'responses':
        return const ApiRoute._('openai', 'responses', '/responses');
      case 'chat':
        return const ApiRoute._(
          'openai_compatible',
          'chat',
          '/chat/completions',
        );
      default:
        throw const Problem('不支持当前协议', code: 'protocol');
    }
  }

  String credential(String key) =>
      header == 'authorization' ? 'Bearer $key' : key;
}
