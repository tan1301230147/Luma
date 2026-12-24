import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/models.dart';
import 'package:luma_agent/settings.dart';
import 'package:luma_agent/features/providers/catalog_page.dart';
import 'package:luma_agent/features/settings/effort_panel.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

import '../support/interactions.dart';
import '../support/test_page.dart';
import '../support/fixtures.dart' show Memory;
import '../support/viewports.dart';

const _value = Gateway(
  url: 'https://example.invalid/v1',
  key: 'synthetic',
  models: [defaultModel, 'another'],
);

Future<void> settings(WidgetTester t) async {
  await t.pumpWidget(TestPage(home: Settings(_value, Ledger(Memory()))));
  await t.pumpAndSettle();
}

void main() {
  setUpMobileViewport();
  testWidgets('人民币换算默认关闭，切换保留成本', (t) async {
    await settings(t);
    final toggle = find.text('启用人民币换算');
    final field = find.ancestor(
      of: find.text('折扣倍率'),
      matching: find.byType(LumaField),
    );
    expect(field, findsNothing);
    await t.tapVisible(toggle);
    await t.ensureVisible(field);
    await t.enterText(field, '0.11');
    await t.tapVisible(toggle);
    expect(field, findsNothing);
    await t.tapVisible(toggle);
    expect(t.widget<LumaField>(field).controller.text, '0.11');
  });
  testWidgets('编辑重试次数后放弃，重新进入保留原值', (t) async {
    final ledger = Ledger(Memory());
    Gateway? result;
    await t.pumpWidget(
      TestPage(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<Gateway>(
                  MaterialPageRoute(builder: (_) => Settings(_value, ledger)),
                );
              },
              child: const Text('配置'),
            ),
          ),
        ),
      ),
    );
    await t.tapVisible(find.text('配置'));
    final field = find.ancestor(
      of: find.text('连接失败重试（次）'),
      matching: find.byType(LumaField),
    );
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    await t.enterText(field, '2');
    await t.pumpAndSettle();
    expect(t.widget<LumaField>(field).controller.text, '2');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tapVisible(find.text('放弃'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(result, isNull);
    expect(find.byType(Settings), findsNothing);
    await t.tapVisible(find.text('配置'));
    await t.ensureVisible(field);
    await t.pumpAndSettle();
    expect(t.widget<LumaField>(field).controller.text, '5');
  });
  for (final size in Viewports.all) {
    testWidgets('供应商连接参数支持校验与保存 $size', (t) async {
      t.useViewport(size);
      Gateway? saved;
      await t.pumpWidget(
        TestPage(
          home: Settings(
            _value,
            Ledger(Memory()),
            onStart: (g) async {
              saved = g;
              return false;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> change(String label, String text) async {
        final field = find.ancestor(
          of: find.text(label),
          matching: find.byType(LumaField),
        );
        await t.ensureVisible(field);
        await t.pumpAndSettle();
        await t.enterText(
          find.descendant(of: field, matching: find.byType(EditableText)),
          text,
        );
        await t.pumpAndSettle();
      }

      Future<void> save() async {
        final button = find.text('保存配置');
        await t.ensureVisible(button);
        await t.pumpAndSettle();
        await t.tap(button);
        await t.pumpAndSettle();
      }

      final toggle = find.text('启用人民币换算');
      await t.tapVisible(toggle);
      await change('折扣倍率', '0');
      await save();
      expect(saved, isNull);
      expect(find.text('请输入大于 0 的折扣倍率'), findsOneWidget);
      expect(find.text('请输入大于 0 的美元兑人民币汇率'), findsOneWidget);
      await change('美元兑人民币汇率', '7.2');
      await change('折扣倍率', '0.11');
      expect(find.text('每 1 美元额度实际支付 ¥0.792'), findsOneWidget);
      await save();
      expect(saved?.cnyEnabled, isTrue);
      expect(saved?.paymentMultiplier, 0.11);
      expect(saved?.cnyExchangeRate, 7.2);
      saved = null;
      await t.tapVisible(toggle);
      await change('流式空闲超时（秒）', '29');
      await save();
      expect(saved, isNull);
      expect(find.text('请输入 30～1800 的整数'), findsOneWidget);
      await change('流式空闲超时（秒）', '45');
      await change('连接失败重试（次）', '0');
      await change('流式中断重试（次）', '7');
      await save();
      expect(saved?.streamIdleTimeoutSeconds, 45);
      expect(saved?.requestMaxRetries, 0);
      expect(saved?.streamMaxRetries, 7);
      expect(saved?.cnyEnabled, isFalse);
      expect(saved?.paymentMultiplier, 0.11);
      expect(saved?.cnyExchangeRate, 7.2);
      await t.pumpWidget(const SizedBox.shrink());
      final reopened = parseConfig(Book([saved!]).toJson()).active;
      await t.pumpWidget(TestPage(home: Settings(reopened, Ledger(Memory()))));
      await t.pumpAndSettle();
      expect(find.text('折扣倍率'), findsNothing);
      await t.tapVisible(toggle);
      expect(find.text('0.11'), findsOneWidget);
      expect(find.text('7.2'), findsOneWidget);
    });
  }
  testWidgets('Chat cannot enable search disabled in the model', (t) async {
    await t.pumpWidget(
      TestPage(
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
      t.useAccessibility(scale: 2, disableAnimations: true);
      await t.pumpWidget(
        TestPage(dark: true, home: Settings(_value, Ledger(Memory()))),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byTooltip('显示密钥'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tapVisible(find.byTooltip('显示密钥'));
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
      await t.tapVisible(find.text('能力测试'));
      await t.scrollUntilVisible(
        find.text('函数调用'),
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await t.tapVisible(find.text('函数调用'));
      await t.tapVisible(find.text('取消'));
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
        await t.tapVisible(find.text(previous));
        await t.tapVisible(find.text(label));
        await t.tapVisible(find.text('切换'));
        expect(find.text(protocol), findsOneWidget);
        expect(find.text(model), findsOneWidget);
        await t.tapVisible(find.byTooltip('显示密钥'));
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
        TestPage(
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
      await t.tapVisible(find.byTooltip('收藏 another'));
      await t.tapVisible(find.text('收藏'));
      expect(find.text('another'), findsOneWidget);
      expect(find.text(defaultModel), findsNothing);
      expect(book.active.defaultId, defaultModel);
      expect(book.active.favorites, ['another']);
      await t.tapVisible(find.byTooltip('取消收藏 another'));
      expect(book.active.favorites, isEmpty);
      expect(find.text('another'), findsNothing);
    },
  );

  testWidgets(
    'Large text on narrow screens keeps suspended selections and draft guard',
    (t) async {
      t.useAccessibility(scale: 2, disableAnimations: true);
      await t.pumpWidget(
        TestPage(dark: true, home: const ModelEditor(_value, defaultModel)),
      );
      await t.pumpAndSettle();
      expect(find.text('基础配置'), findsOneWidget);
      await t.tapVisible(find.text('本地工具'));
      await t.tapVisible(find.text('Python 沙箱'));
      await t.tapVisible(find.text('API 工具'));
      await t.tapVisible(find.text('函数调用'));
      expect(find.text('请先在 API 工具中开启函数调用'), findsOneWidget);
      await t.tapVisible(find.text('本地工具'));
      LumaSwitchRow toggle(String name) =>
          t.widget(find.widgetWithText(LumaSwitchRow, name));
      expect(toggle('获取本地时间').value, isTrue);
      expect(toggle('获取本地时间').onChanged, isNull);
      expect(toggle('Python 沙箱').value, isFalse);
      await t.tapVisible(find.text('API 工具'));
      await t.tapVisible(find.text('函数调用'));
      await t.tapVisible(find.text('本地工具'));
      expect(toggle('获取本地时间').onChanged, isNotNull);
      expect(toggle('Python 沙箱').value, isFalse);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('放弃修改？'), findsOneWidget);
      await t.tapVisible(find.text('取消'));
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
    await t.tapVisible(find.text('取消'));
    expect(find.text('https://test.invalid'), findsOneWidget);
  });

  testWidgets(
    'Model editor keeps custom budgets and tools across tabs and save',
    (t) async {
      await settings(t);
      await t.tapVisible(find.byTooltip('编辑模型 $defaultModel'));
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
      await t.tapVisible(find.text('自定义').first);
      await t.tapVisible(find.text('自定义').last);
      final fields = find.byType(LumaField);
      expect(fields, findsNWidgets(3));
      await t.enterText(fields.at(1), '16');
      await t.enterText(fields.last, '32');
      await t.pumpAndSettle();
      expect(find.textContaining('小于上下文窗口'), findsOneWidget);
      await t.tapVisible(find.text('API 工具'));
      void expectEnabled(String label) {
        final toggle = find.widgetWithText(LumaSwitchRow, label);
        expect(t.widget<LumaSwitchRow>(toggle).value, isTrue, reason: label);
        expect(
          t.widget<LumaSwitchRow>(toggle).onChanged,
          isNotNull,
          reason: label,
        );
      }

      for (final label in ['联网搜索', '工具搜索', '函数调用']) {
        expectEnabled(label);
      }
      await t.tapVisible(find.text('工具搜索'));
      await t.tapVisible(find.text('保存'));
      expect(find.textContaining('小于上下文窗口'), findsOneWidget);
      await t.enterText(fields.at(1), '128');
      await t.enterText(fields.last, '8.5');
      await t.pumpAndSettle();
      await t.tapVisible(find.text('本地工具'));
      for (final label in ['Python 沙箱', '获取本地时间', '询问用户', '展示结果卡片']) {
        expectEnabled(label);
      }
      await t.tapVisible(find.text('获取本地时间'));
      await t.tapVisible(find.text('保存'));
      await t.tapVisible(find.byTooltip('编辑模型 $defaultModel'));
      expect(find.text('128'), findsOneWidget);
      expect(find.text('8.5'), findsOneWidget);
      await t.tapVisible(find.text('API 工具'));
      expect(
        t
            .widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '工具搜索'))
            .value,
        isFalse,
      );
      await t.tapVisible(find.text('本地工具'));
      expect(
        t
            .widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '获取本地时间'))
            .value,
        isFalse,
      );
      expect(_value.uses('local_time'), isTrue);
    },
  );

  testWidgets('Large text and keyboard on a phone preserve batch controls', (
    t,
  ) async {
    t.view.viewInsets = const FakeViewPadding(bottom: 175);
    addTearDown(t.view.resetViewInsets);
    t.useAccessibility(scale: 1.6, disableAnimations: true);
    await t.pumpWidget(
      TestPage(
        dark: true,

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
  });

  testWidgets(
    'Fetching models needs confirmation when reusing a key at a new URL',
    (t) async {
      await settings(t);
      final url = find.widgetWithText(LumaField, _value.url);
      await t.enterText(url, 'https://changed.invalid/v1');
      await t.pumpAndSettle();
      expect(find.text('拉取模型'), findsOneWidget);
      await t.tapVisible(find.text('拉取模型'));
      expect(find.text('确认更换供应商'), findsOneWidget);
      expect(find.textContaining('changed.invalid'), findsWidgets);
      await t.tapVisible(find.text('取消'));
      expect(find.text('拉取模型'), findsOneWidget);
      final key = find.widgetWithText(LumaField, 'API Key');
      await t.enterText(key, 'replacement');
      await t.enterText(key, ' ${_value.key} ');
      await t.pumpAndSettle();
      await t.tapVisible(find.text('能力测试'));
      expect(find.text('确认更换供应商'), findsOneWidget);
      await t.tapVisible(find.text('取消'));
    },
  );

  testWidgets('Individual probes require consent before billing', (t) async {
    await settings(t);
    expect(find.text('能力测试'), findsOneWidget);
    await t.tapVisible(find.text('能力测试'));
    await t.tapVisible(find.text('函数调用'));
    expect(find.textContaining('可能产生'), findsWidgets);
    expect(find.text('开始测试'), findsOneWidget);
    await t.tapVisible(find.text('取消'));
    expect(find.text('函数调用'), findsOneWidget);
  });

  testWidgets('切换模型只展示模型与等宽分类，最近按供应商分组', (t) async {
    await t.pumpWidget(
      TestPage(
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
    expect(bar.right, Viewports.mobile.width - bar.left);
    final centers = [
      for (final label in ['全部', '收藏', '最近']) t.getCenter(find.text(label)).dx,
    ];
    expect(centers[1] - centers[0], closeTo(centers[2] - centers[1], 1));
    await t.tapVisible(find.text('最近'));
    expect(find.text('第二家'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
    expect(find.text('example.invalid'), findsNothing);
    expect(find.text(defaultModel), findsNothing);
    await t.tapVisible(find.text('全部'));
    expect(find.text('example.invalid'), findsOneWidget);
    expect(find.byTooltip('收藏 another'), findsOneWidget);
  });

  testWidgets('Assistant model picker still filters by ID', (t) async {
    await t.pumpWidget(
      TestPage(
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
