import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'data.dart';
import 'infrastructure/api/http_request.dart';
import 'infrastructure/api/native_exchange.dart';
import 'infrastructure/api/native/anthropic.dart';
import 'infrastructure/api/native/gemini.dart';
import 'infrastructure/api/route.dart';
import 'infrastructure/api/replay.dart';
import 'meter.dart';
import 'services/agent/activity.dart';
import 'services/agent/problem.dart';
import 'services/agent/stream.dart';
import 'services/diagnostics/trace_store.dart';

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
  _Transfer? _transfer;
  bool closed = false;

  set next(Meter meter) => begin(
    StreamState(meter, ToolActivity(note ?? (_) {}), 0),
    test: meter.test,
  );

  void begin(StreamState state, {required bool test}) {
    if (closed) throw const Problem('传输已关闭');
    _transfer?.cancel();
    _transfer = _Transfer(state, test);
  }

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
    final transfer = _transfer;
    if (closed ||
        transfer == null ||
        !transfer.exchange.accept(
          post: req.method == 'POST',
          path: req.uri.toString() == route.localPath,
          token:
              req.headers[route.header]?.singleOrNull ==
              route.credential(token),
        )) {
      res.statusCode = 403;
      await res.close();
      return;
    }
    final state = transfer.state;
    final test = transfer.test;
    bool active() => !closed && _transfer == transfer && !state.closed;
    try {
      // Keep large base64 attachments out of growable boxed integer lists.
      final body =
          await utf8.decoder.bind(req).transform(json.decoder).single as Json;
      if (!active()) return;
      if (!test) _replay.apply(body);
      final request = await post(_pool, gateway, route.path, binding: route);
      if (!active()) {
        request.abort();
        return;
      }
      transfer.request = request;
      final reply = await sendBody(request, body, state.meter, test: test);
      if (!active()) {
        await reply.listen(null).cancel();
        return;
      }
      res.statusCode = reply.statusCode;
      final exchange = transfer.exchange;
      final trace = RequestTrace.of(state.meter);
      if (!exchange.forward(reply.statusCode)) {
        final raw = await exchange.diagnostic(reply, trace: trace);
        if (!active()) return;
        final problem = state.failure = httpProblemText(
          raw,
          reply.statusCode,
          gateway,
        );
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
      // Observe metadata before AIMux receives each unchanged chunk.
      void observe(List<int> chunk) {
        if (!active()) return;
        for (final data in exchange.events(chunk)) {
          if (!active()) return;
          _observe(data, state, _replay);
        }
      }

      try {
        await res.addStream(
          reply.map((chunk) {
            trace?.receive(chunk);
            if (chunk.isNotEmpty) observe(chunk);
            return chunk;
          }),
        );
        trace?.end();
      } finally {
        observe(const []);
      }
    } catch (error) {
      if (active()) state.failure ??= error is Problem ? error : incomplete;
      transfer.request?.abort();
      try {
        res.statusCode = 502;
      } catch (_) {}
    } finally {
      try {
        await res.close();
      } catch (_) {}
      transfer.exchange.close();
      if (_transfer == transfer) _transfer = null;
    }
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    closed = true;
    _transfer?.cancel();
    _transfer = null;
    await server.close(force: true);
  }
}

class _Transfer {
  final StreamState state;
  final bool test;
  final exchange = NativeExchange();
  HttpClientRequest? request;
  _Transfer(this.state, this.test);
  void cancel() {
    request?.abort();
    exchange.close();
  }
}

void _observe(String data, StreamState state, ProviderReplay replay) {
  if (data == '[DONE]') {
    switch (state.meter.g.protocol) {
      case 'responses':
      case 'chat':
        state.ended = true;
    }
    return;
  }
  final Object? value;
  try {
    value = jsonDecode(data);
  } on FormatException {
    // Some compatible endpoints omit the blank separator between complete
    // JSON records. Always prefer the standard joined SSE event first.
    if (data.contains('\n')) {
      for (final part in const LineSplitter().convert(data)) {
        if (state.closed) break;
        _observe(part.trim(), state, replay);
      }
    }
    return;
  }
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
}
