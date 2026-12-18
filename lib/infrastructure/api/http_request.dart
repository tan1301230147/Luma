import 'dart:convert';
import 'dart:io';

import '../../data.dart';
import '../../meter.dart';
import '../../services/agent/problem.dart';
import 'native/anthropic.dart';
import 'native/gemini.dart';
import 'route.dart';

/// Fixed path and authorization are applied after the adapter has selected
/// the provider. Refuse redirects so credentials stay at that endpoint.
Future<HttpClientRequest> post(
  HttpClient client,
  Gateway g,
  String path,
) async {
  if (checkUrl(g.url) != null) throw const Problem('供应商地址无效');
  final route = ApiRoute(g);
  final req = await client.postUrl(Uri.parse('${cleanUrl(g.url)}$path'));
  req.followRedirects = false;
  req.headers.contentType = ContentType.json;
  req.headers.set('Accept', 'text/event-stream');
  if (g.key.isNotEmpty) req.headers.set(route.header, route.credential(g.key));
  if (g.protocol == 'anthropic') {
    req.headers.set('anthropic-version', '2023-06-01');
  }
  return req;
}

Future<HttpClientResponse> sendBody(
  HttpClientRequest request,
  Json body,
  Meter meter, {
  required bool test,
}) async {
  final g = meter.g;
  switch (g.protocol) {
    case 'anthropic':
      applyAnthropicOptions(body, g, test);
    case 'gemini':
      applyGeminiOptions(body, g, test);
    default:
      g.applyOptions(body, test: test);
  }
  for (final tool in body['tools'] ?? []) {
    if (tool['type'] == 'code_interpreter' &&
        (!g.responses ||
            !g.uses('code_interpreter') ||
            tool['container'] is! Map ||
            tool['container']['type'] != 'auto')) {
      throw const Problem(
        '代码解释器需要 Responses 协议和自动容器',
        code: 'code_interpreter',
      );
    }
  }
  final bytes = utf8.encode(jsonEncode(body));
  request.contentLength = bytes.length;
  request.add(bytes);
  final reply = await request.close();
  meter.status = reply.statusCode;
  meter.requestId =
      reply.headers['x-request-id']?.firstOrNull ??
      reply.headers['request-id']?.firstOrNull;
  return reply;
}
