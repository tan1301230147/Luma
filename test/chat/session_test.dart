import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/main.dart';

class Memory extends Vault {
  final bool damaged;
  Memory({this.damaged = false});
  final values = <String, dynamic>{};
  final rows = <Json>[];
  @override
  Future<List> loadRows() async {
    if (damaged) throw const FormatException("one invalid usage row");
    return rows;
  }

  @override
  Future<void> save(String k, Object data) async {
    values[k] = jsonDecode(jsonEncode(data));
  }

  @override
  Future<dynamic> read(String k) async => values[k];
  @override
  Future<void> putRow(Json row) async {}
  @override
  Future<void> deletePendingRow(String id) async {}
}

const g = Gateway(
  url: 'https://example.invalid/v1',
  key: 'synthetic',
  model: 'm',
  models: ['m'],
);
Future<Memory> launch(WidgetTester w, {bool broken = false}) async {
  // These cases exercise the compact drawer. Desktop uses a permanent list.
  w.view.devicePixelRatio = 1;
  w.view.physicalSize = const Size(420, 820);
  addTearDown(w.view.reset);
  final v = Memory(damaged: broken);
  await v.save('gateway', Book([g]).toJson());
  final thread = Thread(g.url)
    ..turns.add(Turn("example question", "m")..answer = "retained original");
  await v.save('history', [thread]);
  v.rows.add({
    'id': '123',
    'time': 1000,
    'model': 'm',
    'provider': 'example',
    'state': '成功',
    'in': 40,
    'out': 60,
    'total': 100,
    'sessionId': thread.id,
  });
  await w.pumpWidget(Luma(v));
  await w.pumpAndSettle();
  return v;
}

Future<void> tap(WidgetTester w, Finder f) async {
  await w.ensureVisible(f);
  await w.tap(f);
  await w.pumpAndSettle();
}

Future<void> first(WidgetTester w) async {
  await tap(w, find.byTooltip('菜单'));
  await tap(w, find.text("example question"));
}

void main() {
  testWidgets('从对话菜单直接打开会话用量，关闭后回到聊天', (w) async {
    await launch(w);
    await first(w);
    await tap(w, find.byTooltip('对话选项'));
    await tap(w, find.textContaining('会话').first);
    expect(find.text('最近一次请求'), findsOneWidget);
    await w.binding.handlePopRoute();
    await w.pumpAndSettle();
    expect(find.text('在对话中查找'), findsNothing);
    expect(find.text('retained original'), findsOneWidget);
  });
  testWidgets("draft retention observation", (w) async {
    await launch(w);
    await first(w);
    await w.enterText(find.byType(TextField), 'never sent');
    await tap(w, find.byTooltip('新对话'));
    await first(w);
    final saved = w.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(saved, 'never sent');
  });
  testWidgets("a broken ledger does not block normal chat", (w) async {
    await launch(w, broken: true);
    expect(find.byTooltip('发送'), findsOneWidget);
  });
  testWidgets("isolated temporary sessions are not written to disk", (w) async {
    final v = await launch(w);
    await tap(w, find.byTooltip('菜单'));
    await tap(w, find.text('临时对话'));
    await w.enterText(find.byType(TextField), 'secret draft');
    await w.pump(const Duration(seconds: 1));
    expect(jsonEncode(v.values), isNot(contains('secret draft')));
  });
}
