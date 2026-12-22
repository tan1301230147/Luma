import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/transport.dart';

void main() {
  test(
    'Chat and Responses capture status, request body and split SSE usage',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      final incomingQueue = StreamIterator<HttpRequest>(server);
      try {
        for (final protocol in [false, true]) {
          final g = Gateway(
            url: 'http://127.0.0.1:${server.port}/v1',
            key: 'demo',
            responses: protocol,
          ).tune('high');
          final t = await Transport.open(g);
          final m = Meter(g, false);
          t.next = m;
          final path = protocol ? '/responses' : '/chat/completions';
          final req = await client.postUrl(Uri.parse(t.url + path));
          req.headers.set('Authorization', 'Bearer ${t.token}');
          req.write('{}');
          final result = req.close();
          await incomingQueue.moveNext().timeout(const Duration(seconds: 4));
          final incoming = incomingQueue.current;
          final body = jsonDecode(await utf8.decoder.bind(incoming).join());
          expect(incoming.headers.value('Authorization'), 'Bearer demo');
          expect(
            protocol ? body['reasoning']['effort'] : body['reasoning_effort'],
            'high',
          );
          expect(
            body['tools'],
            protocol
                ? [
                    {'type': 'web_search', 'search_context_size': 'low'},
                  ]
                : isNull,
          );
          final res = incoming.response;
          res.statusCode = 201;
          res.headers.set('x-request-id', 'id123');
          res.write('data: {"us');
          res.write('age":{"prompt_tokens":23,"completion_tokens":7}}\n\n');
          await res.close();
          await (await result).drain();
          expect(m.status, 201);
          expect(m.requestId, 'id123');
          expect(m.total, 30);
          await t.close();
        }
      } finally {
        client.close(force: true);
        await incomingQueue.cancel();
        await server.close(force: true);
      }
    },
  );
}
