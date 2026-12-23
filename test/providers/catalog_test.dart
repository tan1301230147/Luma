import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/domain/provider/catalog.dart';

Future<HttpServer> _server() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  for (final protocol in ['responses', 'anthropic', 'gemini']) {
    test(
      'Fetch $protocol catalog with isolated auth and preserve overrides',
      () async {
        final server = await _server();
        final g = Gateway(
          protocol: protocol,
          url: 'http://127.0.0.1:${server.port}/v1',
          key: 'test-key',
          prompt: 'never transmitted',
        );
        final requests = <HttpRequest>[];
        server.listen((req) async {
          requests.add(req);
          final id = requests.length == 1 ? 'new' : 'next';
          if (protocol == 'gemini') {
            req.response.write(
              jsonEncode({
                'models': [
                  {
                    'name': 'models/$id',
                    'inputTokenLimit': 8192,
                    'outputTokenLimit': 2048,
                    'supportedGenerationMethods': ['generateContent'],
                  },
                  {
                    'name': 'models/vector',
                    'supportedGenerationMethods': ['embedContent'],
                  },
                ],
                if (requests.length == 1) 'nextPageToken': 'next&other=bad',
              }),
            );
          } else {
            req.response.write(
              jsonEncode({
                'data': [
                  {'id': id, 'context_length': 8192, 'max_tokens': 2048},
                  {'id': id},
                  {'id': 'existing', 'context_length': 8192},
                ],
                if (protocol == 'anthropic' && requests.length == 1) ...{
                  'has_more': true,
                  'last_id': 'next&other=bad',
                },
              }),
            );
          }
          await req.response.close();
        });
        final entries = await ModelCatalog().fetch(g);
        expect(entries, isNot(contains('vector')));
        expect(requests.length, protocol == 'responses' ? 1 : 2);
        for (final req in requests) {
          expect(req.method, 'GET');
          expect(req.uri.path, '/v1/models');
          expect(req.uri.toString(), isNot(contains('test-key')));
          expect(req.uri.queryParameters, isNot(contains('other')));
          expect(
            req.headers.value('authorization'),
            protocol == 'responses' ? 'Bearer test-key' : null,
          );
          expect(
            req.headers.value('x-api-key'),
            protocol == 'anthropic' ? 'test-key' : null,
          );
          expect(
            req.headers.value('anthropic-version'),
            protocol == 'anthropic' ? '2023-06-01' : null,
          );
          expect(
            req.headers.value('x-goog-api-key'),
            protocol == 'gemini' ? 'test-key' : null,
          );
        }
        const kept = ModelOptions(enabledTools: [], contextWindow: 12000);
        final options = {'existing': kept};
        final ids = ['existing'];
        expect(
          appendModels(ids, options, entries),
          protocol == 'responses' ? 1 : 2,
        );
        expect(options['existing'], same(kept));
        expect(ids.toSet(), hasLength(ids.length));
        expect(appendModels(ids, options, entries), 0);
        final saved = parseConfig({
          'items': [
            Gateway(
              model: 'new',
              models: ids,
              modelOptions: options,
              protocol: protocol,
              favorites: const ['existing'],
              rates: const {
                'existing': [1, 2, 3],
              },
            ).toJson(),
          ],
        }).active;
        expect(saved.enabledTools, [
          'web_search',
          'function',
          'skill_python',
          'local_time',
          'ask_user',
          'show_result',
        ]);
        expect(saved.choose('existing').enabledTools, isEmpty);
        expect(saved.favorites, ['existing']);
        expect(saved.rates['existing'], [1, 2, 3]);
        final budget = saved.budget;
        expect(budget.window, 8192);
        expect(budget.input, 6144);
        expect(budget.output, 2048);
      },
    );
  }

  test(
    'Catalog never follows provider redirects or sends the key to the redirected host',
    () async {
      final a = await _server();
      final b = await _server();
      var contacts = 0;
      a.listen((r) async {
        r.response.statusCode = 307;
        r.response.headers.set('location', 'http://127.0.0.1:${b.port}/other');
        await r.response.close();
      });
      b.listen((r) async {
        contacts++;
        await r.response.close();
      });
      await expectLater(
        ModelCatalog().fetch(
          Gateway(url: 'http://127.0.0.1:${a.port}', key: 'synthetic'),
        ),
        throwsA(isA<HttpException>()),
      );
      expect(contacts, 0);
    },
  );
}
