import 'dart:async';
import 'dart:ffi';

import 'data.dart';
import 'infrastructure/api/aimux_api.dart';
import 'infrastructure/api/kimi_search.dart';
import 'infrastructure/api/tool_budget.dart';
import 'meter.dart';
import 'native_core.dart';
import 'services/agent/activity.dart';
import 'services/agent/interactive_tools.dart';
import 'services/agent/model_api.dart';
import 'services/agent/problem.dart';
import 'services/agent/tool_executor.dart';
import 'services/diagnostics/trace_store.dart';
import 'services/skills/skill_python.dart';

export 'services/agent/problem.dart';
export 'services/agent/tool_executor.dart'
    show ToolExecutor, calculate, McpCaller;

part 'services/agent/native_schedule.dart';

/// One instance owns one run, including all tool continuations.
class Agent {
  final Ledger? ledger;
  TraceRun? trace;
  SkillPython? skillPython;
  AskUser? askUser;
  String Function()? instructionsWithoutFunctions;
  void Function(String requestId, String text)? onReasoningSummary;
  ({String id, String output})? initialClock;
  void Function(String?)? onConnection;
  bool unsaved = false;

  Future<void> _backoff(
    ConnectionProblem failure,
    int number,
    int limit,
  ) async {
    final delay = failure.retryAfter ?? (1 << (number - 1));
    final action = failure.streaming ? '重连' : '重试';
    final label = '${failure.message}，正在$action $number/$limit';
    if (delay > 0 && !stopped) {
      final clock = Stopwatch()..start();
      final ready = Completer<void>();
      onConnection?.call('$label · $delay 秒后重新连接');
      final timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        final left = delay - clock.elapsed.inSeconds;
        if (left <= 0) {
          timer.cancel();
          ready.complete();
        } else if (!stopped) {
          onConnection?.call('$label · $left 秒后重新连接');
        }
      });
      try {
        await Future.any([_cancelled.future, ready.future]);
      } finally {
        timer.cancel();
      }
    }
    if (!stopped) onConnection?.call('$label…');
  }

  bool stopped = false;
  ModelApi? _api;
  KimiSearch? _kimi;
  final _cancelled = Completer<void>();
  void Function()? _cancelMcp;
  (_Schedule, ModelStep)? _activeStep;
  final ModelApi Function(Gateway, List<Json>, bool)? _factory;
  Agent([this.ledger]) : _factory = null;
  Agent.withApi(this._factory, [this.ledger]);

  void stop() {
    if (stopped) return;
    final active = _activeStep;
    _activeStep = null;
    try {
      if (active != null) active.$1.advance(true, request: active.$2);
    } finally {
      active?.$2.stream.close();
      if (!stopped) {
        stopped = true;
        _cancelled.complete();
        _api?.stop();
        _kimi?.close();
        _cancelMcp?.call();
      }
    }
  }

  Future<void> _save(Meter meter, String state, {String? reason}) async {
    try {
      final row = meter.finish(state);
      RequestTrace.of(meter)?.finish(row.data, reason: reason);
      await ledger?.add(row);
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
    Future<void> Function(List<String>)? onImages,
    List<Json> mcpTools = const [],
    McpCaller? callMcp,
  }) async {
    if (stopped) return;
    if (_api != null) throw const Problem('请求正在进行中');
    if (checkUrl(g.url) != null) throw const Problem('供应商地址无效');
    var failedRun = false;
    initialClock = null;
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
    var target = g;
    Future<void> check({
      bool external = false,
      List<Json> functions = const [],
    }) async {
      await ledger?.checkBudget(
        target,
        sessionId: sessionId,
        turnId: turnId,
        test: test || probe,
        messages: [
          ...api.input,
          ...api.extraPrompt,
          if (!test && !external) ...[
            if (toolBudgetPayload(target, functions) case final payload
                when payload.isNotEmpty)
              {'role': 'tool', 'content': payload},
            if (probe && !api.input.any((item) => item['role'] == 'system'))
              {'role': 'system', 'content': g.instructions},
          ],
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
        probe: probe,
        python: skillPython,
        askUser: askUser == null
            ? null
            : (questions) => Future.any([
                askUser!(questions),
                _cancelled.future.then((_) => ''),
              ]),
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
      final schedule = _Schedule();
      late List<Json> functions;
      ModelStep? request;
      Meter? dispatched;
      RequestTrace? capture;
      void Function()? imageLabel;
      List<ToolCall> calls = const [];
      late List<String> results;
      Future<ModelStep> reserve() async {
        final meter = Meter(
          target,
          test || probe,
          sessionId: sessionId,
          turnId: turnId,
          attemptId: attemptId,
        );
        final next = ModelStep(
          meter,
          activity,
          schedule.step,
          functions,
          delta,
          onReasoningSummary: onReasoningSummary,
        );
        await _save(meter, '进行中');
        return next;
      }

      try {
        while (true) {
          switch (schedule.action) {
            case _Action.budget:
              functions = executor.available(schedule.step);
              if (!test &&
                  !probe &&
                  schedule.step > 0 &&
                  functions.isEmpty &&
                  instructionsWithoutFunctions != null) {
                target = g.withPrompt(instructionsWithoutFunctions!());
              }
              await check(functions: functions);
            case _Action.reserve:
              request = await reserve();
            case _Action.send:
              // One counter per step prevents a reconnect from starting a
              // second nested retry loop. Never rerun earlier tool steps.
              var retries = 0;
              while (!stopped) {
                final current = request!;
                _activeStep = (schedule, current);
                dispatched = current.meter;
                capture = trace?.begin(dispatched, schedule.step);
                dispatched.clock
                  ..reset()
                  ..start();
                if (retries > 0) {
                  current.stream.onConnected = () =>
                      onConnection?.call('已重新连接');
                }
                try {
                  await api.send(current);
                } catch (_) {
                  if (current.stream.failure is! ConnectionProblem) rethrow;
                }
                final failure = current.stream.failure;
                if (failure is! ConnectionProblem || stopped || test || probe) {
                  break;
                }
                final limit = failure.streaming
                    ? g.streamMaxRetries
                    : g.requestMaxRetries;
                final unsafe =
                    current.stream.replayUnsafe ||
                    current.stream.ended ||
                    current.output.isNotEmpty ||
                    current.calls.isNotEmpty ||
                    current.stream.images.isNotEmpty;
                if (unsafe || retries >= limit) {
                  current.stream.failure = Problem(
                    [
                      failure.message,
                      if (retries > 0) '已重试 $retries 次',
                      if (unsafe) '已保留收到的内容，未自动重发',
                    ].join('，'),
                    code: failure.code,
                  );
                  break;
                }
                current.stream.close();
                _activeStep = null;
                await _save(dispatched, '失败', reason: failure.code);
                dispatched = null;
                await _backoff(failure, ++retries, limit);
                if (stopped) return;
                await check(functions: functions);
                if (stopped) return;
                request = await reserve();
                if (stopped) {
                  try {
                    await ledger?.discardUnsent(request.meter.id);
                  } catch (_) {
                    unsaved = true;
                  }
                  return;
                }
              }
            case _Action.seal:
              // No adapter events may alter a batch while we await storage.
              _activeStep = null;
              imageLabel = request!.seal();
              calls = request.calls.isEmpty ? const [] : List.of(request.calls);
            case _Action.images:
              final images = request!.stream.images.values.toList();
              await onImages?.call(images);
              if (!stopped) imageLabel?.call();
            case _Action.validate:
              try {
                calls = executor.validate(schedule.step, calls);
              } finally {
                // Keep the actual deduplicated plan, or the rejected batch
                // if validation stopped execution before the first call.
                capture?.planTools(
                  calls.map((c) => (c.id, c.name, c.arguments)),
                );
              }
            case _Action.save:
              await _save(dispatched!, '成功');
              dispatched = null;
            case _Action.execute:
              results = await executor.execute(
                calls,
                onStart: capture?.toolStarted,
                onComplete: capture?.toolCompleted,
              );
              // A terminal display batch has no external result to interpret.
              // Save, validation and all card callbacks have already completed.
              if (!stopped &&
                  results.length == calls.length &&
                  calls.isNotEmpty &&
                  calls.last.input['final'] == true &&
                  calls.every((call) => call.name == 'show_result')) {
                if (request!.output.toString().trim().isEmpty) {
                  delta(
                    calls
                        .map((call) => call.input['title'] as String)
                        .join('、'),
                  );
                }
                return;
              }
            case _Action.append:
              api.appendResults(request!, calls, results);
              if (schedule.step == 0 &&
                  g.protocol == 'responses' &&
                  !g.persistent &&
                  !g.replayHosted &&
                  request.output.isEmpty &&
                  calls.length == 1 &&
                  calls.single.name == 'local_time' &&
                  calls.single.input.isEmpty) {
                initialClock = (id: calls.single.id, output: results.single);
              }
              request = null;
              calls = const [];
            case _Action.done:
              return;
            case _Action.stopped:
              capture?.stopTools(cancelled: true);
              return;
            case _Action.discard:
              try {
                await ledger?.discardUnsent(request!.meter.id);
              } catch (_) {
                unsaved = true;
              }
              return;
            case _Action.incomplete:
              throw const Problem('未收到完整流式回复', code: 'incomplete');
            case _Action.failed:
              throw request!.stream.failure!;
            case _Action.invalid:
              throw const Problem('请求调度状态无效');
          }
          schedule.advance(stopped, request: request, calls: calls);
        }
      } catch (error) {
        if (schedule.action == _Action.validate ||
            schedule.action == _Action.execute) {
          capture?.stopTools(
            cancelled: stopped,
            rejected: schedule.action == _Action.validate,
            error: describe(error),
            code: switch (error) {
              Problem() => error.code,
              BudgetExceeded() => 'budget',
              _ => 'tool',
            },
          );
        }
        schedule.advance(stopped, request: request, threw: true);
        if (stopped) return;
        // The stream error takes precedence over a secondary SDK exception.
        final failure = request?.stream.failure;
        if (dispatched != null && failure != null) {
          throw failure;
        }
        rethrow;
      } finally {
        _activeStep = null;
        request?.stream.close();
        if (dispatched != null) {
          await _save(
            dispatched,
            stopped ? '已停止' : '失败',
            reason: stopped
                ? 'stopped'
                : request?.stream.failure?.code ?? 'incomplete',
          );
        }
      }
    } catch (error) {
      if (stopped) return;
      failedRun = true;
      activity.failRunning(describe(error));
      rethrow;
    } finally {
      trace?.endTurn(stopped: stopped, failed: failedRun);
      _cancelMcp = null;
      _kimi?.close();
      _kimi = null;
      _api = null;
      await api.close();
    }
  }
}
