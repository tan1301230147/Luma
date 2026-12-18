import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/assistants/assistant_page.dart';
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
          theme: design(),
          home: AssistantPage(() => book, (_) async {}, store, skills: skills),
        ),
      );
      Future<void> revoke(String title) async {
        final button = find.byTooltip('撤销$title');
        await w.scrollUntilVisible(
          button,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await w.tap(button);
        await w.pumpAndSettle();
        await w.tap(find.text('撤销'));
        await w.pumpAndSettle();
      }

      expect(find.textContaining('文档 · check'), findsOneWidget);
      expect(find.textContaining('计算器和本地时间'), findsOneWidget);
      vault.fail = true;
      await revoke('本地工具');
      expect(store.active.apply(book.active).localTools, isTrue);
      vault.fail = false;
      await revoke('本地工具');
      await revoke('联网搜索');
      await revoke('技能');
      await revoke('MCP 工具');
      final reloaded = AssistantStore(vault);
      await reloaded.load();
      final active = reloaded.active;
      expect(active.id, 'Alice');
      expect(active.apply(book.active).localTools, isFalse);
      expect(active.apply(book.active).enabledTools, isEmpty);
      expect(active.skillIds, isEmpty);
      expect(active.mcpServerIds, isEmpty);
      expect(active.mcpToolIds, isEmpty);
      expect(reloaded.byId('Bob').mcpToolIds, [tool.id]);
      expect(reloaded.byId('Bob').skillIds, isNull);
      expect(service.servers.single.enabled, isTrue);
      expect(book.active.localTools, isTrue);
      expect(book.active.uses('web_search'), isTrue);
      await w.ensureVisible(find.text('查看其他助手'));
      await w.tap(find.text('查看其他助手'));
      await w.pumpAndSettle();
      await w.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Bob'),
        ),
      );
      await w.pumpAndSettle();
      expect(store.active.id, 'Alice');
      expect(find.text('权限概览 · Bob'), findsOneWidget);
      await w.ensureVisible(find.text('逐项调整助手权限'));
      await w.tap(find.text('逐项调整助手权限'));
      await w.pumpAndSettle();
      expect(find.text('本地工具').hitTestable(), findsOneWidget);
      expect(find.textContaining('计算器和本地时间 · 跟随供应商，已开启'), findsOneWidget);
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
        ('助手', '新建助手'),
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
        theme: design(dark: true),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.8),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: AssistantPage(() => book, (_) async {}, store, skills: skills),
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

    await tap('新建助手');
    await w.enterText(find.byType(TextFormField).first, '校对');
    await w.pumpAndSettle();
    await tap('联网搜索');
    await tap('关闭');
    await tap('技能 · Skills');
    await tap('edit');
    await tap('保存');
    await tap('校对');
    expect(store.active.skillIds, [skills.items.single.id]);
    expect(store.active.toolOverrides['web_search'], false);
    expect(store.active.mcpToolIds, isEmpty);
    expect(store.byId('default').skillIds, isEmpty);
    await w.tap(find.byTooltip('编辑助手 校对'));
    await w.pumpAndSettle();
    await tap('技能 · Skills');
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
}
