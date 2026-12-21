import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/providers/probes.dart';

class _RecordingAgent extends Agent {
  late Gateway sent;
  late List<Json> messages;
  Json? event;
  List<String> finished = [];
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
    Future<void> Function(List<String>)? onImages,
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
    for (final name in finished) {
      onActivity?.call({'type': name, 'status': 'completed'});
    }
    delta(response);
  }
}

void main() {
  test(
    'Supplier tool errors identify the rejected tool without exposing raw details',
    () {
      final problem = providerProblem({
        'message': 'Unsupported tool type: web_search secret',
      }, status: 400);
      expect(problem.message, contains('联网搜索'));
      expect(problem.message, isNot(contains('secret')));
    },
  );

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
      expect(await probe.run('code_interpreter'), contains('不支持'));
      expect(api.sent.enabledTools, ['web_search']);
      expect(await probe.run('function'), contains('无法确认'));
      api.event = {'type': 'calculate', 'status': 'completed'};
      expect(await probe.run('function'), '测试通过');
      expect(api.sent.enabledTools, ['function']);
      final body = <String, dynamic>{};
      api.sent.applyOptions(body, test: false);
      expect(body['reasoning']['summary'], isNull);
    },
  );

  test(
    'Tool search probes require lookup and actual calculator execution',
    () async {
      final api = _RecordingAgent()
        ..response = '3973'
        ..event = {'type': 'tool_search', 'status': 'completed'};
      final probe = CapabilityProbe(g, api);
      expect(await probe.run('tool_search'), contains('无法确认'));
      expect(api.sent.enabledTools, ['tool_search', 'function']);
      expect(api.sent.tools, isTrue);
      expect(api.sent.prompt, isNot(contains('sensitive')));
    },
  );

  test(
    'Combined probe requires web, discovery, execution and the numeric answer',
    () async {
      final api = _RecordingAgent()
        ..response = '3,973'
        ..finished = ['tool_search', 'calculate'];
      final probe = CapabilityProbe(g, api);
      expect(await probe.run('search_and_calculate'), contains('联网搜索'));
      expect(api.sent.enabledTools, ['web_search', 'tool_search', 'function']);
      api.finished.add('web_search');
      expect(await probe.run('search_and_calculate'), '测试通过');
      api.response = '13973';
      expect(await probe.run('search_and_calculate'), contains('不符'));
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
