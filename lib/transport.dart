import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'data.dart';
import 'infrastructure/api/http_request.dart';
import 'infrastructure/api/native/anthropic.dart';
import 'infrastructure/api/native/gemini.dart';
import 'infrastructure/api/route.dart';
import 'infrastructure/api/replay.dart';
import 'meter.dart';
import 'services/agent/activity.dart';
import 'services/agent/problem.dart';
import 'services/agent/stream.dart';

/// AIMux exposes the parsed stream but not the HTTP status of successful calls.
/// Bind a short-lived loopback adapter to this turn only. The actual API key
/// never goes to the listener. Only the fixed upstream path may be contacted.
class Transport {
  final Gateway gateway;
  final ApiRoute route;
  late final _replay = ProviderReplay(gateway);
  Iterable<Json> get replayContext => _replay.extraPrompt;
  final HttpServer server;
  final String token;
  final void Function(String)? note;
  static final HttpClient _pool = HttpClient()
    ..connectionTimeout = const Duration(seconds: 18)
    ..idleTimeout = const Duration(seconds: 30);
  Meter? next;
  StreamState? _pending;
  bool? _test;
  void begin(StreamState state, {required bool test}) {
    _test = test;
    _pending = state;
    next = state.meter;
  }

  HttpClientRequest? current;
  bool closed = false;
  String get url => 'http://127.0.0.1:${server.port}/v1';
  Transport._(this.gateway, this.server, this.token, this.note, this.route);
  static Future<Transport> open(
    Gateway g, {
    void Function(String)? note,
  }) async {
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final route = ApiRoute(g);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final t = Transport._(g, server, token, note, route);
    server.listen(t._handle, onError: (Object _) {});
    return t;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final m = next;
    final path = route.path;
    if (closed ||
        m == null ||
        req.method != 'POST' ||
        req.uri.toString() != '/v1$path' ||
        req.headers[route.header]?.singleOrNull != route.credential(token)) {
      res.statusCode = 403;
      await res.close();
      return;
    }
    next = null;
    final state = _pending ?? StreamState(m, ToolActivity(note ?? (_) {}), 0);
    final test = _test ?? m.test;
    _test = null;
    _pending = null;
    try {
      // Keep large base64 attachments out of growable boxed integer lists.
      final body =
          await utf8.decoder.bind(req).transform(json.decoder).single as Json;
      if (!test) _replay.apply(body);
      if (closed) return;
      final request = await post(_pool, gateway, path);
      if (closed) {
        request.abort();
        return;
      }
      current = request;
      final reply = await sendBody(request, body, m, test: test);
      res.statusCode = reply.statusCode;
      if (reply.statusCode < 200 || reply.statusCode >= 300) {
        final problem = state.failure = await httpProblem(reply, gateway);
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'error': {'message': problem.message},
          }),
        );
        return;
      }
      res.headers.contentType =
          reply.headers.contentType ?? ContentType('text', 'event-stream');
      res.bufferOutput = false;
      // Preserve absence of fields that SDK normalization otherwise fills with zero.
      final observer = const Utf8Decoder(allowMalformed: true)
          .startChunkedConversion(
            const LineSplitter().startChunkedConversion(_Lines(state, _replay)),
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
    } catch (error) {
      if (error is Problem) state.failure = error;
      current?.abort();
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

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    closed = true;
    current?.abort();
    await server.close(force: true);
  }
}

class _Lines implements Sink<String> {
  final StreamState state;
  final ProviderReplay replay;
  _Lines(this.state, this.replay);
  @override
  void close() {}
  @override
  void add(String line) {
    if (!line.startsWith('data:')) return;
    final data = line.substring(5).trim();
    if (data == '[DONE]') {
      state.ended = true;
      return;
    }
    try {
      final value = jsonDecode(data);
      if (value is! Json) return;
      switch (state.meter.g.protocol) {
        case 'gemini':
          observeGeminiEvent(value, state);
        case 'anthropic':
          observeAnthropicEvent(value, state);
        default:
          replay.observe(value);
          state.observe(value);
      }
    } on FormatException {
      // AIMux owns content decoding. Never override an observed terminal failure.
    }
  }
}
