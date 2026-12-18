import 'dart:async';
import 'dart:io';
import 'native_core.dart';
import 'desktop_api.dart';
import 'dart:ffi';
import 'dart:convert';
import 'package:ffi/ffi.dart';
import 'package:aimux/aimux.dart';
import 'package:aimux/typed_model.dart';
import 'data.dart';
import 'meter.dart';
import 'transport.dart';

String calculate(String expression) {
  final bytes = utf8.encode(expression);
  if (bytes.length > 256) return '表达式过长';
  final fn = openCore()
      .lookupFunction<
        Double Function(Pointer<Uint8>, UintPtr),
        double Function(Pointer<Uint8>, int)
      >('luma_calculate');
  final p = calloc<Uint8>(bytes.length + 1);
  try {
    p.asTypedList(bytes.length).setAll(0, bytes);
    final n = fn(p, bytes.length);
    return n.isFinite
        ? n.toString().replaceFirst(RegExp(r'\.0$'), '')
        : '无法计算，请检查表达式或除数';
  } finally {
    calloc.free(p);
  }
}

const tools = [
  {
    'type': 'function',
    'name': 'calculate',
    'description':
        'Calculate a numeric expression. Supports + - * / and parentheses.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'expression': {'type': 'string'},
      },
      'required': ['expression'],
      'additionalProperties': false,
    },
  },
  {
    'type': 'function',
    'name': 'local_time',
    'description': 'Return local date and time on this device.',
    'inputSchema': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'additionalProperties': false,
    },
  },
];

class Problem implements Exception {
  final String message;
  Problem(this.message);
  @override
  String toString() => message;
}

String describe(Object error) {
  if (error is Problem) return error.message;
  final msg = error.toString().toLowerCase();
  if (msg.contains('401') ||
      msg.contains('403') ||
      msg.contains('unauthor') ||
      msg.contains('api key')) {
    return '鉴权失败，请检查 API Key 和访问权限';
  }
  if (msg.contains('429')) return '请求受限，请检查额度或稍后重试';
  if (msg.contains('404')) return '找不到接口，请核对供应商路径、协议与模型 ID';
  if (msg.contains('timeout') || msg.contains('timed out')) {
    return '等待回复超时，请检查网络后重试';
  }
  if (msg.contains('400') || msg.contains('422')) return '供应商拒绝请求，请核对模型或尝试关闭工具';
  return '请求未完成，请检查供应商、网络与流式协议';
}

class Agent {
  static Aimux? _sdk;
  final Ledger? ledger;
  bool unsaved = false;
  Agent([this.ledger]);
  OpsHandle? _abort;
  bool stopped = false;
  final _desktop = DesktopApi();
  void stop() {
    _desktop.stop();
    stopped = true;
    final h = _abort;
    if (h != null && !h.isClosed) _sdk?.abort(h);
  }

