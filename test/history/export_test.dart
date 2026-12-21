import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/features/diagnostics/trace_page.dart';
import 'package:luma_agent/services/diagnostics/trace_store.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/history.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

class _MemoryPicker extends FilePickerPlatform {
  Uint8List? saved;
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
    expect(fileName, endsWith('.zip'));
    expect(mimeType, 'application/zip');
    saved = bytes;
    return Uri.file(fileName);
  }
}

void main() {
  test('ZIP 导出取消不写入，保存的文件关联参数、系统提示词、脱敏响应与全部回答版本', () async {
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
      utf8.encode('data: {"text":"新回答","api_key":"key-omit-123"}\n\n'),
    );
    trace.end();
    final row = meter.finish('成功');
    trace.finish(row.data);
    final bytes = await (await store.preview(thread, [row])).zip();
    picker.cancel = true;
    expect(await saveTraceZip(bytes), isFalse);
    expect(picker.saved, isNull);
    picker.cancel = false;
    expect(await saveTraceZip(bytes), isTrue);
    final zip = ZipDecoder().decodeBytes(picker.saved!);
    String read(String name) => utf8.decode(zip.findFile(name)!.content);
    expect(read('conversation.json'), contains('旧回答'));
    expect(read('conversation.json'), contains('新回答'));
    expect(read('conversation.json'), isNot(contains('尚未发送')));
    final folder = 'requests/${meter.id}';
    expect(read('$folder/request.json'), contains('0.65'));
    expect(read('$folder/prompts.json'), contains('合成系统指令'));
    expect(read('$folder/events.jsonl'), contains('新回答'));
    expect(read('$folder/response.txt'), isNot(contains('key-omit-123')));
  });

  testWidgets('历史操作导出整段对话，入口不再生成 Markdown', (tester) async {
    final thread = Thread('https://example.invalid')
      ..turns.add(Turn('问题', 'm')..answer = '回答');
    Thread? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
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
    await tester.tap(find.text('导出对话记录'));
    await tester.pumpAndSettle();
    expect(selected, same(thread));
  });
}
