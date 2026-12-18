import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/config_page.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/settings/config_document.dart';
import 'package:material_ui/material_ui.dart';

class _SettingsVault extends Vault {
  bool badPrevious = false;
  final values = <String, dynamic>{
    'history': ['untouched'],
  };
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async {
    if (name == 'config_previous' && badPrevious) throw const FormatException();
    return values[name];
  }

  @override
  Future<void> save(String name, Object data) async {
    values[name] = jsonDecode(jsonEncode(data));
    if (name == 'config_previous') badPrevious = false;
  }
}

void main() {
  test(
    'A semantic error navigates to the right provider, despite repeated paths in strings',
    () {
      const text = r'''{
      "items": [
        {"url": "https://example.test", "model": "ok", "prompt":"\"model\":\"x\""},
        {"url": "https://second.test",
         "model": "m", "models":["m", "m"]}
      ]
    }''';
      expect(
        () => checkConfigText(text),
        throwsA(
          isA<ConfigIssue>()
              .having(
                (issue) => issue.message,
                '位置',
                contains('第 5 行 · items[1].models[1]'),
              )
              .having((issue) => issue.offset, '光标', text.lastIndexOf('"m"')),
        ),
      );
    },
  );

  testWidgets(
    'A private draft is concealed in the app switcher and remains editable',
    (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = const Size(844, 390);
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
      addTearDown(w.view.resetViewInsets);
      final book = Book([const Gateway(key: 'sample-key')]);
      await w.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: ConfigPage(
            () => book,
            (_) async {},
            _SettingsVault(),
            useFilePicker: true,
          ),
        ),
      );
      for (final button in ['编辑 JSON', '显示密钥并编辑']) {
        await w.tap(find.text(button));
        await w.pumpAndSettle();
      }
      await w.enterText(find.byType(TextField), '{"key":"sample-key",');
      w.view.viewInsets = const FakeViewPadding(bottom: 235);
      await w.pumpAndSettle();
      await w.tap(find.text('校验'));
      await w.pumpAndSettle();
      expect(find.textContaining('JSON 语法错误'), findsOneWidget);
      w.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await w.pump();
      expect(
        find.textContaining('sample-key', findRichText: true),
        findsNothing,
      );
      w.view.resetViewInsets();
      w.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await w.pumpAndSettle();
      await w.tap(find.text('显示密钥并编辑'));
      await w.pumpAndSettle();
      expect(
        w.widget<TextField>(find.byType(TextField)).controller!.text,
        '{"key":"sample-key",',
      );
    },
  );

  testWidgets(
    'Hidden keys stay out of the preview and failed saves keep the draft',
    (w) async {
      final vault = _SettingsVault();
      var book = Book([const Gateway(key: 'sample-key')]);
      final original = book;
      final prior = Book([const Gateway(label: 'earlier')]).toJson();
      vault.values['config_previous'] = prior;
      var attempt = 0;
      await w.pumpWidget(
        MaterialApp(
          home: ConfigPage(
            () => book,
            (next) async {
              attempt++;
              if (attempt == 1) throw StateError('sample-key');
              if (attempt == 2) return;
              book = next;
            },
            vault,
            useFilePicker: true,
          ),
        ),
      );
      Future<void> tap(String label) async {
        final button = find.text(label);
        expect(button, findsOneWidget);
        await w.ensureVisible(button);
        await w.tap(button);
        await w.pumpAndSettle();
      }

      await tap('编辑 JSON');
      expect(
        find.textContaining('sample-key', findRichText: true),
        findsNothing,
      );
      await tap('显示密钥并编辑');
      final input = find.byType(TextField);
      String draft() => w.widget<TextField>(input).controller!.text;
      expect(draft(), contains('sample-key'));
      await w.enterText(input, '{\n"items": [}');
      await tap('校验');
      expect(find.textContaining('第 2 行'), findsOneWidget);
      await w.enterText(
        input,
        '{"items":[{"url":"https://demo.test","model":"m"}],"index":1}',
      );
      await tap('保存');
      expect(find.textContaining('index 供应商下标越界'), findsOneWidget);
      expect(book, same(original));
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      await tap('取消');
      expect(draft(), contains('"index":1'));
      await w.enterText(
        input,
        '{"items":[{"url":"https://demo.test","model":"m"}]}',
      );
      await tap('格式化');
      final formatted = draft();
      expect(formatted, contains('\n'));
      await tap('保存');
      await tap('应用');
      expect(book, same(original));
      expect(draft(), formatted);
      expect(vault.values['config_previous'], prior);
      expect(
        find.textContaining('sample-key', findRichText: true),
        findsNothing,
      );
      await tap('保存');
      await tap('应用');
      expect(book, same(original));
      expect(draft(), formatted);
      expect(vault.values['config_previous'], prior);
      // A corrupt recovery file must not prevent replacing it with a valid copy.
      vault.badPrevious = true;
      await tap('保存');
      await tap('应用');
      expect(book.active.model, 'm');
      await tap('恢复上次配置');
      await tap('恢复');
      expect(book.active.key, 'sample-key');
      expect(vault.values['history'], ['untouched']);
      expect(
        jsonEncode(vault.values['config_previous']),
        isNot(contains('untouched')),
      );
    },
  );
}
