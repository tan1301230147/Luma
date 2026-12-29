import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> checkTextEditing(WidgetTester tester, Finder field) async {
  await tester.showKeyboard(field);
  final config = tester.testTextInput.setClientArgs!;
  expect(config['inputType']['name'], 'TextInputType.text');
  expect(config['obscureText'], isFalse);
  expect(config['enableSuggestions'], isTrue);
  final state = tester.state<EditableTextState>(field);
  final controller = state.widget.controller;
  tester.testTextInput.updateEditingValue(
    const TextEditingValue(
      text: 'zhong',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 0, end: 5),
    ),
  );
  await tester.pump();
  expect(controller.value.composing, const TextRange(start: 0, end: 5));
  tester.testTextInput.enterText('中文');
  await tester.pump();
  expect(controller.text, '中文');

  String? copied;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
    if (call.method == 'Clipboard.getData') return {'text': copied};
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  controller.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
  state.copySelection(SelectionChangedCause.keyboard);
  await tester.pump();
  expect(copied, '中文');
  controller.clear();
  await state.pasteText(SelectionChangedCause.keyboard);
  await tester.pump();
  expect(controller.text, '中文');
}
