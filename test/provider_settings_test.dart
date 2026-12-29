import 'package:luma_agent/luma_icons.dart';
import 'package:luma_agent/style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';
import 'package:luma_agent/features/providers/probes.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/models.dart';
import 'package:material_ui/material_ui.dart';

import 'support/viewports.dart';
import 'support/fixtures.dart' show Memory;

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

const _responses = Gateway(
  provider: '自定义',
  protocol: 'responses',
  url: 'https://example.invalid/custom/v1',
  key: 'synthetic',
  modelOptions: {
    defaultModel: ModelOptions(enabledTools: ['tool_search', 'function']),
  },
  levels: {
    defaultModel: ['low', 'persistent'],
  },
  reasoning: {defaultModel: 'persistent'},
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
    await vault.save('gateway', Book([gateway]).toJson());
    await pumpWidget(Luma(vault));
    await pumpAndSettle();
  }

  Future<void> openProviders() async {
    await tapAndSettle(find.byTooltip('菜单'));
    await tapAndSettle(find.text('设置'));
    await tapAndSettle(find.text('供应商'));
  }

  Future<void> back() async {
    await binding.handlePopRoute();
    await pumpAndSettle();
  }

  Future<void> backToChat() async {
    for (var i = 0; i < 2; i++) {
      await binding.handlePopRoute();
      await pumpAndSettle();
    }
  }

  Future<void> editGateway(Memory vault, [Gateway gateway = _original]) async {
    await start(vault, gateway);
    await openProviders();
    await tapAndSettle(find.text(gateway.name));
  }

  Future<void> editResponses(Memory vault, [Gateway gateway = _responses]) =>
      editGateway(vault, gateway);
}

