import 'dart:io';

import 'package:luma_agent/style.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/chat_controller.dart';
import 'package:luma_agent/main.dart';
import 'package:luma_agent/services/agent/model_api.dart';
import 'package:luma_agent/services/agent/tool_executor.dart' show ToolCall;
import 'package:material_ui/material_ui.dart';

import '../support/viewports.dart';
import '../support/fixtures.dart' show Memory;

const _setup = '配置供应商，开启对话';
const _url = 'http://127.0.0.1:18783/v1';
const _key = 'synthetic';
Finder get _address => find.widgetWithText(LumaField, '供应商地址 · Base URL');
Finder get _credential => find.widgetWithText(LumaField, 'API Key');
Finder get _model => find.widgetWithText(LumaField, '模型 ID');

class _FailedCatalog extends Fake implements HttpClient {
  final requests = <Uri>[];

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    throw const HttpException('HTTP 401');
  }

  @override
  void close({bool force = false}) {}
}

class _Vault extends Memory {
  bool reject = false;

  @override
  Future<void> save(String k, Object data) async {
    if (reject && k == 'gateway') throw StateError('test write failure');
    await super.save(k, data);
  }
}

class _Reply extends ModelApi {
  _Reply(super.gateway, super.history, super.test);

  @override
  Future<void> send(ModelStep step) async {
    step.emit('收到第一条消息');
    step.stream.observe({'type': 'response.completed'});
  }

  @override
  void appendResults(
    ModelStep step,
    List<ToolCall> calls,
    List<String> results,
  ) => throw StateError('Unexpected tool use');

  @override
  void stop() => stopped = true;

  @override
  Future<void> close() async {}
}

class _Session {
  _Session(this.w);
  final WidgetTester w;
  final vault = _Vault();
  final requests = <_Reply>[];
  Gateway get saved => parseConfig(vault.values['gateway']).active;
  int taps = 0;

  Future<void> start({Size size = Viewports.mobile}) async {
    w.useViewport(size);
    await w.pumpWidget(
      ProviderScope(
        overrides: [
          createAgentProvider.overrideWithValue(
            (ledger) => Agent.withApi((g, history, test) {
              final reply = _Reply(g, history, test);
              requests.add(reply);
              return reply;
            }, ledger),
          ),
        ],
        child: Luma(vault),
      ),
    );
    await w.pumpAndSettle();
  }

  Future<void> tap(Finder target) async {
    await Scrollable.ensureVisible(w.element(target), alignment: .5);
    await w.pumpAndSettle();
    await w.tap(target);
    taps++;
    await w.pumpAndSettle();
  }

  Future<void> type(Finder target, String value) async {
    await tap(target);
    await w.enterText(target, value);
    await w.pumpAndSettle();
  }

  Future<void> back() async {
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
  }

