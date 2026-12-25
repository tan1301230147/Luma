import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../data.dart';
import '../../meter.dart';
import '../../services/diagnostics/trace_store.dart';
import '../../services/agent/problem.dart';
import 'native/anthropic.dart';
import 'native/gemini.dart';
import 'route.dart';

/// Fixed path and authorization are applied after the adapter has selected
/// the provider. Refuse redirects so credentials stay at that endpoint.
Future<HttpClientRequest> post(
  HttpClient client,
  Gateway g,
  String path, {
  ApiRoute? binding,
}) async {
  if (checkUrl(g.url) != null) throw const Problem('供应商地址无效');
  final route = binding ?? ApiRoute(g);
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
      g.applyOptions(body, test: test, ask: meter.askPurpose != null);
  }
  // Only the app's random conversation IDs are eligible, never user text.
  final session = meter.sessionId;
  if (!test &&
      !meter.test &&
      meter.askPurpose == null &&
      g.protocol == 'responses' &&
      g.provider == 'OpenAI' &&
      session != null &&
      RegExp(r'^[0-9a-f]{32}$').hasMatch(session)) {
    final scope = jsonEncode([g.id, cleanUrl(g.url), g.model, session]);
    final key = sha256.convert(utf8.encode(scope)).toString().substring(0, 32);
    body['prompt_cache_key'] = 'luma-$key';
  }
  final bytes = utf8.encode(jsonEncode(body));
  final trace = RequestTrace.of(meter);
  trace?.sent(bytes, endpoint: request.uri);
  request.contentLength = bytes.length;
  request.add(bytes);
  final reply = await request.close();
  trace?.headers(reply.statusCode, reply.headers);
  meter.status = reply.statusCode;
  meter.requestId =
      reply.headers['x-request-id']?.firstOrNull ??
      reply.headers['request-id']?.firstOrNull;
  return reply;
}
