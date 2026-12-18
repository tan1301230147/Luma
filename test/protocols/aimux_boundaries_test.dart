import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'aimux_sdk_test.dart' show sdkReply;

void main() {
  final sdk = Platform.environment['LUMA_TEST_AIMUX'] == '1';
  const question = [
    {'role': 'user', 'content': '演示'},
  ];
  group('AIMux SDK boundaries', () {
    test(
      'concurrent cold starts never mix handles or request credentials',
      () async {
        Future<void> send(String key) async {
          final upstream = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          addTearDown(() => upstream.close(force: true));
          var count = 0;
          upstream.listen((req) async {
            await req.drain();
            count++;
            expect(req.headers.value('authorization'), 'Bearer $key');
            req.response.headers.contentType = ContentType(
              'text',
              'event-stream',
            );
            req.response.add(utf8.encode(sdkReply('chat', 'gpt-4o-mini')));
            await req.response.close();
          });
          final agent = Agent();
          addTearDown(agent.stop);
          await agent
              .run(
                Gateway(
                  url: 'http://127.0.0.1:${upstream.port}/v1',
                  model: 'gpt-4o-mini',
                  protocol: 'chat',
                  key: key,
                ),
                question,
                (_) {},
                (_) {},
              )
              .timeout(const Duration(seconds: 8));
          expect(count, 1);
        }

        await Future.wait([send('synthetic-one'), send('synthetic-two')]);
      },
    );

    late HttpServer upstream;
    late Ledger ledger;
    late Agent agent;
    late StringBuffer output;
    late int count;
    Future<void> run(
      Future<void> Function(HttpResponse) reply, {
      bool stop = false,
    }) async {
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final dir = await Directory.systemTemp.createTemp('luma-sdk-final-');
      addTearDown(() => dir.delete(recursive: true));
      ledger = Ledger(FileVault(dir));
      agent = Agent(ledger);
      addTearDown(agent.stop);
      output = StringBuffer();
      count = 0;
      upstream.listen((req) async {
        await req.drain();
        count++;
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        await reply(req.response);
      });
      await agent
          .run(
            Gateway(
              url: 'http://127.0.0.1:${upstream.port}/v1',
              model: 'gpt-4o-mini',
              protocol: 'chat',
              key: 'synthetic-secret',
            ),
            question,
            (text) {
              output.write(text);
              if (stop) agent.stop();
            },
            (_) {},
          )
          .timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              fail(
                'Timed out after $count requests. Received ${output.length} chars. Stopped=${agent.stopped}. State=${ledger.rows.firstOrNull?.state}',
              );
            },
          );
    }

    test('partial chat on length keeps text and usage but fails', () async {
      await expectLater(
        run((response) async {
          response.add(
            utf8.encode(
              sdkReply('chat', 'gpt-4o-mini').replaceAll('"stop"', '"length"'),
            ),
          );
          await response.close();
        }),
        throwsA(isA<Problem>().having((e) => e.code, 'code', 'length')),
      );
      expect(output.toString(), '测试回复');
      expect(ledger.rows.single.total, 7);
      expect(ledger.rows.single.state, '失败');
      expect(count, 1);
    });

    test(
      'stopping an open stream interrupts the SDK before the next frame',
      () async {
        await run((response) async {
          final chunk = sdkReply('chat', 'gpt-4o-mini').split('\n\n').first;
          response.bufferOutput = false;
          response.add(utf8.encode('$chunk\n\n'));
          await response.flush();
        }, stop: true);
        expect(output.toString(), '测试回复');
        expect(ledger.rows.single.state, '已停止');
        expect(count, 1);
      },
    );

    test(
      'provider HTTP errors never echo a secret or trigger retries',
      () async {
        await expectLater(
          run((response) async {
            response.statusCode = 429;
            response.write('{"error":{"message":"synthetic-secret"}}');
            await response.close();
          }),
          throwsA(
            isA<Problem>().having(
              (e) => e.message,
              'message',
              allOf(contains('429'), isNot(contains('synthetic-secret'))),
            ),
          ),
        );
        expect(ledger.rows.single.state, '失败');
        expect(count, 1);
      },
    );
  }, skip: sdk ? false : 'Requires native AIMux libraries (LUMA_TEST_AIMUX=1)');
}