  Future<void> custom() async {
    await tap(find.text(_setup));
    await tap(find.text('OpenAI'));
    await w.scrollUntilVisible(
      find.text('自定义'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tap(find.text('自定义'));
  }
}

void main() {
  setUpMobileViewport();
  testWidgets('未填完的供应商重启后可继续填写，不会替换有效配置', (w) async {
    final s = _Session(w);
    await s.start();
    await s.custom();
    await s.type(_address, 'https://');
    await s.type(_credential, _key);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text(_setup), findsOneWidget);
    expect(s.vault.values['gateway'], isNull);
    await w.pumpWidget(const SizedBox.shrink());
    await s.start();
    await s.tap(find.text(_setup));
    expect(w.widget<LumaField>(_address).controller.text, 'https://');
    expect(w.widget<LumaField>(_credential).controller.text, _key);
    await s.type(_address, _url);
    await s.type(_credential, 'updated');
    await s.type(_model, 'demo');
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(s.saved.key, 'updated');
    expect(s.requests, isEmpty);
  });
  testWidgets('首次手动配置同页完成，主动发送收到首答，重启后直接聊天', (w) async {
    final s = _Session(w);
    await s.start();
    await s.custom();
    await s.type(_address, _url);
    await s.type(_credential, _key);
    await s.type(_model, ' demo ');
    await s.back();
    expect(s.saved.provider, '自定义');
    expect(s.saved.model, 'demo');
    expect(s.saved.key, _key);
    expect(s.saved.protocol, 'chat');
    expect(s.saved.url, _url);
    expect(s.requests, isEmpty);
    await s.type(find.byType(TextField), '你好');
    expect(s.requests, isEmpty);
    await s.tap(find.byTooltip('发送'));
    expect(s.taps, 8);
    expect(s.requests.single.gateway.model, 'demo');
    expect(s.requests.single.input.last['content'], '你好');
    expect(find.byTooltip('沉浸阅读'), findsOneWidget);
    expect(find.textContaining('收到第一条消息', findRichText: true), findsOneWidget);
    await w.pumpWidget(const SizedBox.shrink());
    await w.pumpAndSettle();
    await s.start();
    expect(find.text(_setup), findsNothing);
    expect(find.byTooltip('切换模型 · 自定义 · demo'), findsOneWidget);
    expect(s.requests, hasLength(1));
  });

  testWidgets('新建仅提供三家供应商和自定义，预设带出地址、协议和默认模型', (w) async {
    final s = _Session(w);
    await s.start();
    await s.tap(find.text(_setup));
    expect(find.byType(LumaChoice), findsNothing);
    expect(find.text('Responses'), findsOneWidget);
    await s.tap(find.text('OpenAI'));
    final presets = find.descendant(
      of: find.byKey(const ValueKey('luma.singleChoice')),
      matching: find.byType(LumaRow),
    );
    expect(
      w.widgetList<LumaRow>(presets).map((item) => (item.title as Text).data),
      ['OpenAI', 'Claude', 'Gemini', '自定义'],
    );
    await s.tap(find.text('Claude'));
    expect(find.byType(LumaChoice), findsNothing);
    expect(find.text(services['Anthropic']!), findsOneWidget);
    expect(find.text('Claude Messages'), findsOneWidget);
    expect(find.textContaining('可能产生费用'), findsOneWidget);
    await s.type(_credential, _key);
    await s.back();
    expect(s.saved.protocol, 'anthropic');
    expect(s.saved.defaultId, presetModels['Anthropic']!.first);
    expect(s.saved.key, _key);
    expect(s.requests, isEmpty);
    expect(s.taps, 4);
  });

  for (final (family, protocol, endpoint) in [
    ('OpenAI', 'responses', '/responses'),
    ('Claude', 'anthropic', '/messages'),
    ('Gemini', 'gemini', '/models/模型ID:streamGenerateContent'),
  ]) {
    testWidgets('自定义选择 $family 沿用手填地址、密钥和模型，保存 $protocol', (w) async {
      final s = _Session(w);
      await s.start(
        size: family == 'Gemini' ? Viewports.desktop : Viewports.mobile,
      );
      await s.custom();
      await s.type(_address, _url);
      await s.type(_credential, _key);
      await s.type(_model, 'demo');
      expect(find.byType(LumaChoice), findsNWidgets(3));
      for (final chip in find.byType(LumaChoice).evaluate()) {
        expect(chip.size!.height, greaterThanOrEqualTo(48));
      }
      expect(find.textContaining('/chat/completions'), findsOneWidget);
      await s.tap(find.text('Chat Completions'));
      expect(find.text('Claude Messages'), findsNothing);
      expect(find.text('Gemini API'), findsNothing);
      await s.tap(find.text('Responses'));
      await s.tap(find.widgetWithText(LumaChoice, 'Claude'));
      expect(find.text('Claude Messages'), findsOneWidget);
      expect(find.text('Responses'), findsNothing);
      await s.tap(find.widgetWithText(LumaChoice, family));
      expect(find.textContaining(endpoint), findsOneWidget);
      await s.back();
      expect(s.saved.provider, '自定义');
      expect(s.saved.protocol, protocol);
      expect(s.saved.url, _url);
      expect(s.saved.key, _key);
      expect(s.saved.ids, ['demo']);
      expect(s.requests, isEmpty);
    });
  }

  testWidgets('手机键盘展开时能直接打开首次配置', (w) async {
    final s = _Session(w);
    w.view.viewInsets = const FakeViewPadding(bottom: 360);
    await s.start();
    expect(find.text(_setup).hitTestable(), findsOneWidget);
    await s.tap(find.text(_setup));
    expect(find.text('供应商配置'), findsOneWidget);
  });

  testWidgets('首次配置空密钥时留在原页并指出对应字段', (w) async {
    final s = _Session(w);
    await s.start();
    await s.tap(find.text(_setup));
    await s.tap(find.text('能力测试'));
    expect(find.widgetWithText(LumaField, '请填写 API Key'), findsOneWidget);
    expect(s.vault.values['gateway'], isNull);
    expect(s.requests, isEmpty);
  });

  testWidgets('窄屏下自定义地址和模型同时提示，拉取失败仍可手动配置', (w) async {
    final s = _Session(w);
    await s.vault.save('theme', {'mode': 'dark', 'zoom': 130});
    await s.start();
    await s.custom();
    await s.tap(find.text('能力测试'));
    expect(find.textContaining('请输入完整供应商地址').hitTestable(), findsOneWidget);
    expect(find.widgetWithText(LumaField, '请填写模型 ID 或拉取模型'), findsOneWidget);
    await s.type(_address, _url);
    await s.type(_credential, _key);
    final client = _FailedCatalog();
    await HttpOverrides.runZoned(
      () => s.tap(find.text('拉取模型')),
      createHttpClient: (_) => client,
    );
    expect(client.requests, [Uri.parse('$_url/models')]);
    expect(find.textContaining('鉴权失败'), findsOneWidget);
    expect(find.textContaining('手动填写模型 ID'), findsOneWidget);
    expect(find.text(_url), findsOneWidget);
    await s.type(_model, 'demo');
    await s.back();
    expect(s.saved.model, 'demo');
    expect(s.saved.key, _key);
    expect(s.requests, isEmpty);
  });

  testWidgets('新填密钥换址后整理空白，保存、拉取和测试仍需确认，取消不应用到新地址', (w) async {
    final s = _Session(w);
    await s.start();
    await s.tap(find.text(_setup));
    await s.type(_credential, ' $_key ');
    await w.pump(const Duration(seconds: 1));
    expect(s.saved.url, services['OpenAI']);
    await s.type(_address, _url);
    await s.type(_credential, _key);
    for (final action in ['拉取模型', '能力测试']) {
      await s.tap(find.text(action));
      expect(find.text('确认更换供应商'), findsOneWidget);
      expect(find.textContaining(_url), findsWidgets);
      await s.tap(find.text('取消'));
    }
    await s.tap(find.text('能力测试'));
    await s.tap(find.text('确认使用'));
    await s.tap(find.text('测试连接'));
    expect(find.textContaining('可能产生 API'), findsOneWidget);
    await s.tap(find.text('取消'));
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text('确认更换供应商'), findsOneWidget);
    await s.tap(find.text('取消'));
    expect(find.text('供应商配置'), findsNothing);
    expect(s.saved.url, services['OpenAI']);
    expect(s.saved.key, _key);
    expect(s.requests, isEmpty);
  });

  testWidgets('写入失败保留首次配置草稿，重试成功后仍须主动发送', (w) async {
    final s = _Session(w);
    await s.start();
    await s.type(find.byType(TextField), '先写好问题');
    await s.tap(find.byTooltip('发送'));
    s.vault.reject = true;
    await s.type(find.widgetWithText(LumaField, services['OpenAI']!), _url);
    await s.back();
    expect(find.text('供应商配置保存失败'), findsOneWidget);
    expect(s.vault.values['gateway'], isNull);
    expect(find.text('先写好问题'), findsOneWidget);
    s.vault.reject = false;
    await s.tap(find.text(_setup));
    expect(find.text(_url), findsOneWidget);
    await s.back();
    expect(find.text('先写好问题'), findsOneWidget);
    expect(s.saved.url, _url);
    expect(s.requests, isEmpty);
    await s.tap(find.byTooltip('发送'));
    expect(find.text('切换对话供应商？'), findsOneWidget);
    await s.tap(find.text('继续'));
    expect(s.requests.single.input.last['content'], '先写好问题');
  });
}
