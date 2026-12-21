import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/services/skills/skill_python.dart';
import 'package:luma_agent/services/skills/skill_store.dart';

import '../chat/session_test.dart' show Memory;

const _gateway = Gateway(url: 'https://example.invalid');

SkillPython _python() => SkillPython(
  SkillStore(Memory()),
  [
    LumaSkill(
      name: 'sample',
      source: 'sample',
      description: 'sample',
      body: 'sample',
      scripts: const {'scripts/sample.py': 'pass'},
    ),
  ],
  (_, _) async => fail('unexpected approval'),
  'example.invalid',
  () => false,
);

class _Api extends ModelApi {
  _Api(this.reply) : super(_gateway, [], false);
  final void Function(ModelStep) reply;
  final requests = <ModelStep>[];
  final results = <String>[];
  int closes = 0;

  @override
  Future<void> send(ModelStep step) async {
    requests.add(step);
    reply(step);
  }

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> values,
  ) {
    results.addAll(values);
  }

  @override
  void stop() => stopped = true;

  @override
  Future<void> close() async => closes++;
}

void main() {
  late Ledger ledger;
  late _Api api;
  late Agent agent;
  late List<String> output, notes;

  setUp(() {
    ledger = Ledger(Memory());
    agent = Agent.withApi((_, _, _) => api, ledger);
    output = [];
    notes = [];
  });

  Future<void> run({
    bool test = false,
    bool probe = false,
    Future<void> Function(List<String>)? onImages,
  }) => agent
      .run(
        _gateway,
        [],
        output.add,
        notes.add,
        test: test,
        probe: probe,
        onImages: onImages,
      )
      .timeout(const Duration(seconds: 2));

  test(
    'rejected requests never offer another request or script execution',
    () async {
      agent.skillPython = _python();
      for (final (status, mode) in [
        (400, ''),
        (403, ''),
        (422, ''),
        (429, ''),
        (403, 'probe'),
        (403, 'test'),
        (403, 'text'),
        (403, 'call'),
        (403, 'continuation'),
      ]) {
        api = _Api((step) {
          step.stream.ended = true;
          if (mode == 'continuation' && step.stream.step == 0) {
            step.calls.add(ToolCall('first', 'local_time', {}));
            return;
          }
          if (mode == 'text') step.emit('before');
          if (mode == 'call') step.calls.add(ToolCall('id', 'local_time', {}));
          step.meter.status = status;
          step.stream.failure = providerProblem({
            'message': 'Unsupported tool type: code_interpreter',
          }, status: status);
          throw StateError('secondary transport error');
        });
        await expectLater(
          run(test: mode == 'test', probe: mode == 'probe'),
          throwsA(isA<Problem>().having((e) => e.code, 'code', 'http')),
          reason: '$status $mode',
        );
        expect(api.requests, hasLength(mode == 'continuation' ? 2 : 1));
        expect(api.closes, 1);
        expect(ledger.rows.first.state, '失败');
      }
    },
  );

  test('HTTP error metadata cannot authorize a Python fallback', () async {
    agent.skillPython = _python();
    for (final (status, error, expected) in <(int, Json, String)>[
      (
        400,
        {
          'code': 'context_length_exceeded',
          'details': {
            'requested_tools': ['code_interpreter'],
          },
        },
        'context_length',
      ),
      (
        422,
        {'code': 'image_too_large', 'message': 'image exceeds container limit'},
        'size',
      ),
      (
        400,
        {
          'code': 'invalid_request_error',
          'message': 'Invalid input',
          'details': {
            'requested_tools': ['code_interpreter'],
          },
        },
        'http',
      ),
      (400, {'message': 'code_interpreter failed during execution'}, 'http'),
      (422, {'message': 'Unknown container id'}, 'http'),
      (
        422,
        {'code': 'unsupported_parameter', 'param': 'tools[0].container'},
        'http',
      ),
      (403, {'message': 'Token invalid for code interpreter'}, 'http'),
      (400, {'message': 'Unsupported tool type: code_interpreter'}, 'http'),
      (
        400,
        {
          'code': 'unsupported_value',
          'param': 'tools[1].type',
          'message': 'Unsupported tool code_interpreter synthetic-secret',
        },
        'http',
      ),
      (
        403,
        {'message': 'Code interpreter is not enabled for this group'},
        'http',
      ),
      (403, {'code': 'code_interpreter_not_enabled'}, 'http'),
      (
        422,
        {
          'code': 'unsupported_parameter',
          'param': 'tools[0].container',
          'message': 'bad code_interpreter synthetic-secret',
        },
        'http',
      ),
      (
        422,
        {'message': 'This model does not support code_interpreter'},
        'http',
      ),
    ]) {
      api = _Api((step) {
        step.meter.status = status;
        step.stream.failure = httpProblemText(
          jsonEncode({'error': error}),
          status,
          _gateway,
        );
      });
      await expectLater(
        run(),
        throwsA(
          isA<Problem>()
              .having((e) => e.code, 'code', expected)
              .having(
                (e) => e.message,
                'safe message',
                isNot(contains('synthetic-secret')),
              ),
        ),
        reason: '$status $error',
      );
      expect(api.requests, hasLength(1));
      expect(api.closes, 1);
      expect(ledger.rows.first.state, '失败');
    }
  });

  test(
    'secondary SDK error preserves the completed suffix but still fails',
    () async {
      api = _Api((step) {
        step.emit('文');
        step.stream
          ..ended = true
          ..completedText = '文字';
        throw StateError('secondary SDK error');
      });
      await expectLater(run(), throwsStateError);
      expect(output, ['文', '字']);
      expect(api.requests, hasLength(1));
      expect(ledger.rows.single.state, '失败');
    },
  );

  test(
    'stop on a terminal length frame preserves the unseen suffix once',
    () async {
      api = _Api((step) {
        step.emit('文');
        step.stream
          ..ended = true
          ..completedText = '文字'
          ..failure = finishProblem('length');
        agent.stop();
        step.emit('迟到');
        throw StateError('aborted');
      });
      await run();
      expect(output, ['文', '字']);
      expect(api.requests, hasLength(1));
      expect(ledger.rows.single.state, '已停止');
    },
  );

  test(
    'stop during image storage suppresses the label and planned calls',
    () async {
      api = _Api((step) {
        step.stream.ended = true;
        step.stream.images['id'] = 'sample';
        step.calls.add(ToolCall('first', 'local_time', {}));
      });
      await run(onImages: (_) async => agent.stop());
      expect(output, isEmpty);
      expect(notes, isEmpty);
      expect(api.requests, hasLength(1));
      expect(ledger.rows.single.state, '已停止');
    },
  );

  test(
    'late events during image storage cannot change text, billing or tools',
    () async {
      api = _Api((step) {
        step.stream.ended = true;
        if (step.stream.step != 0) {
          step.emit('unexpected request');
          return;
        }
        step.meter.raw({'total_tokens': 21});
        step.stream.images['id'] = 'sample';
      });
      await run(
        onImages: (images) async {
          expect(images, ['sample']);
          final old = api.requests.single;
          old.emit('迟到');
          old.delta('迟到的回调');
          old.stream.observe({
            'usage': {'total_tokens': 999},
          });
          old.calls.add(ToolCall('late', 'local_time', {}));
        },
      );
      expect(output, ['已生成 1 张图片']);
      expect(notes, isEmpty);
      expect(api.requests, hasLength(1));
      expect(api.results, isEmpty);
      expect(ledger.rows.single.total, 21);
      expect(ledger.rows.single.state, '成功');
    },
  );
}
