import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/api/aimux_api.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/model_api.dart';

void main() {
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
