import 'dart:async';

import 'package:aimux/aimux.dart' show Aimux, OpsHandle;
import 'package:aimux/typed_model.dart';

import '../../data.dart';
import '../../services/agent/model_api.dart';
import '../../services/agent/problem.dart';
import '../../services/agent/tool_executor.dart';
import '../../services/attachments/aimux.dart';
import '../../transport.dart';
import 'aimux_loader.dart';

class AimuxApi extends ModelApi {
  static Future<Aimux>? _shared;
  late final Aimux _sdk;
  Transport? _transport;
  final _handles = <OpsHandle>[];
  // Provider signatures are required only while continuing this request.
  // Never send them to the conversation or billing callbacks.
  final _reasoning = <String, StringBuffer>{};
  final _signatures = <String, Map>{};
  final _signed = <Json>[];
  final _callOptions = <String, Json>{};
  OpsHandle? _abort;
  late OpsHandle _model;

  AimuxApi(Gateway g, List<Json> history, bool test)
    : super(g, aimuxMessages(history), test);

  @override
  Iterable<Json> get extraPrompt => _transport?.replayContext ?? const [];

  @override
  void stop() {
    stopped = true;
    final handle = _abort;
    if (handle != null && !handle.isClosed) _sdk.abort(handle);
    // An idle upstream may never send another frame. Closing the loopback
    // releases the native read immediately, even when the provider is silent.
    unawaited(_transport?.close());
  }

  Future<void> _open() async {
    final opening = _shared ??= openAimux();
    try {
      _sdk = await opening;
    } catch (_) {
      if (identical(_shared, opening)) _shared = null;
      rethrow;
    }
    if (stopped) return;
    final g = gateway;
    final transport = _transport = await Transport.open(g);
    Future<OpsHandle> make(String op, Json params, [OpsHandle? parent]) async {
      final result = await _sdk.call(op, handle: parent, params: params) as Map;
      final handle = _sdk.adopt(result['handle']);
      _handles.add(handle);
      return handle;
    }

    final provider = await make('provider.create', {
      'package': transport.route.package,
      'settings': {
        'baseUrl': transport.url,
        'apiKey': transport.token,
        if (g.protocol == 'chat') ...{'name': 'custom', 'includeUsage': true},
      },
    });
    _model = await make('provider.model', {
      'method': transport.route.method,
      'modelId': transport.route.modelId ?? g.model,
    }, provider);
  }

  @override
  Future<void> send(ModelStep step) async {
    if (_transport == null) await _open();
    if (stopped) return;
    _reasoning.clear();
    _signatures.clear();
    _signed.clear();
    _callOptions.clear();
    final state = step.stream;
    final abort = _abort = _sdk.adopt(
      (await _sdk.call('abort.create', params: {}) as Map)['handle'],
    );
    _handles.add(abort);
    if (stopped) return;
    _transport!.begin(state, test: test);
    final limit = !test && gateway.persistent
        ? const Duration(hours: 24)
        : Duration(seconds: test ? 30 : gateway.streamIdleTimeoutSeconds);
    Timer? idle;
    void reset() {
      idle?.cancel();
      idle = Timer(limit, () {
        if (stopped || state.closed) return;
        state.failure ??= ConnectionProblem(
          '已连续 ${limit.inSeconds} 秒未收到流式事件',
          code: 'stream_timeout',
          streaming: true,
        );
        _transport?.cancelStep(state);
        _sdk.abort(abort);
      });
    }

    state.onEvent = reset;
    reset();
    try {
      final stream = TypedModel(_sdk, _model).streamText({
        'prompt': input,
        'abort': abort.wireId,
        'options': {
          'maxRetries': 0,
          // For Responses Ask, sendBody supplies top-level instructions.
          // Passing them here as well would duplicate them in input.
          if (!test && !(gateway.responses && step.meter.askPurpose != null))
            'instructions': step.meter.g.instructions,
          if (step.functions.isNotEmpty) 'tools': step.functions,
        },
      });
      // SDK events can omit valid SSE records. Only the raw event observer
      // owns the idle clock, so there is no shorter competing SDK timer.
      await for (final event in stream) {
        if (stopped) return;
        observe(step, event.toJson());
      }
    } finally {
      idle?.cancel();
      state.onEvent = null;
      _abort = null;
      _handles.remove(abort);
      await abort.close();
    }
  }

