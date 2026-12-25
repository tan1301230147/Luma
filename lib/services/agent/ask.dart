import 'dart:convert';
import 'dart:math' as math;

import '../../data.dart';
import '../../infrastructure/api/aimux_api.dart';
import '../../meter.dart';
import '../diagnostics/trace_store.dart';
import 'activity.dart';
import 'model_api.dart';
import 'problem.dart';

/// One invocation owns one adapter. No conversation history, schedule,
/// tool executor or automatic retry is involved.
final class Ask {
  Ask(this.ledger, {this.createApi = AimuxApi.new});

  final Ledger ledger;
  final ModelApi Function(Gateway, List<Json>, bool) createApi;
  ModelStep? _step;
  ModelApi? _api;
  bool _used = false;
  String? _stopReason;

  void stop({bool timeout = false}) {
    if (_stopReason != null) return;
    _stopReason = timeout ? 'timeout' : 'stopped';
    _step?.stream.close();
    _api?.stop();
  }

  Future<String> run(
    Gateway gateway, {
    required Thread thread,
    required String turnId,
    required AskPurpose purpose,
    required String system,
    required String content,
    required String Function(Json) parse,
  }) async {
    if (_used) throw StateError('每个 Ask 实例只能请求一次');
    _used = true;
    if (_stopReason != null) return '';
    if (thread.temporary ||
        system.trim().isEmpty ||
        content.trim().isEmpty ||
        !gateway.ready ||
        checkUrl(gateway.url) != null ||
        gateway.active.searchOnly) {
      throw const Problem('当前内容或模型不支持单次请求');
    }
    final level = gateway.choices(gateway.model).firstOrNull ?? '';
    if (level == 'persistent') throw const Problem('单次请求不支持持续推理');
    final cap = level.isEmpty || level == 'none' ? 64 : 256;
    final target =
        Gateway.from({
              ...gateway.toJson(),
              'prompt': system,
              'requestMaxRetries': 0,
              'streamMaxRetries': 0,
            })
            .withOptions(
              gateway.options.edit({
                'enabledTools': <String>[],
                'outputBudget': math.min(cap, gateway.outputBudget),
              }),
            )
            .tune(level);
    final messages = <Json>[
      {'role': 'user', 'content': content},
    ];
    await ledger.checkBudget(
      target,
      sessionId: thread.id,
      turnId: turnId,
      messages: messages,
    );
    if (_stopReason != null) return '';
    final meter = Meter(
      target,
      false,
      sessionId: thread.id,
      turnId: turnId,
      askPurpose: purpose,
    );
    final trace = TraceStore.from(ledger.vault)?.forThread(thread);
    final api = _api = createApi(target, messages, false);
    final step = _step = ModelStep(
      meter,
      ToolActivity((_) {}),
      0,
      const [],
      (_) {},
    );
    var dispatched = false;
    String? result;
    String? reason;
    try {
      await ledger.add(meter.finish('进行中'));
      if (_stopReason != null) return '';
      meter.clock
        ..reset()
        ..start();
      dispatched = true;
      await api.send(step);
      if (_stopReason != null) return '';
      if (step.stream.failure case final failure?) throw failure;
      if (!step.stream.ended ||
          step.calls.isNotEmpty ||
          step.stream.images.isNotEmpty) {
        throw const Problem('单次请求未返回完整文本', code: 'incomplete');
      }
      step.emitFinalSuffix();
      final value = jsonDecode(step.output.toString());
      if (value is! Json) throw const FormatException();
      result = parse(value);
      return result;
    } catch (error) {
      if (_stopReason != null) return '';
      reason =
          step.stream.failure?.code ??
          switch (error) {
            Problem() => error.code,
            FormatException() => 'invalid_json',
            _ => 'request',
          };
      if (step.stream.failure case final failure?) throw failure;
      if (error is FormatException || error is Problem) rethrow;
      throw const Problem('单次请求失败');
    } finally {
      step.seal();
      _api = null;
      _step = null;
      try {
        if (dispatched) {
          final state = _stopReason != null
              ? '已停止'
              : result == null
              ? '失败'
              : '成功';
          final row = meter.finish(state);
          trace?.recordAsk(
            meter,
            row,
            result: result,
            reason: _stopReason ?? reason,
          );
          await ledger.add(row);
        } else {
          await ledger.discardUnsent(meter.id);
        }
      } finally {
        await api.close();
      }
    }
  }
}
