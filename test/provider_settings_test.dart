import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/models.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_test.dart' show Memory;

const _original = Gateway(
  url: 'https://first.invalid/v1',
  label: 'First',
  key: 'synthetic-key',
  prompt: 'First provider only',
  model: 'keep',
  models: ['keep', 'retired'],
  rates: {
    'retired': [1, 2, 3],
  },
  levels: {
    'retired': ['high'],
  },
  reasoning: {'retired': 'high'},
);

class _ReadOnlyMemory extends Memory {
  Object? rejected;

  @override
  Future<void> save(String name, Object data) async {
    if (name == 'gateway' && values.containsKey(name)) {
      rejected = data;
      throw StateError('Simulated storage error');
    }
    await super.save(name, data);
  }
}

extension on WidgetTester {
  Future<void> tapAndSettle(Finder target) async {
    await ensureVisible(target);
    await tap(target);
    await pumpAndSettle();
  }

  Future<void> start(Memory vault, Gateway gateway) async {
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(420, 900);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPhysicalSize);
    await vault.save('gateway', Book([gateway]).toJson());
    await pumpWidget(Luma(vault));
    await pumpAndSettle();
  }

  Future<void> editGateway(Memory vault) async {
    await start(vault, _original);
    await tapAndSettle(find.byTooltip('切换模型 · OpenAI · keep'));
    await tapAndSettle(find.byTooltip('编辑供应商'));
  }
}

void main() {
  testWidgets('Changing provider clears private settings and model data', (
    w,
  ) async {
    final vault = Memory();
    await w.editGateway(vault);
    await w.tapAndSettle(find.byTooltip('显示密钥'));
    expect(find.text(_original.key), findsOneWidget);
    await w.tapAndSettle(find.text('OpenAI'));
    await w.tapAndSettle(find.text('DeepSeek'));
    await w.tapAndSettle(find.text('切换'));
    expect(find.byTooltip('显示密钥'), findsOneWidget);
    expect(find.text(_original.key), findsNothing);
    await w.tapAndSettle(find.text('保存配置'));

    final next = parseConfig(vault.values['gateway']).active;
    expect(next.provider, 'DeepSeek');
    expect(next.url, services['DeepSeek']);
    expect(next.key, isEmpty);
    expect(next.prompt, isEmpty);
    expect(next.label, isEmpty);
    expect(next.ids, presetModels['DeepSeek']);
    expect(next.rates, isEmpty);
    expect(next.levels, isEmpty);
    expect(next.reasoning, isEmpty);
  });

  testWidgets('Provider saves model changes, allowed levels and defaults', (
    w,
  ) async {
    final vault = Memory();
    await w.editGateway(vault);
    await w.tapAndSettle(find.byTooltip('删除模型 retired'));
    await w.tapAndSettle(find.text('删除'));
    await w.tapAndSettle(find.text('添加模型'));
    await w.enterText(
      find.descendant(
        of: find.byType(ModelDialog),
        matching: find.byType(TextField),
      ),
      defaultModel,
    );
    await w.pumpAndSettle();
    for (final label in ['低', '高', '最高', '持续']) {
      await w.tapAndSettle(find.widgetWithText(FilterChip, label));
    }
    await w.tapAndSettle(find.widgetWithText(ChoiceChip, '极高'));
    await w.tapAndSettle(find.text('确定'));
    await w.tapAndSettle(find.text(defaultModel));
    await w.tapAndSettle(find.text('保存配置'));

    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.ids, ['keep', defaultModel]);
    expect(saved.defaultId, defaultModel);
    expect(saved.rates, isEmpty);
    expect(saved.levels, {
      defaultModel: ['medium', 'xhigh'],
    });
    expect(saved.reasoning, {defaultModel: 'xhigh'});
    expect(find.byTooltip('切换模型 · OpenAI · $defaultModel'), findsOneWidget);
    expect(find.text('推理 · 极高'), findsOneWidget);

    await w.tapAndSettle(find.byTooltip('切换模型 · OpenAI · $defaultModel'));
    await w.tapAndSettle(find.text('keep'));
    expect(find.byTooltip('切换模型 · OpenAI · keep'), findsOneWidget);
    await w.tapAndSettle(find.byTooltip('新对话'));
    expect(find.byTooltip('切换模型 · OpenAI · $defaultModel'), findsOneWidget);
    expect(find.text('推理 · 极高'), findsOneWidget);
  });

  testWidgets('Temporary reasoning changes reset on a new chat', (w) async {
    final vault = Memory();
    const gateway = Gateway(
      url: 'https://first.invalid/v1',
      levels: {
        defaultModel: ['medium', 'xhigh'],
      },
      reasoning: {defaultModel: 'xhigh'},
    );
    await w.start(vault, gateway);
    await w.tapAndSettle(find.text('推理 · 极高'));
    expect(find.text('高'), findsNothing);
    await w.tapAndSettle(find.text('中'));
    await w.tapAndSettle(find.text('应用 · 中'));
    expect(find.text('推理 · 中'), findsOneWidget);
    expect(parseConfig(vault.values['gateway']).active.effort, 'xhigh');
    await w.tapAndSettle(find.byTooltip('新对话'));
    expect(find.text('推理 · 极高'), findsOneWidget);
  });

  testWidgets('Failed save preserves both active and stored gateway', (
    w,
  ) async {
    final vault = _ReadOnlyMemory();
    await w.editGateway(vault);
    await w.tapAndSettle(find.text('retired'));
    await w.tapAndSettle(find.text('保存配置'));

    expect(find.text('供应商配置保存失败'), findsOneWidget);
    expect(parseConfig(vault.rejected).active.model, 'retired');
    expect(find.byTooltip('切换模型 · OpenAI · keep'), findsOneWidget);
    expect(vault.values['gateway'], Book([_original]).toJson());
  });
}
