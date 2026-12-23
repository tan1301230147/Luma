import 'package:luma_agent/style.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/main.dart';

class Memory extends Vault {
  @override
  Future<List> loadRows() async => [];
  final values = <String, dynamic>{};
  @override
  Future<void> save(String name, Object data) async {
    values[name] = jsonDecode(jsonEncode(data));
  }

  @override
  Future<void> migrateProfiles(Json config, Json assistants) async {
    values.addAll(
      jsonDecode(jsonEncode({'gateway': config, 'assistants': assistants})),
    );
  }

  @override
  Future<dynamic> read(String name) async => values[name];
}

void main() {
  testWidgets('Editing menus are Chinese on an English device', (tester) async {
    await tester.pumpWidget(Luma(Memory()));
    await tester.pumpAndSettle();
    final labels = MaterialLocalizations.of(
      tester.element(find.byType(EditableText).first),
    );
    expect(labels.pasteButtonLabel, '粘贴');
    expect(labels.copyButtonLabel, '复制');
    expect(labels.selectAllButtonLabel, '全选');
  });

  test('Gateway paths and invalid URLs', () {
    expect(
      cleanUrl(' https://gateway.test/proxy/v1/chat/completions/ '),
      'https://gateway.test/proxy/v1',
    );
    expect(cleanUrl('https://gateway.test/responses'), 'https://gateway.test');
    for (final s in [
      '',
      'abc',
      'http://external.test/v1',
      'https://key@gateway.com',
      'https://gateway.com/?key=123',
    ]) {
      expect(checkUrl(s), isNotNull);
    }
    expect(checkUrl('http://127.0.0.1:18783/v1'), isNull);
  });
  test('Recent context includes only successful exchanges', () {
    final t = Thread('https://example.org');
    for (int i = 0; i < 20; i++) {
      t.turns.add(Turn('Q$i', 'm')..answer = 'A$i');
    }
    t.turns.add(
      Turn('partial', 'm')
        ..answer = 'bad'
        ..error = 'stopped',
    );
    t.turns.add(Turn('next', 'm'));
    final x = Thread.from(jsonDecode(jsonEncode(t))).context();
    expect(x.length, 33);
    expect(x.first['content'], 'Q4');
    expect(x.last['content'], 'next');
    expect(x.toString(), isNot(contains('bad')));
  });
  testWidgets('Set up, browse local conversations, search and remove', (
    w,
  ) async {
    w.view.devicePixelRatio = 1;
    w.view.physicalSize = const Size(420, 820);
    addTearDown(w.view.reset);
    final v = Memory();
    final t = Thread('https://api.openai.com/v1')
      ..turns.add(Turn('first', 'demo')..answer = 'response');
    await v.save('history', [t]);
    await w.pumpWidget(Luma(v));
    await w.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await w.ensureVisible(f);
      await w.tap(f);
      await w.pumpAndSettle();
    }

    await tap(find.byTooltip('菜单'));
    await tap(find.text('设置'));
    await tap(find.text('供应商'));
    await tap(find.text('OpenAI'));
    await w.enterText(find.byType(LumaField).at(0), '主供应商');
    expect(find.text('保存'), findsNothing);
    await w.scrollUntilVisible(
      find.text('保存配置'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await w.pumpAndSettle();
    await tap(find.text('保存配置'));
    expect(v.values['gateway']['items'][0]['label'], '主供应商');
    await w.tap(find.byTooltip('返回'));
    await w.pumpAndSettle();
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    await tap(find.byTooltip('菜单'));
    await tap(find.text('聊天历史'));
    await w.enterText(find.byType(TextField), 'missing');
    await w.pumpAndSettle();
    expect(find.text('未找到匹配的对话'), findsOneWidget);
    await w.enterText(find.byType(TextField), 'resp');
    await w.pumpAndSettle();
    await tap(find.text('first'));
    expect(find.text('response'), findsOneWidget);
    await tap(find.byTooltip('菜单'));
    await tap(find.text('聊天历史'));
    await tap(find.byTooltip('删除对话'));
    await tap(find.text('删除'));
    expect(v.values['history'], isEmpty);
  });
}
