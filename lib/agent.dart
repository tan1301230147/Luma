import 'dart:async';

import 'data.dart';
import 'infrastructure/api/aimux_api.dart';
import 'infrastructure/api/kimi_search.dart';
import 'meter.dart';
import 'services/agent/activity.dart';
import 'services/agent/model_api.dart';
import 'services/agent/problem.dart';
import 'services/agent/tool_executor.dart';

export 'services/agent/problem.dart';
export 'services/agent/tool_executor.dart' show tools, calculate, McpCaller;

/// One instance owns one run, including all tool continuations.
class Agent {
  final Ledger? ledger;
  bool unsaved = false;
  bool stopped = false;
  ModelApi? _api;
  KimiSearch? _kimi;
  final _cancelled = Completer<void>();
  void Function()? _cancelMcp;
  final ModelApi Function(Gateway, List<Json>, bool)? _factory;
  Agent([this.ledger]) : _factory = null;
  Agent.withApi(this._factory, [this.ledger]);

  void stop() {
    if (stopped) return;
    stopped = true;
    _cancelled.complete();
    _api?.stop();
    _kimi?.close();
    _cancelMcp?.call();
  }

  Future<void> _save(Meter meter, String state) async {
    try {
      await ledger?.add(meter.finish(state));
    } catch (_) {
      unsaved = true;
    }
  }

  Future<void> run(
    Gateway g,
    List<Json> messages,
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
    if (stopped) return;
    if (_api != null) throw const Problem('请求正在进行中');
    if (checkUrl(g.url) != null) throw const Problem('供应商地址无效');
    final api = _api = (_factory ?? AimuxApi.new)(g, messages, test);
    if (!test && g.kimiSearch) _kimi = KimiSearch(g);
    _cancelMcp = cancelMcp;
    final activity = ToolActivity(
      (s) {
        if (!stopped) note(s);
      },
      (event) {
        if (!stopped) onActivity?.call(event);
      },
    );
    Future<void> check({
      bool external = false,
      List<Json> functions = const [],
    }) async {
      await ledger?.checkBudget(
        g,
        sessionId: sessionId,
        turnId: turnId,
        test: test || probe,
        messages: [
          ...api.input,
          ...api.extraPrompt,
          ...functions,
          if (probe && !test) {'role': 'system', 'content': g.instructions},
        ],
        externalTool: external,
      );
    }

    try {
      final executor = ToolExecutor(
        g,
        activity,
        () => stopped,
        () => check(external: true),
        test: test,
        mcpTools: mcpTools,
        callMcp: callMcp == null
            ? null
            : (name, input) => Future.any([
                callMcp(name, input),
                _cancelled.future.then(
                  (_) => throw const Problem('已停止生成', code: 'stopped'),
                ),
              ]),
        search: _kimi?.search,
      );
      for (var step = 0; step <= ToolExecutor.maxRounds && !stopped; step++) {
        final functions = executor.available(step);
        await check(functions: functions);
        if (stopped) return;
        final meter = Meter(
          g,
          test || probe,
          sessionId: sessionId,
          turnId: turnId,
          attemptId: attemptId,
        );
        final request = ModelStep(meter, activity, step, functions, delta);
        await _save(meter, '进行中');
        var success = false;
        late List<ToolCall> calls;
        try {
          if (stopped) return;
          meter.clock
            ..reset()
            ..start();
          await api.send(request);
          if (stopped) return;
          final failure = request.stream.failure;
          if (failure != null) throw failure;
          if (!request.stream.ended ||
              request.output.isEmpty && request.calls.isEmpty) {
            throw const Problem('未收到完整流式回复', code: 'incomplete');
          }
          calls = executor.validate(step, request.calls);
          success = true;
        } catch (_) {
          if (stopped) return;
          final failure = request.stream.failure;
          if (failure != null) throw failure;
          rethrow;
        } finally {
          await _save(
            meter,
            stopped
                ? '已停止'
                : success
                ? '成功'
                : '失败',
          );
        }

        if (stopped || calls.isEmpty) return;
        final results = await executor.execute(calls);
        if (stopped) return;
        api.appendResults(request, calls, results);
      }
    } catch (error) {
      if (stopped) return;
      activity.failRunning(describe(error));
      rethrow;
    } finally {
      _cancelMcp = null;
      _kimi?.close();
      _kimi = null;
      _api = null;
      await api.close();
    }
  }
}
