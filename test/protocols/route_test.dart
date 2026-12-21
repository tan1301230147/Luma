import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/api/route.dart';
import 'package:luma_agent/meter.dart';

import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  test('AIMux bindings, endpoint and credentials stay coupled', () {
    for (final (protocol, package, method, path, header, credential) in [
      (
        'chat',
        'openai_compatible',
        'chat',
        '/chat/completions',
        'authorization',
        'Bearer test',
      ),
      (
        'responses',
        'openai',
        'responses',
        '/responses',
        'authorization',
        'Bearer test',
      ),
      ('anthropic', 'anthropic', 'messages', '/messages', 'x-api-key', 'test'),
      (
        'gemini',
        'google',
        'languageModel',
        '/models/A.2_x-3:streamGenerateContent?alt=sse',
        'x-goog-api-key',
        'test',
      ),
    ]) {
      for (final model
          in protocol == 'gemini'
              ? ['A.2_x-3', 'models/A.2_x-3']
              : ['org/model', '../other?x=1', '模型']) {
        final route = ApiRoute(Gateway(protocol: protocol, model: model));
        expect((route.package, route.method), (package, method));
        expect(route.path, path);
        expect(route.localPath, '/v1$path');
        expect(route.modelId, protocol == 'gemini' ? 'A.2_x-3' : null);
        expect((route.header, route.credential('test')), (header, credential));
      }
    }
  });

  test('switching Gemini models keeps existing routes independent', () {
    ApiRoute route(String id) =>
        ApiRoute(Gateway(protocol: 'gemini', model: id));
    final first = route('a');
    final second = route('models/b');
    expect(first.localPath, '/v1/models/a:streamGenerateContent?alt=sse');
    expect(second.localPath, '/v1/models/b:streamGenerateContent?alt=sse');
    expect(route('a').path, first.path);
    expect(first.credential('one'), 'one');
    expect(second.credential('two'), 'two');
    expect(first.credential('changed'), 'changed');
  });

  test(
    'unknown protocols and unsafe model segments fail without echoing input',
    () {
      for (final protocol in ['', 'chat\u0000', 'responses ', 'Gemini', '未知']) {
        expect(
          () => ApiRoute(Gateway(protocol: protocol)),
          throwsA(
            isA<Problem>()
                .having((p) => p.code, 'code', 'protocol')
                .having((p) => p.message, 'message', '不支持当前协议'),
          ),
        );
      }
      for (final model in [
        '',
        'models/',
        'models/models/name',
        '../other',
        '.name',
        '-name',
        '_name',
        'ab/c',
        r'ab\c',
        'a?alt=x',
        'a#b',
        'a:b',
        'a%2fb',
        'a\u0000b',
        'a\n',
        'a你',
      ]) {
        expect(
          () => ApiRoute(Gateway(protocol: 'gemini', model: model)),
          throwsA(
            isA<Problem>()
                .having((p) => p.code, 'code', 'model')
                .having((p) => p.message, 'message', '请检查 Gemini 模型 ID'),
          ),
          reason: model,
        );
      }
    },
  );

  test('the native input limit only affects models embedded in URLs', () {
    final limit = 'a' * 65536;
    expect(ApiRoute(Gateway(protocol: 'gemini', model: limit)).modelId, limit);
    final model = '$limit-';
    expect(
      ApiRoute(Gateway(protocol: 'chat', model: model)).path,
      '/chat/completions',
    );
    expect(
      () => ApiRoute(Gateway(protocol: 'gemini', model: model)),
      throwsA(isA<Problem>().having((p) => p.code, 'code', 'model')),
    );
  });

  test(
    'Gemini SDK accepts a single models/ prefix',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final dir = await Directory.systemTemp.createTemp('luma-route-');
      addTearDown(() => dir.delete(recursive: true));
      final ledger = Ledger(FileVault(dir));
      addTearDown(ledger.dispose);
      final agent = Agent(ledger);
      addTearDown(agent.stop);
      const model = 'gemini-4-carbon';
      final paths = <String>[];
      server.listen((request) async {
        paths.add(request.uri.toString());
        await request.drain<void>().timeout(const Duration(seconds: 3));
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.add(utf8.encode(sdkReply('gemini', model)));
        await request.response.close();
      });
      await agent
          .run(
            Gateway(
              protocol: 'gemini',
              provider: 'Gemini',
              model: 'models/$model',
              key: 'synthetic',
              url: 'http://127.0.0.1:${server.port}/v1beta',
              tools: false,
              apiTools: const [],
            ),
            [
              {'role': 'user', 'content': '合成输入'},
            ],
            (_) {},
            (_) {},
          )
          .timeout(const Duration(seconds: 10));
      expect(paths, ['/v1beta/models/$model:streamGenerateContent?alt=sse']);
      expect(ledger.rows.single.state, '成功');
    },
    skip: Platform.environment['LUMA_TEST_AIMUX'] != '1'
        ? 'Requires native AIMux libraries'
        : false,
  );
}
