import 'dart:convert';
import 'dart:io';
import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/attachments/attachments.dart';
import 'package:luma_agent/style.dart';

class _Memory extends AttachmentStore {
  _Memory() : super(Directory.systemTemp);
  @override
  Future<Uint8List> read(Json item) async => item['kind'] == 'image'
      ? base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        )
      : utf8.encode('合成附件正文');
}

void main() {
  Widget app(Widget child, {bool dark = false}) => MaterialApp(
    theme: design(dark: dark),
    builder: (ctx, child) => MediaQuery(
      data: MediaQuery.of(ctx).copyWith(
        textScaler: const TextScaler.linear(2),
        disableAnimations: true,
      ),
      child: child!,
    ),
    home: Scaffold(body: SafeArea(child: child)),
  );
  const name = '分组讨论记录与下周计划.md';
  final item = <String, dynamic>{'name': name, 'size': 18, 'kind': 'text'};

  testWidgets(
    'draft allows removal, history keeps only preview, including large type',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final size in [const Size(320, 640), const Size(640, 320)]) {
        tester.view.physicalSize = size;
        for (final dark in [false, true]) {
          Json? removed;
          await tester.pumpWidget(
            app(
              AttachmentStrip(
                [item, item],
                onRemove: (v) => removed = v,
                store: _Memory(),
              ),
              dark: dark,
            ),
          );
          final remove = find.byTooltip('移除附件 $name').first;
          final bounds = tester.getSize(remove);
          expect(bounds.width, greaterThanOrEqualTo(48));
          expect(bounds.height, greaterThanOrEqualTo(48));
          await tester.tap(remove);
          expect(removed, same(item));
          await tester.pumpWidget(
            app(AttachmentStrip([item], store: _Memory()), dark: dark),
          );
          expect(find.byTooltip('移除附件 $name'), findsNothing);
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
          expect(find.text('合成附件正文'), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'picker failure offers retry and system cancellation returns no draft',
    (tester) async {
      final oldPicker = FilePickerPlatform.instance;
      final picker = FilePickerAndroid();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = oldPicker);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var tries = 0;
      messenger.setMockMethodCallHandler(picker.methodChannel, (call) async {
        if (++tries == 1) {
          throw PlatformException(code: 'permission', message: 'private error');
        }
        return [];
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(picker.methodChannel, null),
      );
      List<Json>? result = [item];
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await pickAttachments(context, existing: [item]);
              },
              child: const Text('添加'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('选择图片'), findsOneWidget);
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();
      expect(find.text('未能添加附件'), findsOneWidget);
      expect(find.textContaining('private error'), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(tries, 2);
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('image supports zoom and document preview has a save option', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.reset);
    for (final image in [true, false]) {
      final name = image ? '图片.png' : '记录.pdf';
      final item = <String, dynamic>{
        'name': name,
        'kind': image ? 'image' : 'document',
        'size': 42,
      };
      await tester.pumpWidget(
        app(AttachmentStrip([item], store: _Memory()), dark: true),
      );
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      if (image) {
        expect(find.byType(InteractiveViewer), findsOneWidget);
      } else {
        expect(find.text('另存附件'), findsOneWidget);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
