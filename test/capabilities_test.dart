import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'protocols/synthetic_api.dart';

Gateway configured(Json changes) => parseConfig({
  'items': [
    {...const Gateway(responses: true).toJson(), ...changes},
  ],
}).active;

Future<Json> capture(Gateway g, {bool test = false}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  late Json body;
  server.listen((r) async {
    body = jsonDecode(await utf8.decoder.bind(r).join());
    r.response.write(
      g.responses
          ? 'data: {"type":"response.output_text.delta","delta":"ok"}\n\ndata: {"type":"response.completed"}\n\n'
          : 'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n',
    );
    await r.response.close();
  });
  await Agent.withApi(SyntheticApi.new).run(
    Gateway.from({...g.toJson(), 'url': 'http://127.0.0.1:${server.port}/v1'}),
    [
      {'role': 'user', 'content': 'hello'},
    ],
    (_) {},
    (_) {},
    test: test,
  );
  return body;
}

void main() {
  test('Astra requires thought and applies only selected levels', () {
    expect(
      configured({
        'reasoning': {defaultModel: 'none'},
      }).effort,
      'medium',
    );
    final g = configured({
      'levels': {
        defaultModel: ['medium', 'xhigh'],
      },
      'reasoning': {defaultModel: 'xhigh'},
    });
    expect(
      Book.read(jsonDecode(jsonEncode(Book([g])))).active.tune('low').effort,
      'xhigh',
    );
  });
  test('Reject invalid model choices during import', () {
    for (final changes in <Json>[
      {
        'levels': {defaultModel: []},
      },
      {
        'levels': {
          defaultModel: ['none', 'medium'],
        },
      },
      {'preferred': 'missing'},
      {
        'apiTools': ['unknown'],
      },
    ]) {
      expect(() => configured(changes), throwsFormatException);
    }
  });
  test(
    'Hosted search defaults on independent of local tools, except probes',
    () async {
      final g = configured({'tools': false});
      final body = await capture(g);
      expect(body['tools'], [
        {'type': 'web_search', 'search_context_size': 'low'},
      ]);
      expect(body['reasoning'], {'effort': 'medium', 'summary': 'auto'});
      expect((await capture(g, test: true)).containsKey('tools'), isFalse);
      expect(
        (await capture(
          configured({'tools': false, 'apiTools': []}),
        )).containsKey('tools'),
        isFalse,
      );
    },
  );
  test(
    'Persistent requests omit effort and include clock and encrypted replay',
    () async {
      final body = await capture(
        const Gateway(responses: true, reasoning: {defaultModel: 'persistent'}),
      );
      expect(body['reasoning'], {
        'summary': 'auto',
        'experimental': {
          'persistent': {'deadline': '24h'},
        },
      });
      expect(body['tools'], contains(equals({'type': 'clock'})));
      expect(body['include'], contains('reasoning.encrypted_content'));
    },
  );
  test('Provider-specific Chat fields do not leak across providers', () async {
    final qwen = await capture(
      const Gateway(
        provider: '通义千问',
        model: 'qwen3.6-plus',
        responses: false,
        reasoning: {'qwen3.6-plus': 'none'},
      ),
    );
    expect(qwen['enable_search'], true);
    expect(qwen['enable_thinking'], false);
    expect(qwen.containsKey('reasoning_effort'), false);
    final router = await capture(
      const Gateway(
        provider: 'OpenRouter',
        model: 'openai/gpt-6.3-astra',
        responses: false,
      ),
    );
    expect(
      router['tools'],
      contains(equals({'type': 'openrouter:web_search'})),
    );
    expect(router['reasoning'], {'effort': 'medium'});
  });
}
