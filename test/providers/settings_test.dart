import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/models.dart';
import 'package:luma_agent/settings.dart';
import 'package:luma_agent/features/providers/catalog_page.dart';
import 'package:luma_agent/features/settings/effort_panel.dart';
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
      localizationsDelegates: const [PrismChineseDelegate()],
      theme: design(),
      home: Settings(_value, Ledger(FileVault(Directory('unused')))),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Chat cannot enable search disabled in the model', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [PrismChineseDelegate()],
        home: Scaffold(
          body: EffortPanel(_value.withTools(['function']), search: true),
        ),
      ),
    );
    expect(find.text('联网搜索'), findsNothing);
  });
  testWidgets(
    'On a narrow screen a visible key is concealed after app switch',
    (t) async {
      t.view.physicalSize = const Size(320, 730);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [PrismChineseDelegate()],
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
      await t.scrollUntilVisible(
        find.text('函数调用'),
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(t, find.text('函数调用'));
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
        ('Claude', 'Claude Messages', 'claude-sonnet-5-5'),
        ('Gemini', 'Gemini API', 'gemini-4-carbon'),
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
          localizationsDelegates: const [PrismChineseDelegate()],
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

  testWidgets(
    'Large text on narrow screens keeps suspended selections and draft guard',
    (t) async {
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [PrismChineseDelegate()],
          theme: design(dark: true),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              textScaler: const TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const ModelEditor(_value, defaultModel),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('基础配置'), findsOneWidget);
      await tap(t, find.text('本地工具'));
      await tap(t, find.text('Python 沙箱'));
      await tap(t, find.text('API 工具'));
      await tap(t, find.text('函数调用'));
      expect(find.text('请先在 API 工具中开启函数调用'), findsOneWidget);
      await tap(t, find.text('本地工具'));
      LumaSwitchRow toggle(String name) =>
          t.widget(find.widgetWithText(LumaSwitchRow, name));
      expect(toggle('获取本地时间').value, isTrue);
      expect(toggle('获取本地时间').onChanged, isNull);
      expect(toggle('Python 沙箱').value, isFalse);
      await tap(t, find.text('API 工具'));
      await tap(t, find.text('函数调用'));
      await tap(t, find.text('本地工具'));
      expect(toggle('获取本地时间').onChanged, isNotNull);
      expect(toggle('Python 沙箱').value, isFalse);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('放弃修改？'), findsOneWidget);
      await tap(t, find.text('取消'));
      expect(toggle('Python 沙箱').value, isFalse);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('Edited supplier drafts require discard confirmation', (t) async {
    await settings(t);
    await t.enterText(
      find.widgetWithText(LumaField, _value.url),
      'https://test.invalid',
    );
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('放弃修改？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(find.text('https://test.invalid'), findsOneWidget);
  });

  testWidgets(
    'Model editor keeps custom budgets and tools across tabs and save',
    (t) async {
      await settings(t);
      await tap(t, find.byTooltip('编辑模型 $defaultModel'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('输入预算'), findsNothing);
      expect(find.text('256K'), findsOneWidget);
      expect(find.text('64K'), findsOneWidget);
      expect(
        t
            .widget<LumaChoice>(find.widgetWithText(LumaChoice, '128K'))
            .onSelected,
        isNotNull,
      );
      expect(find.text('可用上限 128K'), findsOneWidget);
      expect(find.textContaining('1K = 1000 Tokens'), findsOneWidget);
      expect(find.text('1M'), findsOneWidget);
      expect(find.byType(LumaField), findsOneWidget);
      await tap(t, find.text('自定义').first);
      await tap(t, find.text('自定义').last);
      final fields = find.byType(LumaField);
      expect(fields, findsNWidgets(3));
      await t.enterText(fields.at(1), '16');
      await t.enterText(fields.last, '32');
      await t.pumpAndSettle();
      expect(find.textContaining('小于上下文窗口'), findsOneWidget);
      await tap(t, find.text('API 工具'));
      await tap(t, find.text('工具搜索'));
      await tap(t, find.text('保存'));
      expect(find.textContaining('小于上下文窗口'), findsOneWidget);
      await t.enterText(fields.at(1), '128');
      await t.enterText(fields.last, '8.5');
      await t.pumpAndSettle();
      await tap(t, find.text('本地工具'));
      await tap(t, find.text('获取本地时间'));
      await tap(t, find.text('保存'));
      await tap(t, find.byTooltip('编辑模型 $defaultModel'));
      expect(find.text('128'), findsOneWidget);
      expect(find.text('8.5'), findsOneWidget);
      await tap(t, find.text('API 工具'));
      expect(
        t
            .widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '工具搜索'))
            .value,
        isFalse,
      );
      await tap(t, find.text('本地工具'));
      expect(
        t
            .widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '获取本地时间'))
            .value,
        isFalse,
      );
      expect(_value.uses('local_time'), isTrue);
    },
  );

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
          localizationsDelegates: const [PrismChineseDelegate()],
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
      await t.enterText(find.byType(prism.SearchField), 'model-199');
      await t.pumpAndSettle();
      expect(find.textContaining('model-199'), findsWidgets);
    },
  );

  testWidgets(
    'Fetching models needs confirmation when reusing a key at a new URL',
    (t) async {
      await settings(t);
      final url = find.widgetWithText(LumaField, _value.url);
      await t.enterText(url, 'https://changed.invalid/v1');
      await t.pumpAndSettle();
      expect(find.text('拉取模型'), findsOneWidget);
      await tap(t, find.text('拉取模型'));
      expect(find.text('确认更换供应商'), findsOneWidget);
      expect(find.textContaining('changed.invalid'), findsWidgets);
      await tap(t, find.text('取消'));
      expect(find.text('拉取模型'), findsOneWidget);
      final key = find.widgetWithText(LumaField, 'API Key');
      await t.enterText(key, 'replacement');
      await t.enterText(key, ' ${_value.key} ');
      await tap(t, find.text('能力测试'));
      expect(find.text('确认更换供应商'), findsOneWidget);
      await tap(t, find.text('取消'));
    },
  );

  testWidgets('Individual probes require consent before billing', (t) async {
    await settings(t);
    expect(find.text('能力测试'), findsOneWidget);
    await tap(t, find.text('能力测试'));
    await tap(t, find.text('函数调用'));
    expect(find.textContaining('可能产生'), findsWidgets);
    expect(find.text('开始测试'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(find.text('函数调用'), findsOneWidget);
  });

  testWidgets('切换模型只展示模型与等宽分类，最近按供应商分组', (t) async {
    t.view.physicalSize = const Size(375, 730);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [PrismChineseDelegate()],
        theme: design(),
        home: Scaffold(
          body: Chooser(
            Book([
              _value,
              const Gateway(
                label: '第二家',
                models: [defaultModel, 'second'],
                recent: ['second'],
              ),
            ]),
          ),
        ),
      ),
    );
    expect(find.byType(EditableText), findsNothing);
    expect(find.text('添加供应商'), findsNothing);
    expect(find.byTooltip('编辑供应商'), findsNothing);
    expect(find.byTooltip('删除供应商'), findsNothing);
    expect(find.text(defaultModel), findsNWidgets(2));
    final bar = t.getRect(find.byType(prism.SegmentedControl<String>));
    expect(bar.left, t.getTopLeft(find.text('切换模型')).dx);
    expect(bar.right, 375 - bar.left);
    final centers = [
      for (final label in ['全部', '收藏', '最近']) t.getCenter(find.text(label)).dx,
    ];
    expect(centers[1] - centers[0], closeTo(centers[2] - centers[1], 1));
    await tap(t, find.text('最近'));
    expect(find.text('第二家'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('example.invalid'), findsNothing);
    expect(find.text(defaultModel), findsNothing);
    await tap(t, find.text('全部'));
    expect(find.text('example.invalid'), findsOneWidget);
    expect(find.byTooltip('收藏 another'), findsOneWidget);
  });

  testWidgets('Assistant model picker still filters by ID', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [PrismChineseDelegate()],
        home: Scaffold(
          body: Chooser(Book([_value]), assistantDefault: ('', '')),
        ),
      ),
    );
    expect(find.byType(prism.SearchField), findsOneWidget);
    await t.enterText(find.byType(prism.SearchField), 'ANOTH');
    await t.pumpAndSettle();
    expect(find.text(defaultModel), findsNothing);
    expect(find.text('another'), findsOneWidget);
    expect(find.byTooltip('收藏 another'), findsNothing);
    expect(find.text('跟随当前模型'), findsOneWidget);
  });
}
