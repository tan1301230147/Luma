import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/history.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

class _MemoryPicker extends FilePickerPlatform {
  String? saved;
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
    expect(fileName, endsWith('.md'));
    expect(mimeType, 'text/markdown');
    saved = utf8.decode(bytes);
    return Uri.file(fileName);
  }
}

void main() {
  testWidgets('Markdown 导出取消后不写入，系统选择器和剪贴板使用同一份正文', (tester) async {
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = call.arguments['text'];
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final picker = _MemoryPicker();
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    final thread = Thread('https://example.org')
      ..turns.add(Turn('问题', 'demo')..answer = '**答案**')
      ..draft = '尚未发送';

    await tester.pumpWidget(
      MaterialApp(
        theme: design(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => exportThread(ctx, thread),
              child: const Text('导出'),
            ),
          ),
        ),
      ),
    );

    Future<void> choose(String option) async {
      await tester.tap(find.text('导出'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }

    picker.cancel = true;
    await choose('保存为 .md 文件');
    expect(picker.saved, isNull);
    expect(clipboard, isNull);
    expect(find.text('已保存 Markdown'), findsNothing);
    picker.cancel = false;
    await choose('保存为 .md 文件');
    expect(picker.saved, contains('**答案**'));
    expect(picker.saved, isNot(contains(thread.draft)));
    await choose('复制 Markdown');
    expect(clipboard, picker.saved);
  });
}
