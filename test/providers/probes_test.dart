import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/providers/probes.dart';

class _RecordingAgent extends Agent {
  late Gateway sent;
  late List<Json> messages;
  Json? event;
  String response = 'OK';
  @override
  Future<void> run(
    Gateway g,
    List<Json> inputs,
    void Function(String) delta,
    void Function(String) note, {
    bool test = false,
    bool probe = false,
    void Function()? cancelMcp,
    String? sessionId,
    String? turnId,
    String? attemptId,
    void Function(Json)? onActivity,
    List<Json> mcpTools = const [],
    McpCaller? callMcp,
  }) async {
    expect(probe, isTrue);
    expect(test, isFalse);
    expect(mcpTools, isEmpty);
    expect(callMcp, isNull);
    sent = g;
    messages = inputs;
    if (event != null) onActivity?.call(event!);
    delta(response);
  }
}

void main() {
  const g = Gateway(
    prompt: 'sensitive',
    reasoning: {defaultModel: 'persistent'},
  );
  test(
    'Tool probes require real evidence and isolate private prompt, tools and limits',
    () async {
      final api = _RecordingAgent();
      final probe = CapabilityProbe(g, api);
      expect(await probe.run('web_search'), contains('无法确认'));
      expect(api.sent.enabledTools, ['web_search']);
      expect(api.sent.outputBudget, 1024);
      expect(api.sent.persistent, isFalse);
      expect(api.sent.tools, isFalse);
      expect(api.sent.prompt, isNot(contains('sensitive')));
      expect(jsonEncode(api.messages), isNot(contains('sensitive')));
      api.event = {'type': 'web_search', 'status': 'completed'};
      expect(await probe.run('web_search'), '测试通过');
      api.response = '3973';
      expect(await probe.run('code_interpreter'), contains('无法确认'));
      api.event = {'type': 'code_interpreter', 'status': 'completed'};
      expect(await probe.run('code_interpreter'), '测试通过');
      expect(api.sent.enabledTools, ['code_interpreter']);
    },
  );

  test(
    'Synthetic image and PDF use normal attachment representations and validate content',
    () async {
      final api = _RecordingAgent();
      final probe = CapabilityProbe(g, api);
      expect(await probe.run('image'), contains('无法确认'));
      expect(api.sent.enabledTools, isEmpty);
      api.response = 'Green Red Blue';
      expect(await probe.run('image'), '测试通过');
      final parts = api.messages.single['content'] as List;
      expect(parts.last['type'], 'input_image');
      expect(parts.last['image_url'], startsWith('data:image/png;base64,'));
      expect(await probe.run('file'), contains('无法确认'));
      final doc = api.messages.single['content'].last;
      expect(doc['type'], 'input_file');
      final pdf = ascii.decode(
        base64Decode((doc['file_data'] as String).split(',').last),
      );
      expect(pdf, startsWith('%PDF'));
      expect(pdf, contains(RegExp(r'\(\d{6}\) Tj')));
    },
  );
}
