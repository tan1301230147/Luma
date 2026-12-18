import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/models.dart';
import 'package:luma_agent/settings.dart';
import 'package:luma_agent/features/providers/catalog_page.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';

const _value = Gateway(
  url: 'https://example.invalid/v1',
  key: 'synthetic',
  models: [defaultModel, 'another'],
);

Future<void> tap(WidgetTester t, Finder target) async {
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> settings(WidgetTester t) async {
  t.view.physicalSize = const Size(420, 1024);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      theme: design(),
      home: Settings(_value, Ledger(FileVault(Directory('unused')))),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'On a narrow screen a visible key is concealed after app switch',
    (t) async {
      t.view.physicalSize = const Size(320, 730);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: design(dark: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Settings(_value, Ledger(FileVault(Directory('unused')))),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byTooltip('显示密钥'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(t, find.byTooltip('显示密钥'));
      expect(find.byTooltip('隐藏密钥'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pumpAndSettle();
      expect(find.byTooltip('显示密钥'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.scrollUntilVisible(
        find.text('能力测试'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(t, find.text('能力测试'));
      await tap(t, find.text('代码解释器'));
      await tap(t, find.text('取消'));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Native presets show matching endpoints and clear the previous key',
    (t) async {
      await settings(t);
      var previous = 'OpenAI';
      for (final (label, protocol, model) in [
        ('Claude · Anthropic', 'Claude Messages', 'claude-sonnet-5-5'),
        ('Gemini · Google', 'Gemini API', 'gemini-4-carbon'),
      ]) {
        await tap(t, find.text(previous));
        await tap(t, find.text(label));
        await tap(t, find.text('切换'));
        expect(find.text(protocol), findsOneWidget);
        expect(find.text(model), findsOneWidget);
        await tap(t, find.byTooltip('显示密钥'));
        expect(find.text('synthetic'), findsNothing);
        previous = label;
      }
    },
  );

  testWidgets(
    'Marking a favorite keeps the picker open and leaves the default untouched',
    (t) async {
      var book = Book([_value]);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Chooser(
              book,
              onFavorite: (i, id) async {
                book = book.put(i, book.items[i].toggleFavorite(id));
              },
            ),
          ),
        ),
      );
      await tap(t, find.byTooltip('收藏 another'));
      await tap(t, find.text('收藏'));
      expect(find.text('another'), findsOneWidget);
      expect(find.text(defaultModel), findsNothing);
      expect(book.active.defaultId, defaultModel);
      expect(book.active.favorites, ['another']);
      await tap(t, find.byTooltip('取消收藏 another'));
      expect(book.active.favorites, isEmpty);
      expect(find.text('another'), findsNothing);
    },
  );

  testWidgets('Edited supplier drafts require discard confirmation', (t) async {
    await settings(t);
    await t.enterText(
      find.widgetWithText(TextFormField, _value.url),
      'https://test.invalid',
    );
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('放弃修改？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(find.text('https://test.invalid'), findsOneWidget);
  });

  testWidgets('Budget editor enforces combined token cap on a small screen', (
    t,
  ) async {
    t.view.physicalSize = const Size(375, 750);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: design(dark: true),
        home: const Scaffold(body: ModelDialog(_value, defaultModel)),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('上下文与预算'));
    await t.enterText(find.byType(TextFormField).at(0), '5000');
    await t.enterText(find.byType(TextFormField).at(1), '4900');
    await t.enterText(find.byType(TextFormField).at(2), '200');
    await t.pumpAndSettle();
    expect(find.textContaining('不能超过上下文窗口'), findsOneWidget);
    await tap(t, find.text('应用'));
    expect(find.byType(TextFormField), findsNWidgets(3));
    await t.enterText(find.byType(TextFormField).at(2), '100');
    await t.pumpAndSettle();
    await tap(t, find.text('应用'));
    expect(find.textContaining('输入 4900 · 输出 100'), findsOneWidget);
  });

  testWidgets(
    'Large text and keyboard on a short screen preserve batch controls',
    (t) async {
      t.view.physicalSize = const Size(740, 375);
      t.view.devicePixelRatio = 1;
      t.view.viewInsets = const FakeViewPadding(bottom: 175);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
      await t.pumpWidget(
        MaterialApp(
          theme: design(dark: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.6),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: CatalogPage({
            for (var i = 0; i < 200; i++)
              'long.provider.example.namespace/gpt-test-model-$i':
                  const ModelOptions(),
          }, {}),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.enterText(find.byType(TextField), 'model-199');
      await t.pumpAndSettle();
      expect(find.textContaining('model-199'), findsWidgets);
    },
  );

  testWidgets(
    'Fetching models needs confirmation when reusing a key at a new URL',
    (t) async {
      await settings(t);
      final url = find.widgetWithText(TextFormField, _value.url);
      await t.enterText(url, 'https://changed.invalid/v1');
      await t.pumpAndSettle();
      expect(find.text('拉取模型'), findsOneWidget);
      await tap(t, find.text('拉取模型'));
      expect(find.text('确认更换供应商'), findsOneWidget);
      expect(find.textContaining('changed.invalid'), findsWidgets);
      await tap(t, find.text('取消'));
      expect(find.text('拉取模型'), findsOneWidget);
    },
  );

  testWidgets('Individual probes require consent before billing', (t) async {
    await settings(t);
    expect(find.text('能力测试'), findsOneWidget);
    await tap(t, find.text('能力测试'));
    await tap(t, find.text('代码解释器'));
    expect(find.textContaining('可能产生'), findsWidgets);
    expect(find.text('开始测试'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(find.text('代码解释器'), findsOneWidget);
  });

  testWidgets('Model picker filters by ID and supports marking favorites', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(home: Scaffold(body: Chooser(Book([_value])))),
    );
    expect(find.byType(TextField), findsOneWidget);
    await t.enterText(find.byType(TextField), 'ANOTH');
    await t.pumpAndSettle();
    expect(find.text(defaultModel), findsNothing);
    expect(find.text('another'), findsOneWidget);
    expect(find.byTooltip('收藏 another'), findsOneWidget);
  });
}