void main() {
  setUpMobileViewport();
  testWidgets('供应商和模型即时保存，快速返回也保留最后一次修改', (w) async {
    final vault = Memory();
    await w.editGateway(vault, const Gateway(url: 'https://first.invalid/v1'));
    Gateway stored() => parseConfig(vault.values['gateway']).active;
    final label = find.widgetWithText(LumaField, '供应商备注（选填）');
    await w.enterText(label, '新备注');
    await w.pump(const Duration(seconds: 1));
    expect(stored().label, '新备注');
    expect(find.text('保存配置'), findsNothing);
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    await w.tapAndSettle(find.text('372K'));
    await w.pump(const Duration(seconds: 1));
    expect(stored().contextWindow, 372000);
    expect(find.text('保存'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.enterText(label, '最终备注');
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(stored().label, '最终备注');
    expect(find.text('供应商配置'), findsNothing);
    expect(find.text('放弃修改？'), findsNothing);
  });

  testWidgets('编辑模型时切到后台，重启能恢复未完成的自定义长度并继续编辑', (w) async {
    final vault = Memory();
    await w.editGateway(vault, const Gateway(url: 'https://first.invalid/v1'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    await w.tapAndSettle(find.text('自定义').first);
    final length = find.widgetWithText(LumaField, '自定义上下文长度');
    await w.enterText(length, '12.');
    w.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await w.pumpAndSettle();
    expect(parseConfig(vault.values['gateway']).active.contextWindow, 256000);
    await w.pumpWidget(const SizedBox.shrink());
    w.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await w.pumpWidget(Luma(vault));
    await w.pumpAndSettle();
    await w.openProviders();
    await w.tapAndSettle(find.textContaining('first.invalid'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    expect(w.widget<LumaField>(length).controller.text, '12.');
    await w.enterText(length, '128');
    await w.back();
    await w.back();
    expect(parseConfig(vault.values['gateway']).active.contextWindow, 128000);
    expect(vault.values['provider_edits'], isEmpty);
  });

  testWidgets('聊天列表只提供心形收藏，重启保留收藏且不改变默认模型', (w) async {
    final vault = Memory();
    await w.start(
      vault,
      const Gateway(url: 'https://first.invalid/v1', key: 'synthetic'),
    );
    await w.tapAndSettle(find.byTooltip('切换模型 · OpenAI · $defaultModel'));
    expect(find.byTooltip('设为默认模型 gpt-6.2-sol'), findsNothing);
    await w.tapAndSettle(find.byTooltip('收藏 gpt-6.2-sol'));
    await w.back();
    expect(find.byTooltip('切换模型 · OpenAI · $defaultModel'), findsOneWidget);
    await w.pumpWidget(const SizedBox.shrink());
    await w.pumpAndSettle();
    await w.pumpWidget(Luma(vault));
    await w.pumpAndSettle();
    await w.tapAndSettle(find.byTooltip('切换模型 · OpenAI · $defaultModel'));
    expect(find.byTooltip('取消收藏 gpt-6.2-sol'), findsNWidgets(2));
    expect(find.byTooltip('设为默认模型 gpt-6.2-sol'), findsNothing);
  });

  testWidgets('推理强度即时生效，不显示额外默认文案', (w) async {
    await w.start(
      Memory(),
      const Gateway(
        url: 'https://first.invalid/v1',
        levels: {
          defaultModel: ['medium', 'high'],
        },
        reasoning: {defaultModel: 'medium'},
      ),
    );
    await w.tapAndSettle(find.text('中'));
    await w.tapAt(
      w.getRect(find.byType(LumaSlider)).centerRight - const Offset(12, 0),
    );
    await w.pumpAndSettle();
    expect(find.text('默认'), findsNothing);
    expect(find.text('恢复设置'), findsNothing);
    expect(find.textContaining('应用 ·'), findsNothing);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text('高'), findsOneWidget);
  });
  testWidgets(
    'Adding a provider after deletion cannot revive an assistant binding',
    (w) async {
      final vault = Memory();
      await w.start(vault, const Gateway());
      await w.pumpAndSettle();
      Book reload() => parseConfig(vault.values['gateway']);
      await w.openProviders();
      expect(find.byTooltip('删除供应商'), findsNothing);
      Future<void> add(String address) async {
        await w.tapAndSettle(find.text('添加供应商'));
        await w.enterText(
          find.widgetWithText(LumaField, services['OpenAI']!),
          address,
        );
        await w.pumpAndSettle();
        await w.back();
      }

      final original = reload().active.id;
      await add('https://second.invalid/v1');
      final second = reload().active;
      final bound = AssistantProfile(
        providerId: second.id,
        model: defaultModel,
      );
      expect(second.url, 'https://second.invalid/v1');
      expect(second.id, isNot(original));
      expect(bound.unavailable(reload()), isFalse);
      await w.tapAndSettle(find.textContaining('second.invalid'));
      await w.enterText(
        find.widgetWithText(LumaField, second.url),
        'https://second.invalid/v2',
      );
      await w.pumpAndSettle();
      await w.back();
      expect(reload().active.id, second.id);
      expect(reload().active.url, 'https://second.invalid/v2');
      await w.tapAndSettle(find.byTooltip('删除供应商').last);
      await w.tapAndSettle(find.text('取消'));
      expect(bound.unavailable(reload()), isFalse);
      await w.tapAndSettle(find.byTooltip('删除供应商').last);
      await w.tapAndSettle(find.text('删除'));
      expect(bound.unavailable(reload()), isTrue);
      expect(find.byTooltip('删除供应商'), findsNothing);
      await add('https://third.invalid/v1');
      final after = reload();
      expect(after.active.url, 'https://third.invalid/v1');
      expect(after.active.model, defaultModel);
      expect(after.items.first.id, original);
      expect(bound.unavailable(after), isTrue);
      expect(after.active.id, isNot(second.id));
    },
  );
  testWidgets('模型编辑器以十进制保存 1M、128K 和小数 K', (w) async {
    final vault = Memory();
    await w.editGateway(vault, const Gateway(url: 'https://first.invalid/v1'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    for (final (label, value) in [('输出详细程度', '高'), ('推理摘要', '详细')]) {
      final row = find.widgetWithText(LumaRow, label);
      await w.ensureVisible(row);
      await w.pumpAndSettle();
      expect(w.widget<LumaRow>(row).onTap, isNull);
      final trailing = find.descendant(of: row, matching: find.text(value));
      expect(
        w.getCenter(trailing).dx,
        greaterThan(w.getCenter(find.text(label)).dx),
      );
    }
    await w.tapAndSettle(find.text('1M'));
    await w.tapAndSettle(find.text('128K'));
    await w.back();
    await w.back();
    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.contextWindow, 1000000);
    expect(saved.outputBudget, 128000);
    await w.tapAndSettle(find.textContaining('first.invalid'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    await w.tapAndSettle(find.text('自定义').last);
    await w.enterText(find.byType(LumaField).last, '8.5');
    await w.pumpAndSettle();
    await w.back();
    await w.back();
    expect(parseConfig(vault.values['gateway']).active.outputBudget, 8500);
  });
  testWidgets(
    'Two models keep distinct switches through immediate edits and restart',
    (w) async {
      final vault = Memory();
      await w.editGateway(
        vault,
        const Gateway(url: 'https://first.invalid/v1'),
      );
      await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
      await w.tapAndSettle(find.text('372K'));
      await w.tapAndSettle(find.widgetWithText(LumaFilter, '中'));
      await w.tapAndSettle(find.text('API 工具'));
      await w.tapAndSettle(find.text('联网搜索'));
      await w.back();
      await w.tapAndSettle(find.byTooltip('编辑模型 gpt-6.2-sol'));
      await w.tapAndSettle(find.text('本地工具'));
      await w.tapAndSettle(find.text('Python 沙箱'));
      await w.back();
      expect(
        parseConfig(vault.values['gateway']).active.uses('web_search'),
        isFalse,
      );
      await w.back();
      final saved = parseConfig(vault.values['gateway']).active;
      expect(saved.uses('web_search'), isFalse);
      expect(saved.uses('skill_python'), isTrue);
      expect(saved.contextWindow, 372000);
      expect(saved.effort, 'high');
      final sibling = saved.choose('gpt-6.2-sol');
      expect(sibling.uses('web_search'), isTrue);
      expect(sibling.uses('skill_python'), isFalse);
      expect(sibling.contextWindow, 256000);
      await w.tapAndSettle(find.textContaining('first.invalid'));
      await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
      await w.tapAndSettle(find.text('API 工具'));
      await w.tapAndSettle(find.text('联网搜索'));
      await w.back();
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(find.text('放弃修改？'), findsNothing);
      await w.pumpWidget(const SizedBox.shrink());
      await w.pumpAndSettle();
      await w.pumpWidget(Luma(vault));
      await w.pumpAndSettle();
      await w.tapAndSettle(find.text('高'));
      expect(find.text('联网搜索'), findsOneWidget);
      final reopened = parseConfig(vault.values['gateway']).active;
      expect(reopened.uses('web_search'), isTrue);
      expect(reopened.contextWindow, saved.contextWindow);
      expect(reopened.choose('gpt-6.2-sol').uses('skill_python'), isFalse);
    },
  );
  testWidgets('Changing provider clears private settings and model data', (
    w,
  ) async {
    final vault = Memory();
    await w.editGateway(vault);
    await w.tapAndSettle(find.byTooltip('显示密钥'));
    expect(find.text(_original.key), findsOneWidget);
    await w.tapAndSettle(find.text('OpenAI'));
    await w.tapAndSettle(find.text('Gemini'));
    await w.tapAndSettle(find.text('切换'));
    expect(find.byTooltip('显示密钥'), findsOneWidget);
    expect(find.text(_original.key), findsNothing);
    await w.back();

    final next = parseConfig(vault.values['gateway']).active;
    expect(next.provider, 'Gemini');
    expect(next.url, services['Gemini']);
    expect(next.protocol, 'gemini');
    expect(next.key, isEmpty);
    expect(next.prompt, isEmpty);
    expect(next.label, isEmpty);
    expect(next.ids, presetModels['Gemini']);
    expect(next.rates, isEmpty);
    expect(next.levels, isEmpty);
    expect(next.reasoning, isEmpty);
  });

  testWidgets('旧供应商、显式协议和自定义 Responses 在编辑备注后原样保留', (w) async {
    for (final (provider, protocol) in [
      ('DeepSeek', 'chat'),
      ('OpenRouter', 'responses'),
      ('OpenAI', 'gemini'),
      ('自定义', 'responses'),
    ]) {
      final vault = Memory();
      final original = Gateway.from({
        ..._original.toJson(),
        'id': 'existing-$provider',
        'provider': provider,
        'protocol': protocol,
        'prompt': '',
      });
      await w.editGateway(vault, original);
      expect(find.text(protocolNames[protocol]!), findsOneWidget);
      if (provider == '自定义') {
        await w.tapAndSettle(find.widgetWithText(LumaChoice, 'Claude'));
        await w.tapAndSettle(find.widgetWithText(LumaChoice, 'OpenAI'));
      }
      await w.enterText(find.widgetWithText(LumaField, '供应商备注（选填）'), '新备注');
      await w.pumpAndSettle();
      await w.back();
      final saved = parseConfig(vault.values['gateway']).active;
      expect(saved.toJson(), {...original.toJson(), 'label': '新备注'});
      await w.pumpWidget(const SizedBox.shrink());
      await w.pumpAndSettle();
    }
  });

  testWidgets('自定义协议最终切换时仅移除不兼容的模型设置', (w) async {
    final vault = Memory();
    await w.editResponses(vault);
    await w.tapAndSettle(find.widgetWithText(LumaChoice, 'Gemini'));
    await w.back();
    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.id, _responses.id);
    expect(saved.protocol, 'gemini');
    expect(saved.url, _responses.url);
    expect(saved.key, _responses.key);
    expect(saved.ids, _responses.ids);
    expect(saved.options.enabledTools, ['function']);
    expect(saved.levels, {
      defaultModel: ['low'],
    });
    expect(saved.reasoning, isEmpty);
  });

  testWidgets('临时切换协议只改上下文长度，切回后保留隐藏的工具、档位和默认值', (w) async {
    final vault = Memory();
    await w.editResponses(vault);
    await w.tapAndSettle(find.widgetWithText(LumaChoice, 'Gemini'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    await w.tapAndSettle(find.text('372K'));
    await w.back();
    await w.tapAndSettle(find.widgetWithText(LumaChoice, 'OpenAI'));
    await w.back();
    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.contextWindow, 372000);
    expect(saved.protocol, 'responses');
    expect(saved.options.enabledTools, _responses.options.enabledTools);
    expect(saved.levels, _responses.levels);
    expect(saved.reasoning, _responses.reasoning);
  });

  testWidgets('临时切换协议时调整可见工具和档位，切回后可见改动与隐藏设置都保留', (w) async {
    final vault = Memory();
    await w.editResponses(vault);
    await w.tapAndSettle(find.widgetWithText(LumaChoice, 'Gemini'));
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    await w.tapAndSettle(find.widgetWithText(LumaFilter, '高'));
    await w.tapAndSettle(find.text('API 工具'));
    await w.tapAndSettle(find.text('联网搜索'));
    await w.back();
    expect(find.textContaining('推理 · 低'), findsOneWidget);
    await w.tapAndSettle(find.widgetWithText(LumaChoice, 'OpenAI'));
    await w.back();
    final saved = parseConfig(vault.values['gateway']).active;
    expect(
      saved.options.enabledTools,
      unorderedEquals(['web_search', 'tool_search', 'function']),
    );
    expect(
      saved.levels[defaultModel],
      unorderedEquals(['low', 'high', 'persistent']),
    );
    expect(saved.reasoning, _responses.reasoning);
  });

  testWidgets('临时切换协议后仅有的持续档位不可用，列表、编辑器、能力测试与提交采用一致的中档', (w) async {
    final vault = Memory();
    await w.editResponses(
      vault,
      Gateway.from({
        ..._responses.toJson(),
        'levels': {
          defaultModel: ['persistent'],
        },
        'models': [defaultModel],
      }),
    );
    await w.tapAndSettle(find.text('Responses'));
    await w.tapAndSettle(find.text('Chat Completions'));
    expect(find.textContaining('推理 · 中'), findsOneWidget);
    await w.tapAndSettle(find.byTooltip('编辑模型 $defaultModel'));
    expect(
      w.widget<LumaChoice>(find.widgetWithText(LumaChoice, '中')).selected,
      isTrue,
    );
    expect(find.widgetWithText(LumaFilter, '持续'), findsNothing);
    expect(find.widgetWithText(LumaFilter, '高'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.tapAndSettle(find.text('能力测试'));
    final probe = w.widget<ProbePanel>(find.byType(ProbePanel)).gateway;
    expect(probe.effort, 'medium');
    expect(probe.options.enabledTools, ['function']);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.back();
    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.protocol, 'chat');
    expect(saved.effort, 'medium');
    expect(saved.options.enabledTools, ['function']);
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
      find
          .descendant(
            of: find.byType(ModelEditor),
            matching: find.byType(LumaField),
          )
          .first,
      defaultModel,
    );
    await w.pumpAndSettle();
    for (final label in ['低', '高', '最高', '持续']) {
      await w.tapAndSettle(find.widgetWithText(LumaFilter, label));
    }
    await w.tapAndSettle(find.widgetWithText(LumaChoice, '极高'));
    await w.back();
    await w.tapAndSettle(find.text(defaultModel));
    await w.back();

    final saved = parseConfig(vault.values['gateway']).active;
    expect(saved.ids, ['keep', defaultModel]);
    expect(saved.defaultId, defaultModel);
    expect(saved.rates, isEmpty);
    expect(saved.levels, {
      defaultModel: ['medium', 'xhigh'],
    });
    expect(saved.reasoning, {defaultModel: 'xhigh'});
    await w.backToChat();
    expect(find.byTooltip('切换模型 · OpenAI · $defaultModel'), findsOneWidget);
    expect(find.text('极高'), findsOneWidget);

    await w.tapAndSettle(find.byTooltip('切换模型 · OpenAI · $defaultModel'));
    await w.tapAndSettle(find.text('keep'));
    expect(find.byTooltip('切换模型 · OpenAI · keep'), findsOneWidget);
    await w.tapAndSettle(find.byTooltip('菜单'));
    await w.tapAndSettle(find.text('新对话'));
    expect(find.byTooltip('切换模型 · OpenAI · $defaultModel'), findsOneWidget);
    expect(find.text('极高'), findsOneWidget);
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
    await w.tapAndSettle(find.text('极高'));
    expect(find.text('高'), findsNothing);
    expect(find.text('联网搜索'), findsOneWidget);
    await w.tapAndSettle(find.text('联网搜索'));
    await w.tapAt(
      w.getRect(find.byType(LumaSlider)).centerLeft + const Offset(12, 0),
    );
    await w.pumpAndSettle();
    await w.back();
    expect(find.text('中'), findsOneWidget);
    expect(parseConfig(vault.values['gateway']).active.effort, 'xhigh');
    await w.tapAndSettle(find.text('中'));
    expect(
      w.widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '联网搜索')).value,
      isFalse,
    );
    expect(find.text('恢复设置'), findsNothing);
    await w.tapAt(
      w.getRect(find.byType(LumaSlider)).centerRight - const Offset(12, 0),
    );
    await w.pumpAndSettle();
    await w.tapAndSettle(find.text('联网搜索'));
    expect(
      w.widget<LumaSwitchRow>(find.widgetWithText(LumaSwitchRow, '联网搜索')).value,
      isTrue,
    );
    await w.back();
    await w.tapAndSettle(find.byTooltip('菜单'));
    await w.tapAndSettle(find.text('新对话'));
    expect(find.text('极高'), findsOneWidget);
  });

  testWidgets('Search without effort persists when the panel closes', (
    w,
  ) async {
    await w.start(Memory(), _original);
    expect(find.byIcon(LumaIcons.web), findsNothing);
    expect(
      w.getCenter(find.byTooltip('添加附件')).dx,
      lessThan(w.getCenter(find.byTooltip('发送')).dx),
    );
    await w.tapAndSettle(find.byTooltip('对话选项 · 联网搜索已开启'));
    expect(find.byType(LumaSlider), findsNothing);
    await w.tapAndSettle(find.text('联网搜索'));
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.byTooltip('对话选项 · 联网搜索已关闭'), findsOneWidget);
  });

  testWidgets('Failed save preserves both active and stored gateway', (
    w,
  ) async {
    final vault = _ReadOnlyMemory();
    await w.editGateway(vault);
    final before = vault.values['gateway'];
    expect(parseConfig(before).active.prompt, isEmpty);
    await w.tapAndSettle(find.text('retired'));
    await w.back();

    expect(find.text('供应商配置保存失败'), findsOneWidget);
    expect(parseConfig(vault.rejected).active.model, 'retired');
    expect(find.text('供应商配置'), findsNothing);
    expect(vault.values['provider_edits'], isNotEmpty);
    await w.backToChat();
    expect(find.byTooltip('切换模型 · OpenAI · keep'), findsOneWidget);
    expect(vault.values['gateway'], before);
  });
}
