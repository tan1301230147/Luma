import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'data.dart';
import 'meter.dart';

/// AIMux exposes the parsed stream but not the HTTP status of successful calls.
/// Bind a short-lived loopback adapter to this turn only. The actual API key
/// never goes to the listener. Only the fixed upstream path may be contacted.
class Transport {
  final Gateway gateway;
  final HttpServer server;
  final String token;
  static final HttpClient _pool = HttpClient()
    ..connectionTimeout = const Duration(seconds: 18)
    ..idleTimeout = const Duration(seconds: 30);
  Meter? next;
  HttpClientRequest? current;
  bool closed = false;
  String get url => 'http://127.0.0.1:${server.port}/v1';
  Transport._(this.gateway, this.server, this.token);
  static Future<Transport> open(Gateway g) async {
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final t = Transport._(g, server, token);
    server.listen(t._handle, onError: (Object _) {});
    return t;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final m = next;
    final path = gateway.responses ? '/responses' : '/chat/completions';
    if (closed ||
        m == null ||
        req.method != 'POST' ||
        req.uri.path != '/v1$path' ||
        req.headers[HttpHeaders.authorizationHeader]?.singleOrNull !=
            'Bearer $token') {
      res.statusCode = 403;
      await res.close();
      return;
    }
    next = null;
    try {
      final bytes = await req.fold<List<int>>([], (a, b) => a..addAll(b));
      if (closed) return;
      final target = Uri.parse('${gateway.url}$path');
      final request = await _pool.postUrl(target);
      if (closed) {
        request.abort();
        return;
      }
      current = request;
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'text/event-stream');
      if (gateway.key.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer ${gateway.key}');
      }
      if (gateway.effort == 'default') {
        request.contentLength = bytes.length;
        request.add(bytes);
      } else {
        final body = jsonDecode(utf8.decode(bytes)) as Json;
        if (gateway.responses) {
          body['reasoning'] = {'effort': gateway.effort};
        } else {
          body['reasoning_effort'] = gateway.effort;
        }
        final payload = utf8.encode(jsonEncode(body));
        request.contentLength = payload.length;
        request.add(payload);
      }
      final reply = await request.close();
      m.status = reply.statusCode;
      m.requestId =
          reply.headers['x-request-id']?.firstOrNull ??
          reply.headers['request-id']?.firstOrNull;
      res.statusCode = reply.statusCode;
      res.headers.contentType =
          reply.headers.contentType ?? ContentType('text', 'event-stream');
      res.bufferOutput = false;
      // Preserve absence of fields that SDK normalization otherwise fills with zero.
      final observer = const Utf8Decoder(allowMalformed: true)
          .startChunkedConversion(
            const LineSplitter().startChunkedConversion(_Lines(m)),
          );
      try {
        await res.addStream(
          reply.map((chunk) {
            observer.add(chunk);
            return chunk;
          }),
        );
      } finally {
        observer.close();
      }
    } catch (_) {
      try {
        res.statusCode = 502;
      } catch (_) {}
    } finally {
      try {
        await res.close();
      } catch (_) {}
      current = null;
    }
  }

  Future<void> close() async {
    closed = true;
    current?.abort();
    await server.close(force: true);
  }
}

class _Lines implements Sink<String> {
  final Meter meter;
  _Lines(this.meter);
  @override
  void close() {}
  @override
  void add(String line) {
    if (!line.startsWith('data:') || !line.contains('"usage"')) return;
    try {
      final value = jsonDecode(line.substring(5));
      final usage = value['usage'] ?? value['response']?['usage'];
      if (usage is Map && usage.isNotEmpty) {
        meter.raw(usage);
      }
    } catch (_) {
      /* Ignore malformed or partial metadata. AIMux owns SSE parsing. */
    }
  }
}
