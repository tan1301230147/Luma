import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/api/aimux_api.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/infrastructure/api/replay.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/model_api.dart';

void main() {
  test('Responses replay excludes unsolicited retired outputs', () {
    final replay = ProviderReplay(const Gateway());
    const question = {'role': 'user', 'content': '合成问题'};
    final body = <String, dynamic>{
      'input': [question],
    };
    replay.apply(body);
    const function = {
      'type': 'function_call',
      'call_id': '1',
      'name': 'local_time',
      'arguments': '{}',
    };
    const result = {
      'type': 'function_call_output',
      'call_id': '1',
      'output': 'ok',
    };
    replay.observe({
      'type': 'response.completed',
      'response': {
        'output': [
          {'type': 'code_interpreter_call', 'code': 'retired-output'},
          {
            'type': 'file_search_call',
            'results': ['retired-output'],
          },
          function,
        ],
      },
    });
    body['input'] = [question, function, result];
    replay.apply(body);
    expect(body['input'], [question, function, result]);
    expect(replay.extraPrompt, isEmpty);
  });

  for (final anthropic in [false, true]) {
    test(
      'AIMux retains only in-memory signed tool replay for ${anthropic ? 'Claude' : 'Gemini'}',
      () {
        final g = Gateway(provider: anthropic ? 'Anthropic' : 'Gemini');
        final api = AimuxApi(g, [], false);
        final meter = Meter(g, false);
        final text = StringBuffer();
        final step = ModelStep(meter, ToolActivity((_) {}), 0, [], text.write);
        const signature = {
          'anthropic': {'signature': 'opaque'},
        };
        const google = {
          'google': {'thoughtSignature': 'opaque'},
        };
        if (anthropic) {
          api.observe(step, {'type': 'reasoning-start', 'id': 'r'});
          api.observe(step, {
            'type': 'reasoning-delta',
            'id': 'r',
            'text': '合成思考',
          });
          api.observe(step, {
            'type': 'reasoning-end',
            'id': 'r',
            'providerMetadata': signature,
          });
        }
        api.observe(step, {
          'type': 'tool-call',
          'toolCallId': 'a',
          'toolName': 'local_time',
          'input': <String, dynamic>{},
          if (!anthropic) 'providerMetadata': google,
        });
        api.appendResults(step, step.calls, ['合成时间']);
        final replay = api.input.first['content'] as List;
        if (anthropic) {
          expect(replay.first, {
            'type': 'reasoning',
            'text': '合成思考',
            'providerOptions': signature,
          });
        } else {
          expect(replay.single['providerOptions'], google);
        }
        expect(text.toString(), isEmpty);
        expect(meter.finish('成功').data.toString(), isNot(contains('opaque')));
      },
    );
  }
}
