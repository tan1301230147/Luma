import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/attachments/attachments.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

void main() {
  late TraceStore store;
  late FileVault vault;
  late Directory dir;
  late Thread a, b;
  late DateTime now;
  const g = Gateway(
    key: 'synthetic-credential',
    url: 'https://example.invalid',
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('luma-trace-');
    addTearDown(() => dir.delete(recursive: true));
    now = DateTime.utc(2026, 12, 21);
    vault = FileVault(dir);
    store = TraceStore(vault, now: () => now);
    Thread make(String text) =>
        Thread(g.url)..turns.add(Turn(text, 'demo')..answer = '已完成');
    a = make('甲方');
    b = make('乙方');
  });
  Meter meter(Thread t) => Meter(
    g,
    false,
    sessionId: t.id,
    turnId: t.turns.last.id,
    attemptId: t.turns.last.current.id,
  );
  test('缓存诊断只保留同轮前缀和键的比较，导出不含缓存键', () async {
    final run = store.forThread(a)!;
    for (var step = 0; step < 2; step++) {
      final m = meter(a);
      final capture = run.begin(m, step)!;
      capture.sent(
        utf8.encode(
          jsonEncode({
            'input': [
              {'role': 'user', 'content': 'test'},
              if (step > 0) {'type': 'function_call'},
            ],
            'tools': [],
            'prompt_cache_key': 'synthetic-cache-raw',
          }),
        ),
      );
      capture.receive(
        utf8.encode(
          'data: {"type":"response.completed","response":{"prompt_cache_key":"response-key-$step"}}\n\n',
        ),
      );
      capture.end();
      capture.finish(m.finish('成功').data);
    }
    final traces = await store.read(a.id);
    final last = traces.singleWhere((t) => t['step'] == 1);
    expect(last['contextReuse'], containsPair('sameInputPrefix', true));
    expect(last['contextReuse'], containsPair('sameTools', true));
    expect(last['contextReuse'], containsPair('sameRequestKey', true));
    expect(last['contextReuse'], containsPair('sameResponseKey', false));
    expect(jsonEncode(traces), isNot(contains('synthetic-cache-raw')));
    expect(jsonEncode(traces), isNot(contains('response-key-')));
    final pack = await store.preview(a, []);
    expect(jsonEncode(pack.files), isNot(contains('response-key-')));
    expect(pack.files.values.single, contains('sameInputPrefix'));
  });
  test('保存每次请求的可读响应，分开保留缓存汇总与归因', () async {
    final m = meter(a);
    final trace = store.forThread(a)!.begin(m, 0)!;
    trace.sent(utf8.encode('{"input":"只回复ok"}'));
    trace.receive(
      utf8.encode(
        'data: {"type":"response.output_text.delta","delta":"o"}\n\n'
        'data: {"type":"response.output_text.delta","delta":"k"}\n\n'
        'data: {"type":"response.completed","response":{"output":[{"content":[{"type":"output_text","text":"ok"}]}],"usage":{"input_tokens":4146,"input_tokens_details":{"cached_tokens":3731},"attribution":{"items":{"a":{"cached_tokens":0}},"request_fields":{"instructions":{"cached_tokens":3968}}}}}}\n\n',
      ),
    );
    trace.end();
    final row = m.finish('成功');
    trace.finish(row.data);
    final saved = (await store.read(a.id)).single;
    expect(saved['assistant'], 'ok');
    expect(saved['cache']['difference'], 237);
    expect(saved['cache']['reported'], 3731);
    final pack = await store.preview(a, [row]);
    expect(pack.files.values.single, contains('response_item'));
  });
  test(
    'Disabling capture prevents a later tool continuation of the same answer',
    () async {
      final run = store.forThread(a)!;
      final m = meter(a);
      final captured = run.begin(m, 0)!;
      captured.sent(utf8.encode('{}'));
      captured.end();
      captured.finish(m.finish('成功').data);
      a.debugLogging = false;
      expect(run.begin(meter(a), 1), isNull);
      expect((await store.read(a.id)).single['id'], m.id);
    },
  );
  test('One request cannot include the rest of its answer version', () async {
    a.debugLogging = true;
    final m = meter(a);
    final x = store.forThread(a)!.begin(m, 0)!;
    final row = m.finish('失败');
    x.finish(row.data);
    a.turns.single.answer = 'later-content';
    a.turns.single.tools.add({'label': 'later-tool'});
    a.turns.single.current.images.add({'name': 'later-image'});
    final single = await store.preview(a, [row], requestId: m.id);
    expect(single.files.values.single, isNot(contains('later-')));
    final turn = await store.preview(a, [row], turnId: a.turns.single.id);
    expect(turn.files.values.single, contains('later-content'));
  });
  test('An old trace temp is ignored but similar names are retained', () async {
    final folder = await Directory('${dir.path}/diagnostics').create();
    final stem = '${folder.path}/trace-${a.id}-1000000000000-123.json.42';
    final stale = await File('$stem.0123456789abcdef.tmp').create();
    final similar = await File('$stem.copy.tmp').create();
    await store.read(a.id);
    expect(await stale.exists(), isTrue);
    expect(await similar.exists(), isTrue);
  });
  test('Split text deltas cannot reconstruct the credential', () async {
    a.debugLogging = true;
    final m = meter(a);
    final x = store.forThread(a)!.begin(m, 0)!;
    x.sent(utf8.encode('{}'));
    for (final text in ['第一段 synthetic-', 'credential 尾段']) {
      x.receive(
        utf8.encode(
          'data: {"type":"response.output_text.delta","delta":"$text"}\n\n',
        ),
      );
    }
    x.end();
    x.finish(m.finish('成功').data);
    expect((await store.read(a.id)).single['assistant'], '第一段 [已脱敏] 尾段');
  });

  test('Text attachments are metadata only in Rollout', () async {
    a.debugLogging = true;
    for (final responses in [false, true]) {
      final m = meter(a);
      final trace = store.forThread(a)!.begin(m, 0)!;
      final part = attachmentPart(
        name: '合成.txt',
        mimeType: 'text/plain',
        bytes: utf8.encode('sensitive-file-content'),
        responses: responses,
      );
      trace.sent(
        utf8.encode(
          jsonEncode({
            'messages': [
              {
                'role': 'user',
                'content': [part],
              },
            ],
          }),
        ),
      );
      trace.receive(utf8.encode('data: [DONE]\n\n'));
      trace.end();
      trace.finish(m.finish('成功').data);
    }
    final captures = await store.read(a.id);
    expect(captures, hasLength(2));
    expect(jsonEncode(captures), isNot(contains('sensitive-file-content')));
    final pack = await store.preview(a, []);
    expect(pack.files.keys.single, endsWith('.jsonl'));
    expect(pack.files.values.single, isNot(contains('sensitive-file-content')));
  });

  test(
    'Private wire content cannot survive partial frames or redaction keys',
    () async {
      a.debugLogging = true;
      final m = meter(a);
      final x = store.forThread(a)!.begin(m, 0)!;
      x.sent(
        utf8.encode(
          jsonEncode({
            'inputs': [
              {
                'type': 'file',
                'file': {'file_data': 'no-blob'},
              },
              {'type': 'text', 'text': 'Authorization: Bearer no-bearer'},
              {'type': 'tool_result', 'content': '{"password":"no-pass"}'},
              {
                'type': 'message',
                'content': 'Cookie: a=no-cookie; b=no-cookie-2',
              },
              {'type': 'input_file', 'file_url': 'no-file-url'},
              {'reasoning_content': 'no-reasoning'},
              {
                'type': 'input_image',
                'image_url': {'url': 'no-nested-url'},
              },
            ],
          }),
        ),
      );
      x.receive(
        utf8.encode(
          'data: {"type":"response.function_call_arguments.delta","delta":"{\\"password\\":\\"no-"}\n\n'
          'data: {"type":"response.function_call_arguments.delta","delta":"split\\"}"}\n\n'
          'data: {"type":"response.reasoning.delta","delta":"no-internal"}\n\n'
          'data: [DONE]\n\n',
        ),
      );
      x.end();
      x.finish(m.finish('成功').data);
      final records = await store.read(a.id);
      expect(jsonEncode(records), isNot(contains('no-')));
      final preview = await store.preview(a, []);
      expect(preview.files.values.single, isNot(contains('no-')));
      expect(preview.files.values.single, contains('turn_context'));
    },
  );
  test(
    'Regular conversations record automatically, explicit opt out survives reload and logs persist until cleared',
    () async {
      expect(store.forThread(a), isNotNull);
      final old = a.toJson()..remove('debugLogging');
      expect(Thread.from(old).debugLogging, isTrue);
      a.debugLogging = false;
      expect(store.forThread(a), isNull);
      expect(Thread.from(jsonDecode(jsonEncode(a))).debugLogging, isFalse);
      expect(
        store.forThread(Thread(g.url, temporary: true)..debugLogging = true),
        isNull,
      );
      a.debugLogging = true;
      expect(Thread.from(jsonDecode(jsonEncode(a))).debugLogging, isTrue);
      final m = meter(a);
      final capture = store.forThread(a)!.begin(m, 0)!;
      capture.sent(utf8.encode('{}'));
      capture.receive(utf8.encode('data: [DONE]\n\n'));
      capture.end();
      capture.finish(m.finish('成功').data);
      expect(await store.read(a.id), hasLength(1));
      expect(await store.read(b.id), isEmpty);
      now = now.add(const Duration(days: 7));
      expect(await TraceStore(vault, now: () => now).read(a.id), hasLength(1));
      expect(a.turns.single.answer, '已完成');
    },
  );
  test('Rollout excludes wire prompts for each protocol', () async {
    a.debugLogging = true;
    for (final (field, value) in <(String, Object)>[
      ('instructions', '最终指令'),
      (
        'system',
        [
          {'type': 'text', 'text': '最终指令'},
        ],
      ),
      (
        'messages',
        [
          {'role': 'developer', 'content': '最终指令'},
          {'role': 'user', 'content': '模拟问题'},
        ],
      ),
      (
        'systemInstruction',
        {
          'parts': [
            {'text': '最终指令'},
          ],
        },
      ),
    ]) {
      final m = meter(a);
      final x = store.forThread(a)!.begin(m, 0)!;
      x.sent(utf8.encode(jsonEncode({field: value, 'model': g.model})));
      x.receive(utf8.encode('data: [DONE]\n\n'));
      x.end();
      final row = m.finish('成功');
      x.finish(row.data);
      final pack = await store.preview(a, [row], requestId: m.id);
      expect(pack.files.values.single, isNot(contains('模拟问题')));
      expect(pack.files.values.single, isNot(contains('最终指令')));
      expect(pack.files.values.single, contains(m.id));
    }
  });
  test(
    'Clearing cancels late writes without touching another session or billing',
    () async {
      a.debugLogging = b.debugLogging = true;
      final first = store.forThread(a)!;
      final ma = meter(a), mb = meter(b);
      final x = first.begin(ma, 0)!;
      final y = store.forThread(b)!.begin(mb, 0)!;
      await vault.putRow({'id': '42'});
      await store.clear(a.id);
      x.finish(ma.finish('已停止').data);
      y.finish(mb.finish('失败').data);
      expect(first.begin(meter(a), 1), isNull);
      expect(await store.read(a.id), isEmpty);
      expect((await store.read(b.id)).single['incomplete'], isTrue);
      expect(await vault.loadRows(), hasLength(1));
    },
  );
  test(
    'Scrub before persistence, preserve split Chinese SSE, versions and scope',
    () async {
      a.debugLogging = true;
      a.turns.single.attachments.add({
        'name': 'photo.png',
        'path': 'private-directory',
        'data': 'private-blob',
      });
      final m = meter(a);
      final x = store.forThread(a)!.begin(m, 0)!;
      x.sent(
        utf8.encode(
          jsonEncode({
            'instructions': '合成提示',
            'authorization': 'forbidden-header',
            'input': [
              {'role': 'user', 'content': '甲方 synthetic-credential'},
              {'type': 'input_image', 'image_url': 'forbidden-data'},
            ],
            'tools': [
              {'name': 'local_time'},
            ],
          }),
        ),
      );
      const body =
          'data: {"type":"response.output_text.delta","delta":"中文","signature":"forbidden-signature"}\r\n\r\n'
          'data: {"type":"response.reasoning_text.delta","delta":"forbidden-internal"}\n\n'
          'data: {"type":"response.completed","response":{"id":"resp_1","usage":{"total_tokens":7},"encrypted_content":"forbidden-cipher"}}\n\n';
      final bytes = utf8.encode(body);
      final n = bytes.indexWhere((b) => b > 127);
      x.receive(bytes.sublist(0, n + 1));
      x.receive(bytes.sublist(n + 1));
      x.end();
      final row = m.finish('成功');
      x.finish(row.data);
      final trace = (await store.read(a.id)).single;
      expect(trace['incomplete'], isFalse);
      final files = await Directory(
        '${dir.path}/sessions',
      ).list(recursive: true).where((f) => f is File).toList();
      expect(
        await (files.single as File).readAsString(),
        isNot(contains('forbidden-')),
      );
      final pack = await store.preview(a, [row], requestId: m.id);
      final all = pack.files.values.single;
      expect(all, contains('中文'));
      expect(all, contains('response_item'));
      expect(all, isNot(contains('合成提示')));
      for (final word in [
        'forbidden-',
        'private-',
        'synthetic-credential',
        '乙方',
      ]) {
        expect(all, isNot(contains(word)));
      }
      expect(pack.files.keys.single, endsWith('.jsonl'));
    },
  );
  test('清除全部用量后，即使新请求已建档，旧采集也不能写回', () async {
    final first = store.forThread(a)!;
    final m = meter(a);
    final x = first.begin(m, 0)!;
    await store.flush();
    await vault.clearRows();
    final next = meter(a);
    store.forThread(a)!.begin(next, 0);
    x.finish(m.finish('成功').data);
    expect((await store.read(a.id)).map((r) => r['id']), [next.id]);
    expect(first.begin(meter(a), 1), isNull);
  });
  test('公开推理摘要及终帧搜索可导出，排除私密字段', () async {
    final m = meter(a);
    final x = store.forThread(a)!.begin(m, 0)!;
    x.sent(utf8.encode('{}'));
    final response = {
      'type': 'response.completed',
      'response': {
        'output': [
          {
            'type': 'reasoning',
            'id': 'r1',
            'summary': [
              {'type': 'summary_text', 'text': '公开摘要'},
            ],
            'encrypted_content': 'secret-raw',
          },
          {
            'type': 'web_search_call',
            'id': 'w1',
            'action': {'type': 'search', 'query': '关键词'},
          },
        ],
      },
    };
    x.receive(utf8.encode('data: ${jsonEncode(response)}\n\n'));
    x.end();
    x.finish(m.finish('成功').data);
    final data = (await store.preview(
      a,
      [],
      requestId: m.id,
    )).files.values.single;
    expect(data, contains('公开摘要'));
    expect(data, contains('关键词'));
    expect(data, isNot(contains('secret-raw')));
  });
}