  void observe(ModelStep step, Json e) {
    if (stopped || step.stream.closed) return;
    final meter = step.meter;
    final state = step.stream;
    switch (e['type']) {
      case 'finish-step':
      case 'finish':
        meter.usage(e['totalUsage'] ?? e['usage'] ?? {});
        meter.responseId ??= e['response']?['id'];
        meter.returnedModel ??= e['response']?['modelId'];
        state.failure ??= finishProblem(e['finishReason']);
      case 'reasoning-start':
      case 'reasoning-delta':
      case 'reasoning-end':
        if (gateway.protocol != 'anthropic') break;
        // AIMux delivers redactedData at start and a signature in an
        // otherwise empty delta, before the matching reasoning-end.
        final metadata = e['providerMetadata']?['anthropic'];
        if (metadata is Map &&
            (metadata['signature'] is String ||
                metadata['redactedData'] is String)) {
          _signatures[e['id']] = metadata;
        }
        if (e['type'] == 'reasoning-delta') {
          _reasoning.putIfAbsent(e['id'], StringBuffer.new).write(e['text']);
        }
        if (e['type'] != 'reasoning-end') break;
        final options = _signatures.remove(e['id']);
        final thought = _reasoning.remove(e['id']);
        if (options != null) {
          _signed.add({
            'type': 'reasoning',
            'text': thought?.toString() ?? '',
            'providerOptions': {'anthropic': options},
          });
        }
      case 'text-delta':
        step.emit(e['text']);
      case 'tool-call':
        if (e['providerExecuted'] != true) {
          if (e['invalid'] == true) {
            state.failure ??= const Problem('工具调用无效，请检查名称和参数', code: 'tool');
            break;
          }
          final options = e['providerMetadata']?['google'];
          if (gateway.protocol == 'gemini' &&
              options is Map &&
              options['thoughtSignature'] is String) {
            _callOptions[e['toolCallId']] = {
              'google': {'thoughtSignature': options['thoughtSignature']},
            };
          }
          step.calls.add(ToolCall(e['toolCallId'], e['toolName'], e['input']));
        }
      case 'error':
        throw state.failure ?? providerProblem(e['error']);
    }
  }

  // A new run may reuse an ID. Only remove complete clock pairs from
  // earlier turns. Calls within this run are checked by ToolExecutor.
  void _dropConflictingClocks(Set<String> ids) {
    final question = input.lastIndexWhere((m) => m['role'] == 'user');
    for (var i = question - 2; i >= 0; i--) {
      final id = _clockId(input[i], 'assistant', 'tool-call');
      if (id != null &&
          ids.contains(id) &&
          _clockId(input[i + 1], 'tool', 'tool-result') == id) {
        input.removeRange(i, i + 2);
        i--;
      }
    }
  }

  static String? _clockId(Json message, String role, String type) {
    if (message['role'] != role) return null;
    if (message['content'] case [
      {
        'type': final kind,
        'toolName': 'local_time',
        'toolCallId': final String id,
      },
    ] when kind == type) {
      return id;
    }
    return null;
  }

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) {
    if (gateway.protocol == 'responses' && calls.isNotEmpty) {
      _dropConflictingClocks(calls.map((call) => call.id).toSet());
    }
    input.addAll([
      {
        'role': 'assistant',
        'content': [
          ..._signed,
          if (step.output.isNotEmpty)
            {'type': 'text', 'text': step.output.toString()},
          for (final call in calls)
            {
              'type': 'tool-call',
              'toolCallId': call.id,
              'toolName': call.name,
              'input': call.input,
              'providerOptions': ?_callOptions[call.id],
            },
        ],
      },
      {
        'role': 'tool',
        'content': [
          for (final (i, call) in calls.indexed)
            {
              'type': 'tool-result',
              'toolCallId': call.id,
              'toolName': call.name,
              'output': {'type': 'text', 'value': results[i]},
            },
        ],
      },
    ]);
  }

  @override
  Future<void> close() async {
    _abort = null;
    try {
      await _transport?.close();
    } finally {
      for (final handle in _handles.reversed) {
        await handle.close();
      }
    }
  }
}
