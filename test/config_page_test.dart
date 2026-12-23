import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/config_page.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/settings/config_document.dart';
import 'package:luma_agent/file_vault.dart';

import 'support/test_page.dart';
import 'support/viewports.dart';

class _ConfigVault extends FileVault {
  _ConfigVault() : super(Directory('app-private'));
  final data = <String, Object>{};

  @override
  Future<dynamic> read(String name) async => data[name];

  @override
  Future<void> save(String name, Object value) async {
    data[name] = value;
  }
}

void main() {
  setUpMobileViewport();

  test('配置导入能读取跨分片的中文并拒绝超限或损坏内容', () async {
    const text = '{"name":"测试"}';
    final bytes = utf8.encode(text);
    expect(
      await readConfigStream(Stream.fromIterable(bytes.map((b) => [b]))),
      text,
    );
    await expectLater(
      readConfigStream(Stream.value([0xff])),
      throwsFormatException,
    );
    await expectLater(
      readConfigStream(
        Stream.fromIterable([
          List.filled(4194304, 32),
          [32],
        ]),
      ),
      throwsA(isA<ConfigIssue>()),
    );
  });
  final vault = _ConfigVault();
  final path = vault.file('gateway').path;

  testWidgets('Android hides the private path and confirms before importing', (
    tester,
  ) async {
    var book = Book.read(null);
    final original = book;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Vault.channel, (call) async {
      expect(call.method, 'importConfig');
      return jsonEncode({
        'items': [
          {
            'url': 'https://example.org/v1',
            'model': 'demo',
            'prompt': 'legacy role',
          },
        ],
      });
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Vault.channel, null));
    await tester.pumpWidget(
      TestPage(
        home: ConfigPage(
          () => book,
          (next) async {
            book = next;
          },
          vault,
          useFilePicker: true,
        ),
      ),
    );
    expect(find.text(path), findsNothing);
    expect(find.textContaining('重新加载'), findsNothing);
    expect(find.text('导出配置'), findsOneWidget);
    for (final action in ['取消', '应用']) {
      await tester.tap(find.text('导入配置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('example.org'), findsOneWidget);
      expect(book, same(original));
      expect(vault.data, isEmpty);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(book.active.model, 'demo');
    expect(book.active.prompt, isEmpty);
    expect(find.text('配置已载入'), findsOneWidget);
    expect(vault.data['config_previous'], original.toJson());
  });

  testWidgets('Desktop shows the editable path and reload action', (
    tester,
  ) async {
    await tester.pumpWidget(
      TestPage(
        home: ConfigPage(
          () => Book.read(null),
          (_) async {},
          vault,
          useFilePicker: false,
        ),
      ),
    );
    expect(find.text(path), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(find.text('导出配置'), findsNothing);
  });
}
