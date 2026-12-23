import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistants.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/preferences.dart';
import 'package:luma_agent/services/mcp/mcp_service.dart';
import 'package:luma_agent/services/skills/skill_store.dart';
import 'package:luma_agent/style.dart';
import 'package:material_ui/material_ui.dart';

class _Vault extends Vault {
  bool fail = false;
  final values = <String, Object>{};
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async => values[name];
  @override
  Future<void> save(String name, Object data) async {
    if (fail) throw StateError('write failed');
    values[name] = data;
  }
}

void main() {
  testWidgets(
    'Revoke inherited and explicit grants without changing the provider, MCP service or other assistants',
    (w) async {
      final vault = _Vault();
      final store = AssistantStore(vault);
      final skills = SkillStore(vault);
      await store.load();
      await skills.load();
      await skills.install(
        LumaSkill(
          name: 'review',
          description: '检查文字',
          body: '校对',
          source: 'local',
        ),
        enabled: true,
      );
      final service = McpService.instance;
      await service.load(vault);
      addTearDown(() => service.load(_Vault()));
      final tool = McpTool(name: 'check', inputSchema: {'type': 'object'});
      final server = McpServer(
        name: '文档',
        url: 'https://example.test/mcp',
        enabled: true,
        tools: [tool],
      );
      await service.put(server);
      for (final name in ['Alice', 'Bob']) {
        await store.save(
          AssistantProfile(
            id: name,
            name: name,
            providerId: const Gateway().id,
            model: defaultModel,
            skillIds: null,
            mcpServerIds: [server.id],
            mcpToolIds: [tool.id],
          ),
        );
      }
      await store.select('Alice');
      final book = Book.read(null);
      await w.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [PrismChineseDelegate()],
          theme: design(),
          home: AssistantPage(() => book, store, skills: skills),
        ),
      );
      Future<void> tap(Finder finder) async {
        await w.ensureVisible(finder);
        await w.pumpAndSettle();
        await w.tap(finder);
        await w.pumpAndSettle();
      }

      expect(find.text('供应商默认设置'), findsNothing);
      expect(find.textContaining('权限概览'), findsNothing);
      await tap(find.byTooltip('编辑助手 Alice'));
      expect(find.text('联网搜索'), findsNothing);
      expect(find.text('推理强度'), findsNothing);
      await tap(find.text('Skill'));
      await tap(find.text('允许所有已启用技能'));
      await tap(find.text('MCP'));
      await tap(find.text('check'));
      await tap(find.text('完成选择'));
      vault.fail = true;
      await tap(find.text('保存'));
      expect(store.active.skillIds, isNull);
      expect(store.active.mcpToolIds, [tool.id]);
      vault.fail = false;
      await tap(find.text('保存'));
      final reloaded = AssistantStore(vault);
      await reloaded.load();
      final active = reloaded.active;
      expect(active.id, 'Alice');
      expect(active.apply(book.active).localTools, isTrue);
      expect(active.apply(book.active).enabledTools, book.active.enabledTools);
      expect(active.skillIds, isEmpty);
      expect(active.mcpServerIds, isEmpty);
      expect(active.mcpToolIds, isEmpty);
      expect(reloaded.byId('Bob').mcpToolIds, [tool.id]);
      expect(reloaded.byId('Bob').skillIds, isNull);
      expect(service.servers.single.enabled, isTrue);
      expect(book.active.localTools, isTrue);
      expect(book.active.uses('web_search'), isTrue);
      await tap(find.byTooltip('编辑助手 Bob'));
      expect(store.active.id, 'Alice');
      expect(find.text('编辑助手'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings routes keep the selected store, budget and private configuration separate',
    (w) async {
      final vault = _Vault();
      final book = Book.read(null);
      final store = AssistantStore(vault);
      final skills = SkillStore(vault);
      final ledger = Ledger(vault);
      await store.load();
      await skills.load();
      await ledger.budgetReady;
      await w.pumpWidget(
        Appearance(
          look: initialLook,
          change: (_) async {},
          child: MaterialApp(
            localizationsDelegates: const [PrismChineseDelegate()],
            theme: design(),
            home: Preferences(
              () => book,
              (_) async {},
              (_) async {},
              vault,
              assistants: store,
              skills: skills,
              ledger: ledger,
            ),
          ),
        ),
      );
      for (final page in [
        ('助手', '跟随当前模型'),
        ('费用预算', '每轮上限（美元）'),
        ('技能', '技能'),
        ('MCP 服务器', 'MCP 服务器'),
        ('配置文件', '编辑 JSON'),
        ('关于 Luma', '在 GitHub 上点个 Star'),
      ]) {
        final entry = find.text(page.$1);
        await w.scrollUntilVisible(
          entry,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await w.pumpAndSettle();
        await w.tap(entry);
        await w.pumpAndSettle();
        expect(find.text(page.$2), findsOneWidget);
        await w.binding.handlePopRoute();
        await w.pumpAndSettle();
        expect(find.byType(Preferences), findsOneWidget);
      }
      expect(vault.values, isEmpty);
    },
  );

  testWidgets('Create, edit and select a scoped assistant on a small phone', (
    w,
  ) async {
    w.view.devicePixelRatio = 1;
    w.view.physicalSize = const Size(320, 680);
    addTearDown(w.view.resetPhysicalSize);
    addTearDown(w.view.resetDevicePixelRatio);
    final vault = _Vault();
    final store = AssistantStore(vault);
    final skills = SkillStore(vault);
    await store.load();
    await skills.load();
    await skills.install(
      LumaSkill(
        name: 'edit',
        description: '校对文字',
        body: '检查错别字',
        source: 'local',
      ),
      enabled: true,
    );
    final book = Book.read(null);
    await w.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [PrismChineseDelegate()],
        theme: design(dark: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.8),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: AssistantPage(() => book, store, skills: skills),
      ),
    );

    Future<void> tap(String label) async {
      final button = find.text(label);
      expect(button, findsOneWidget);
      await w.ensureVisible(button);
      await w.pumpAndSettle();
      await w.tap(button);
      await w.pumpAndSettle();
    }

    await w.tap(find.byTooltip('新建助手'));
    await w.pumpAndSettle();
    expect(find.text(defaultPrompt), findsOneWidget);
    await w.enterText(find.byType(LumaField).first, '校对');
    await w.pumpAndSettle();
    await tap('Skill');
    await tap('edit');
    await tap('保存');
    await tap('校对');
    expect(store.active.skillIds, [skills.items.single.id]);
    expect(
      store.active.apply(book.active).uses('web_search'),
      book.active.uses('web_search'),
    );
    expect(store.active.mcpToolIds, isEmpty);
    expect(store.byId('default').skillIds, isEmpty);
    await w.tap(find.byTooltip('编辑助手 校对'));
    await w.pumpAndSettle();
    await tap('Skill');
    await tap('允许所有已启用技能');
    await tap('保存');
    final reloaded = AssistantStore(vault);
    await reloaded.load();
    expect(reloaded.active.skillIds, isNull);
    final pending = showAssistantPicker(
      w.element(find.byType(AssistantPage)),
      store,
    );
    await w.pumpAndSettle();
    await w.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Luma'),
      ),
    );
    await w.pumpAndSettle();
    expect((await pending)?.id, 'default');
    expect(store.active.name, '校对');
  });

  testWidgets(
    'Search across providers, preserve drafts and remove only the edited role',
    (w) async {
      final vault = _Vault();
      final store = AssistantStore(vault);
      const role = AssistantProfile(id: 'review', name: '校对', prompt: '自定义角色');
      await store.load();
      await store.save(role);
      vault.values['history'] = ['旧对话'];
      final book = Book([
        const Gateway(id: 'a', label: '第一家', models: [defaultModel]),
        const Gateway(
          id: 'b',
          label: '第二家',
          models: [defaultModel],
          key: 'synthetic',
        ),
      ]);
      await w.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [PrismChineseDelegate()],
          theme: design(),
          home: AssistantPage(() => book, store),
        ),
      );
      Future<void> tap(Finder f) async {
        await w.ensureVisible(f);
        await w.pumpAndSettle();
        await w.tap(f);
        await w.pumpAndSettle();
      }

      await tap(find.byTooltip('编辑助手 校对'));
      expect(store.active.id, 'default');
      await tap(find.text('恢复默认提示词'));
      expect(find.text(defaultPrompt), findsOneWidget);
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      await tap(find.text('放弃'));
      expect(store.byId('review').prompt, '自定义角色');
      await tap(find.byTooltip('编辑助手 校对'));
      await tap(find.text('默认模型'));
      expect(find.text(defaultModel), findsNWidgets(2));
      expect(find.byTooltip('删除供应商'), findsNothing);
      await w.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(EditableText),
        ),
        '第二家',
      );
      await w.pumpAndSettle();
      await tap(find.text(defaultModel));
      expect(find.text('自定义角色'), findsOneWidget);
      await tap(find.text('恢复默认提示词'));
      await tap(find.text('保存'));
      final saved = store.byId('review');
      expect(saved.providerId, 'b');
      expect(saved.model, defaultModel);
      expect(saved.prompt, defaultPrompt);
      expect(saved.toJson().toString(), isNot(contains('synthetic')));
      await tap(find.text('校对'));
      expect(store.active.id, 'review');
      await tap(find.byTooltip('编辑助手 校对'));
      await tap(find.text('删除助手'));
      await tap(find.text('删除'));
      expect(store.profiles, hasLength(1));
      expect(store.active.id, 'default');
      expect(vault.values['history'], ['旧对话']);
      await tap(find.byTooltip('编辑助手 Luma'));
      expect(find.text('删除助手'), findsNothing);
    },
  );

  testWidgets(
    'A removed provider cannot silently select its namesake on a short screen',
    (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = const Size(680, 375);
      addTearDown(w.view.resetPhysicalSize);
      addTearDown(w.view.resetDevicePixelRatio);
      final vault = _Vault();
      final store = AssistantStore(vault);
      await store.load();
      await store.save(
        const AssistantProfile(
          id: 'unbound',
          name: '旧角色',
          providerId: 'removed',
          model: defaultModel,
        ),
      );
      final book = Book([
        const Gateway(id: 'current', models: [defaultModel]),
      ]);
      await w.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [PrismChineseDelegate()],
          theme: design(),
          home: AssistantPage(() => book, store),
        ),
      );
      await w.tap(find.byTooltip('编辑助手 旧角色'));
      await w.pumpAndSettle();
      expect(find.text('模型已失效，请重新选择'), findsOneWidget);
      await w.tap(find.text('保存'));
      await w.pumpAndSettle();
      expect(store.byId('unbound').providerId, 'removed');
      expect(find.text('编辑助手'), findsOneWidget);
      await w.tap(find.text('默认模型'));
      await w.pumpAndSettle();
      await w.tap(find.text('跟随当前模型'));
      await w.pumpAndSettle();
      await w.tap(find.text('保存'));
      await w.pumpAndSettle();
      expect(store.byId('unbound').providerId, isEmpty);
      expect(store.byId('unbound').model, isEmpty);
      expect(w.takeException(), isNull);
    },
  );
}
