import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/rollout.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/features/diagnostics/trace_page.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/history.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_page.dart';
import '../support/viewports.dart';

class _MemoryPicker extends FilePickerPlatform {
  Uint8List? saved;
  String? name;
  String? type;
  bool cancel = false;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (cancel) return null;
    name = fileName;
    type = mimeType;
    saved = bytes;
    return Uri.file(fileName);
  }
}

class _Log extends RolloutLog {
  _Log() : super(Directory.systemTemp);
  String? cleared;
  bool fail = false;

  @override
  Future<List<Json>> read(String session) async => [];

  @override
  Future<RolloutPages> pages(String session) async =>
      RolloutPages(null, [], (_) async => []);

  @override
  Future<void> clear([String? session]) async {
    if (fail) throw const FileSystemException();
    cleared = session;
  }
}

class _Vault extends FileVault {
  _Vault() : super(Directory.systemTemp);
  final _log = _Log();

  @override
  _Log get log => _log;

  @override
  Future<dynamic> read(String name) async => null;

  @override
  Future<List> loadRows() async => [];
}

void main() {
  setUpMobileViewport();
  testWidgets('打开日志只加载可见轮次，搜索仍可到达末轮', (w) async {
    final vault = _Vault();
    final thread = Thread('https://example.invalid');
    final turns = [
      for (var i = 0; i < 45; i++) Turn('问题$i', 'demo')..answer = '尾部回答$i',
    ];
    final reads = <String>[];
    final pages = TurnPages([for (final t in turns) t.id], (id) {
      reads.add(id);
      return turns.firstWhere((t) => t.id == id);
    });
    thread.deferTurns(pages, {});
    final ledger = Ledger(vault);
    addTearDown(ledger.dispose);
    await w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showTracePage(ctx, thread, ledger),
              child: const Text('看日志'),
            ),
          ),
        ),
      ),
    );
    await w.tap(find.text('看日志'));
    await w.pumpAndSettle();
    expect(find.text('保存 JSONL 文件'), findsOneWidget);
    expect(pages.loaded.length, lessThan(15));
    expect(reads, contains(turns.first.id));
    expect(reads.length, lessThan(15));
    expect(reads, isNot(contains(turns.last.id)));
    await w.enterText(find.byType(EditableText).first, '尾部回答44');
    await w.pumpAndSettle();
    expect(find.textContaining('尾部回答44', findRichText: true), findsWidgets);
    expect(pages.loaded.length, lessThan(15));
    expect(reads, contains(turns.last.id));
    await w.enterText(find.byType(EditableText).first, '问题');
    await w.pumpAndSettle();
    expect(find.text('1 / 90'), findsOneWidget);
    await w.tap(find.byTooltip('上一个事件'));
    await w.pumpAndSettle();
    expect(find.text('90 / 90'), findsOneWidget);
    expect(find.textContaining('问题44', findRichText: true), findsWidgets);
    await w.enterText(find.byType(EditableText).first, '');
    await w.pumpAndSettle();
    expect(find.text('1  session_meta'), findsOneWidget);
  });

  for (final size in Viewports.all) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('日志搜索与返回在 $size 字号 $scale 下可用', (w) async {
        w.useViewport(size);
        w.useAccessibility(scale: scale);
        final vault = _Vault();
        final thread = Thread('https://example.invalid')
          ..turns.addAll([
            Turn('开头', 'demo')..answer = '回答',
            Turn('末尾', 'demo')..answer = '内容',
          ]);
        final ledger = Ledger(vault);
        addTearDown(ledger.dispose);
        await w.pumpWidget(
          TestPage(
            dark: scale != 1.0,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showTracePage(ctx, thread, ledger),
                  child: const Text('看日志'),
                ),
              ),
            ),
          ),
        );
        await w.tap(find.text('看日志'));
        await w.pumpAndSettle();
        expect(find.text('保存 JSONL 文件').hitTestable(), findsOneWidget);
        expect(find.byTooltip('返回').hitTestable(), findsOneWidget);
        final field = find.byType(EditableText).first;
        await w.enterText(field, '末尾');
        await w.pumpAndSettle();
        expect(find.text('1 / 2'), findsOneWidget);
        expect(find.byTooltip('下一个事件').hitTestable(), findsOneWidget);
        await w.tap(find.byTooltip('下一个事件'));
        await w.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);
        expect(find.byTooltip('复制事件').hitTestable(), findsOneWidget);
        await w.tap(find.byTooltip('返回'));
        await w.pumpAndSettle();
        expect(find.text('看日志').hitTestable(), findsOneWidget);
      });
    }
  }

  testWidgets('真实日志损坏行保留原始位置且不泄漏残片', (w) async {
    final root = Directory.systemTemp.createTempSync('luma-source-lines-');
    addTearDown(() => root.deleteSync(recursive: true));
    final vault = FileVault(root);
    final thread = Thread('https://example.invalid');
    final ledger = Ledger(vault);
    addTearDown(ledger.dispose);
    late File file;
    await w.runAsync(() async {
      final line = event(
        'event_msg',
        {'type': 'note', 'text': '后续可读'},
        '2026-12-28T03:00:00Z',
        {'sessionId': thread.id},
      );
      await vault.log.append(thread.id, [line]);
      file = root.listSync(recursive: true).whereType<File>().single;
      await file.writeAsString(
        '\nsecret-fragment\n${jsonEncode(line)}\n',
        mode: FileMode.append,
      );
    });
    final before = file.readAsBytesSync();
    await w.pumpWidget(
      TestPage(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showTracePage(ctx, thread, ledger),
              child: const Text('看日志'),
            ),
          ),
        ),
      ),
    );
    await w.tap(find.text('看日志'));
    for (
      var i = 0;
      i < 100 && find.text('保存 JSONL 文件').evaluate().isEmpty;
      i++
    ) {
      await w.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await w.pump(const Duration(milliseconds: 30));
    }
    await w.pumpAndSettle();
    expect(find.text('保存 JSONL 文件'), findsOneWidget);
    expect(find.textContaining('第 4 行'), findsOneWidget);
    expect(
      find.textContaining('secret-fragment', findRichText: true),
      findsNothing,
    );
    await w.enterText(find.byType(EditableText).first, '后续可读');
    await w.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(file.readAsBytesSync(), before);
  });

  test('分页读取仅取当前轮，保持跨轮累计、脱敏、顺序并拒绝已改写的内容', () async {
    final root = await Directory.systemTemp.createTemp('luma-page-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final store = TraceStore(vault);
    final thread = Thread('https://example.invalid');
    final at = '2026-12-28T03:00:00Z';
    final events = <Json>[];
    for (var i = 1; i <= 3; i++) {
      final turn = Turn('用户$i', 'demo')..answer = '私密值 回答$i';
      thread.turns.add(turn);
      events.add(
        event(
          'event_msg',
          {
            'type': 'token_count',
            'info': {
              'last_token_usage': {'input_tokens': i},
            },
          },
          at,
          {
            'sessionId': thread.id,
            'turnId': turn.id,
            'id': '$i',
            'state': '成功',
          },
        ),
      );
    }
    await vault.log.append(thread.id, events.reversed.toList());
    const secrets = ['私密值'];
    final reference = await store.preview(thread, [], secrets: secrets);
    final pages = await store.openPages(thread, [], secrets: secrets);
    final first = (await pages.page(0)).files.values.single;
    expect(first, contains('回答1'));
    expect(first, isNot(contains('回答2')));
    expect(first, isNot(contains('私密值')));
    final snapshot = await pages.collect();
    expect(snapshot.files, reference.files);
    expect(snapshot.missing, reference.missing);
    expect(snapshot.missingUsage, reference.missingUsage);
    expect(
      snapshot.files.values.single,
      contains('"total_token_usage":{"input_tokens":6}'),
    );
    final file = root.listSync(recursive: true).whereType<File>().single;
    final text = await file.readAsString();
    await file.writeAsString(
      text.replaceFirst('"input_tokens":3', '"input_tokens":9'),
    );
    await expectLater(pages.collect(), throwsFormatException);
    await expectLater(
      store.openPages(Thread('', temporary: true), []),
      throwsStateError,
    );
  });

  test('长日志复用用量扫描，跳过截断 UTF-8，文件追加后刷新定位', () async {
    final root = await Directory.systemTemp.createTemp('luma-index-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final thread = Thread('https://example.invalid');
    final a = Turn('第一轮', 'demo'), b = Turn('第二轮', 'demo');
    thread.turns.addAll([a, b]);
    Json note(Turn t, String value) => event(
      'event_msg',
      {'type': 'note', 'text': value},
      '2026-12-28T03:00:00Z',
      {'sessionId': thread.id, 'turnId': t.id},
    );
    await vault.log.append(thread.id, [note(a, '开头'), note(b, '尾' * 90000)]);
    final file = root.listSync(recursive: true).whereType<File>().single;
    await file.writeAsBytes([0xe4, 0xb8, 10], mode: FileMode.append);
    await vault.log.append(thread.id, [note(b, '末尾')]);
    await vault.loadRows();
    expect(vault.damagedRowCount, 1);
    final store = TraceStore(vault);
    final pages = await store.openPages(thread, []);
    expect(pages.damage, ['文件 1 第 4 行']);
    final first = await pages.page(0);
    expect(first.files.values.single.length, lessThan(2000));
    expect((await pages.page(1)).files.values.single, contains('末尾'));
    await vault.log.append(thread.id, [note(b, '追加事件')]);
    expect(
      (await pages.collect()).files.values.single,
      isNot(contains('追加事件')),
    );
    final current = await store.openPages(thread, []);
    expect((await current.collect()).files.values.single, contains('追加事件'));
  });

  test('保存 Rollout JSONL 沿用预览文件名、版本和真实工具调用，取消不写入', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final picker = _MemoryPicker();
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    final root = await Directory.systemTemp.createTemp('luma-export-');
    addTearDown(() => root.delete(recursive: true));
    final store = TraceStore(FileVault(root));
    const g = Gateway(key: 'key-omit-123', prompt: '合成系统指令');
    final turn = Turn('问题', 'demo')..answer = '旧回答';
    turn.regenerate('demo', endpoint: g.url);
    turn.answer = '新回答';
    turn.finish();
    final thread = Thread(g.url)
      ..turns.add(turn)
      ..draft = '尚未发送';
    final meter = Meter(
      g,
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    );
    final trace = store.forThread(thread)!.begin(meter, 0)!;
    trace.sent(
      utf8.encode(
        jsonEncode({
          'instructions': g.instructions,
          'temperature': 0.65,
          'model': g.model,
        }),
      ),
    );
    trace.receive(
      utf8.encode(
        'data: {"type":"response.output_text.delta","delta":"新回答","api_key":"key-omit-123"}\n\n',
      ),
    );
    trace.end();
    final row = meter.finish('成功');
    trace.finish(row.data);
    trace.planTools([('call_1', 'lookup', '{"query":"公开资料"}')]);
    trace.toolStarted(0, 'lookup');
    trace.toolCompleted(0, '检索结果');
    final preview = await store.preview(thread, [row]);
    final pages = await store.openPages(thread, [row]);
    expect((await pages.collect()).files, preview.files);
    final file = preview.files.entries.single;
    picker.cancel = true;
    expect(await saveTraceJsonl(preview), isFalse);
    expect(picker.saved, isNull);
    picker.cancel = false;
    expect(await saveTraceJsonl(preview), isTrue);
    expect(picker.name, file.key);
    expect(picker.name, startsWith('rollout-'));
    expect(picker.name, endsWith('.jsonl'));
    expect(picker.type, 'application/jsonl');
    final body = utf8.decode(picker.saved!);
    expect(body, file.value);
    expect(preview.writeFailed, isFalse);
    expect(preview.incomplete, 0);
    final records = const LineSplitter()
        .convert(body)
        .map((s) => jsonDecode(s) as Json)
        .toList();
    expect(records.first['type'], 'session_meta');
    final items = records.where((e) => e['type'] == 'response_item');
    final messages = items.where((e) => e['payload']['type'] == 'message');
    expect(messages.map((e) => e['payload']['content'][0]['text']), [
      '问题',
      '旧回答',
      '新回答',
    ]);
    final request = items
        .where((e) => e['luma']['id'] == meter.id)
        .map((e) => e['payload'] as Json);
    expect(
      request.singleWhere(
        (p) => p['role'] == 'assistant',
      )['content'][0]['text'],
      '新回答',
    );
    final call = request.singleWhere((p) => p['type'] == 'function_call');
    final result = request.singleWhere(
      (p) => p['type'] == 'function_call_output',
    );
    expect(call['call_id'], 'call_1');
    expect(result['call_id'], call['call_id']);
    expect(result['output'], '检索结果');
    for (final secret in [
      '尚未发送',
      'key-omit-123',
      '合成系统指令',
      'temperature',
      'response.output_text.delta',
    ]) {
      expect(body, isNot(contains(secret)));
    }
  });

  test('单笔请求导出不会从普通历史补入旧记录缺失的问答', () async {
    final root = await Directory.systemTemp.createTemp('luma-scope-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final store = TraceStore(vault);
    final turn = Turn('未记录的问题', 'demo')..answer = '未记录的回答';
    final thread = Thread('https://example.invalid')..turns.add(turn);
    final row = Meter(
      const Gateway(),
      false,
      sessionId: thread.id,
      turnId: turn.id,
      attemptId: turn.current.id,
    ).finish('成功');
    expect(store.forThread(thread), isNotNull);
    await vault.putRow(row.data);
    final preview = await store.preview(thread, [row], requestId: row.id);
    expect(preview.requests, 0);
    expect(preview.missing, 1);
    final body = preview.files.values.single;
    expect(body, contains('token_count'));
    expect(body, isNot(contains(turn.question)));
    expect(body, isNot(contains(turn.answer)));
  });

  testWidgets('全屏查看会话 JSON，搜索超长内容尾部，导出不修改原账', (w) async {
    final vault = _Vault();
    final thread = Thread('https://example.invalid')
      ..turns.add(Turn('保留问题', 'demo')..answer = '保留回答');
    thread.turns.single.usage.add({'sessionId': thread.id, 'id': '1'});
    final ledger = Ledger(vault)
      ..rows.addAll([
        RecordRow({'id': '1', 'sessionId': thread.id, 'state': '成功'}),
        RecordRow({'id': '2', 'sessionId': 'other', 'state': '成功'}),
      ]);
    addTearDown(ledger.dispose);
    await w.pumpWidget(
      TestPage(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTracePage(context, thread, ledger),
              child: const Text('打开记录'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String text) async {
      await w.tap(find.text(text));
      await w.pumpAndSettle();
    }

    await tap('打开记录');
    expect(find.text('保存 JSONL 文件'), findsOneWidget);
    expect(find.textContaining('rollout-'), findsOneWidget);
    expect(find.text('清除调试记录'), findsNothing);
    expect(find.text('导出会话'), findsOneWidget);
    expect(find.byType(EditableText), findsWidgets);
    expect(vault.log.cleared, isNull);
    expect(ledger.forSession(thread.id), hasLength(1));
    expect(ledger.forSession('other'), hasLength(1));
    expect(thread.turns.single.answer, '保留回答');
  });

  testWidgets('超过一万二千字符仍能搜索最后一条并查看缩进 JSON', (w) async {
    final body = [
      jsonEncode({'type': 'response_item', 'text': '字' * 13000}),
      jsonEncode({'type': 'event_msg', 'value': '尾部记录'}),
    ].join('\n');
    await w.pumpWidget(TestPage(home: Scaffold(body: RolloutViewer(body))));
    await w.enterText(find.byType(EditableText).first, '尾部记录');
    await w.pumpAndSettle();
    expect(
      find.textContaining('  "value": "尾部记录"', findRichText: true),
      findsWidgets,
    );
    expect(find.textContaining('12,000'), findsNothing);
    expect(find.byTooltip('复制事件').hitTestable(), findsOneWidget);
  });

  testWidgets('日志查看支持折叠、损坏行及跨事件前后查找', (w) async {
    final body = [
      '{"type":"first","label":"match"}',
      'invalid',
      '{"type":"last","label":"match"}',
    ].join('\n');
    await w.pumpWidget(TestPage(home: Scaffold(body: RolloutViewer(body))));
    expect(find.textContaining('无法解析'), findsOneWidget);
    await w.tap(find.text('1  first'));
    await w.pumpAndSettle();
    expect(
      find.textContaining('"type": "first"', findRichText: true),
      findsNothing,
    );
    await w.enterText(find.byType(EditableText).first, 'match');
    await w.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await w.tap(find.byTooltip('下一个事件'));
    await w.pumpAndSettle();
    expect(find.text('3  last'), findsOneWidget);
    await w.tap(find.byTooltip('上一个事件'));
    await w.pumpAndSettle();
    expect(find.text('1  first'), findsOneWidget);
  });

  test('多会话 ZIP 只含预览中的普通与归档日志，脱敏全部供应商并隔离临时会话', () async {
    final picker = _MemoryPicker();
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    final root = await Directory.systemTemp.createTemp('luma-archive-');
    addTearDown(() => root.delete(recursive: true));
    final vault = FileVault(root);
    final store = TraceStore(vault);
    final ledger = Ledger(vault);
    addTearDown(ledger.dispose);
    final book = Book(const [
      Gateway(id: 'a', key: 'demo-private-one'),
      Gateway(id: 'b', key: 'demo-private-two'),
    ]);
    final normal = Thread('https://example.invalid')
      ..turns.add(Turn('普通问题 demo-private-one', 'test')..answer = '普通回答')
      ..draft = '私有草稿';
    final archived = Thread('https://example.invalid')
      ..archived = true
      ..turns.add(Turn('归档问题', 'test')..answer = '归档回答 demo-private-two');
    final temporary = Thread('https://example.invalid', temporary: true)
      ..turns.add(Turn('临时内容', 'test'));
    await vault.putRow({
      'id': '101',
      'sessionId': normal.id,
      'turnId': normal.turns.single.id,
      'time': DateTime.utc(2024, 10, 2).millisecondsSinceEpoch,
      'state': '成功',
      'model': 'demo',
      'in': 12,
      'out': 4,
      'total': 16,
    });
    await expectLater(
      TraceArchive.prepare(store, ledger, [normal, temporary], book: book),
      throwsStateError,
    );
    final prepared = await TraceArchive.prepare(store, ledger, [
      normal,
      archived,
      normal,
    ], book: book);
    expect(prepared.entries, hasLength(2));
    expect(prepared.entries.first.title, isNot(contains(book.active.key)));
    normal.turns.first.answer = '预览后又生成的内容';
    final bytes = await prepared.zip();
    picker.cancel = true;
    expect(await saveTraceArchive(bytes), isFalse);
    expect(picker.saved, isNull);
    picker.cancel = false;
    expect(await saveTraceArchive(bytes), isTrue);
    expect(picker.type, 'application/zip');
    expect(picker.name, endsWith('.zip'));
    final files = ZipDecoder().decodeBytes(picker.saved!).files;
    expect(files.map((f) => f.name), prepared.entries.map((e) => e.path));
    expect(files.first.name, startsWith('sessions/2024/10/02/rollout-'));
    expect(files.last.name, startsWith('archived_sessions/rollout-'));
    for (final (i, file) in files.indexed) {
      expect(file.name, endsWith('.jsonl'));
      final text = utf8.decode(file.content);
      expect(text, prepared.entries[i].preview.files.values.single);
      final lines = const LineSplitter()
          .convert(text)
          .map((line) => jsonDecode(line) as Json)
          .toList();
      expect(lines.first['type'], 'session_meta');
      expect(text, contains(i == 0 ? '普通回答' : '归档回答'));
      expect(text, isNot(contains(i == 0 ? '归档回答' : '普通回答')));
      for (final raw in [
        'demo-private-one',
        'demo-private-two',
        '私有草稿',
        '临时内容',
        '预览后又生成的内容',
      ]) {
        expect(text, isNot(contains(raw)));
      }
    }
  });

  for (final size in Viewports.all) {
    testWidgets('多选导出只包含命中的对话，按对话去重，返回保留选择 $size', (w) async {
      w.useViewport(size);
      if (size == Viewports.desktop) w.useAccessibility(scale: 1.3);
      final first = Thread('https://example.invalid')
        ..turns.add(Turn('匹配一', 'demo')..answer = '旧回答')
        ..turns.add(Turn('匹配二', 'demo'));
      final archived = Thread('https://example.invalid')
        ..archived = true
        ..turns.add(Turn('匹配三', 'demo'));
      final other = Thread('https://example.invalid')
        ..turns.add(Turn('其他内容', 'demo'));
      List<Thread>? exported;
      final ledger = Ledger(_Vault());
      addTearDown(ledger.dispose);
      await w.pumpWidget(
        TestPage(
          home: History(
            [first, archived, other],
            (_) async => false,
            onExportSelected: (context, threads) async {
              exported = threads;
              await showTraceArchivePage(
                context,
                threads,
                ledger,
                book: Book.read(null),
              );
            },
          ),
        ),
      );
      Future<void> tap(String tip) async {
        final button = find.byTooltip(tip).hitTestable();
        expect(button, findsOneWidget);
        await w.tap(button);
        await w.pumpAndSettle();
      }

      await w.enterText(find.byType(TextField), '匹配');
      await w.pumpAndSettle();
      await tap('多选');
      await tap('导出所选');
      expect(exported, isNull);
      await tap('全选当前结果');
      await tap('导出所选');
      expect(exported, [first, archived]);
      expect(find.text('导出所选对话'), findsOneWidget);
      expect(find.textContaining('个人信息'), findsOneWidget);
      final warning = find.textContaining('缺少用量记录');
      expect(warning.hitTestable(), findsOneWidget);
      expect(w.getRect(warning).right, lessThanOrEqualTo(size.width));
      expect(find.text('其他内容'), findsNothing);
      expect(find.textContaining('archived_sessions/'), findsOneWidget);
      expect(find.text('保存 ZIP 文件').hitTestable(), findsOneWidget);
      await w.tap(find.text('匹配一'));
      await w.pumpAndSettle();
      await w.enterText(find.byType(EditableText).first, '匹配二');
      await w.pumpAndSettle();
      expect(find.byTooltip('复制事件'), findsOneWidget);
      await w.tap(find.text('匹配一'));
      await w.pumpAndSettle();
      expect(find.textContaining('匹配二'), findsNothing);
      await tap('返回');
      expect(find.text('已选 2'), findsOneWidget);
    });
  }

  testWidgets('历史操作导出整段对话，入口不再生成 Markdown', (tester) async {
    final thread = Thread('https://example.invalid')
      ..turns.add(Turn('问题', 'm')..answer = '回答');
    Thread? selected;
    await tester.pumpWidget(
      TestPage(
        home: History(
          [thread],
          (_) async => true,
          save: (_) async => true,
          onExport: (_, t) async {
            selected = t;
          },
        ),
      ),
    );
    await tester.tap(find.byTooltip('对话操作'));
    await tester.pumpAndSettle();
    expect(find.text('导出 Markdown'), findsNothing);
    await tester.tap(find.text('导出会话'));
    await tester.pumpAndSettle();
    expect(selected, same(thread));
  });
}