  Future<void> run(
    Gateway g,
    List<Json> messages,
    void Function(String) delta,
    void Function(String) note, {
    bool test = false,
  }) async {
    // AIMux normalizes away the raw output items and reasoning fields
    // required for stateless continuations on these APIs.
    if (!Platform.isAndroid ||
        g.persistent ||
        g.kimiSearch ||
        (g.localTools && !g.responses && !g.active.openAI)) {
      await _desktop.run(
        g,
        messages,
        delta,
        note,
        test: test,
        ledger: ledger,
        saveFailed: () => unsaved = true,
      );
      return;
    }
    final sdk = _sdk ??= await Aimux.open();
    final transport = await Transport.open(
      g,
      note: (s) {
        if (!stopped) note(s);
      },
    );
    final handles = <OpsHandle>[];
    Future<OpsHandle> make(String op, Json params, [OpsHandle? parent]) async {
      final r = await sdk.call(op, handle: parent, params: params) as Map;
      final h = sdk.adopt(r['handle']);
      handles.add(h);
      return h;
    }

    try {
      final p = await make('provider.create', {
        'package': g.responses ? 'openai' : 'openai_compatible',
        'settings': {
          'baseUrl': transport.url,
          'apiKey': transport.token,
          if (!g.responses) ...{'name': 'custom', 'includeUsage': true},
        },
      });
      final model = await make('provider.model', {
        'method': g.responses ? 'responses' : 'chat',
        'modelId': g.model,
      }, p);
      _abort = await make('abort.create', {});
      for (int step = 0; step < 5 && !stopped; step++) {
        final calls = <Json>[];
        var printed = false;
        final params = {
          'prompt': messages,
          'abort': _abort!.wireId,
          'options': {
            'maxRetries': 0,
            if (!test) 'instructions': g.instructions,
            if (g.localTools && !test && step < 4) 'tools': tools,
          },
        };
        final meter = Meter(g, test);
        transport.next = meter;
        try {
          await ledger?.add(meter.finish('进行中'));
        } catch (_) {
          unsaved = true;
        }
        if (stopped) {
          try {
            await ledger?.add(meter.finish('已停止'));
          } catch (_) {
            unsaved = true;
          }
          return;
        }
        meter.clock
          ..reset()
          ..start();
        bool finished = false;
        try {
          final stream = TypedModel(sdk, model).streamText(params);
          await for (final event in stream.timeout(
            Duration(seconds: test ? 30 : 100),
          )) {
            if (stopped) return;
            final e = event.toJson();
            switch (e['type']) {
              case 'finish-step':
                meter.usage(e['usage'] ?? {});
                meter.responseId = e['response']?['id'];
                meter.returnedModel = e['response']?['modelId'];
              case 'finish':
                meter.usage(e['totalUsage'] ?? {});
              case 'text-delta':
                final s = e['text'] as String;
                if (s.isNotEmpty) {
                  meter.first ??= meter.clock.elapsedMilliseconds;
                  delta(s);
                  printed = true;
                }
              case 'tool-call':
                if (e['providerExecuted'] != true) {
                  calls.add({
                    'type': 'tool-call',
                    'toolCallId': e['toolCallId'],
                    'toolName': e['toolName'],
                    'input': e['input'],
                  });
                }
              case 'error':
                throw StateError(e['error'].toString());
            }
          }
          finished = printed || calls.isNotEmpty;
        } finally {
          try {
            await ledger?.add(
              meter.finish(
                stopped
                    ? '已停止'
                    : finished
                    ? '成功'
                    : '失败',
              ),
            );
          } catch (_) {
            unsaved = true;
          }
        }
        if (calls.isEmpty) {
          if (!printed) throw Problem('没有收到文本，请确认模型支持当前流式协议');
          return;
        }
        if (!g.localTools || test || calls.length > 8 || step >= 4) {
          throw Problem('已达到工具调用限制');
        }
        appendTools(calls, messages, note);
      }
    } finally {
      _abort = null;
      await transport.close();
      for (final h in handles.reversed) {
        await h.close();
      }
    }
  }
}

void appendTools(
  List<Json> calls,
  List<Json> messages,
  void Function(String) note,
) {
  final results = <Json>[];
  for (final c in calls) {
    final name = c['toolName'];
    final input = c['input'];
    String result;
    if (name == 'local_time') {
      final now = DateTime.now();
      result = '$now ${now.timeZoneName}';
      note('本地时间 · ${now.toString().substring(0, 16)}');
    } else if (name == 'calculate' &&
        input is Map &&
        input['expression'] is String) {
      final expr = input['expression'] as String;
      result = calculate(expr);
      note('计算器 · $expr = $result');
    } else {
      throw Problem('模型请求了不可用的工具');
    }
    results.add({
      'type': 'tool-result',
      'toolCallId': c['toolCallId'],
      'toolName': name,
      'output': {'type': 'text', 'value': result},
    });
  }
  messages.addAll([
    {'role': 'assistant', 'content': calls},
    {'role': 'tool', 'content': results},
  ]);
}
