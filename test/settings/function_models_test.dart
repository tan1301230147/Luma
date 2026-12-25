import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';

import 'package:luma_agent/preferences.dart';
import '../support/test_page.dart';
import '../support/viewports.dart';
import '../support/fixtures.dart' show Memory;

void main() {
  setUpMobileViewport();
  for (final size in Viewports.all) {
    testWidgets('标题模型可选、取消和关闭，对话模型不变 $size', (w) async {
      w.useViewport(size);
      var book = Book([
        const Gateway(
          id: 'one',
          model: 'chat',
          key: 'fake',
          models: ['chat', 'naming'],
        ),
      ]);
      final vault = Memory();
      await w.pumpWidget(
        TestPage(
          home: Preferences(() => book, (_) async {}, (next) async {
            await vault.save('gateway', next.toJson());
            book = Book.read(await vault.read('gateway'));
          }, vault),
        ),
      );
      Future<void> tap(String label) async {
        final item = find.text(label);
        await w.ensureVisible(item);
        await w.pumpAndSettle();
        await w.tap(item);
        await w.pumpAndSettle();
      }

      await tap('功能模型');
      expect(find.textContaining('可能产生费用'), findsOneWidget);
      await tap('naming');
      expect(book.active.model, 'chat');
      expect(book.titleGateway?.model, 'naming');
      await tap('功能模型');
      await w.binding.handlePopRoute();
      await w.pumpAndSettle();
      expect(book.titleGateway?.model, 'naming');
      await tap('功能模型');
      await tap('不使用模型');
      expect(book.titleGeneration, isNull);
      expect(book.active.model, 'chat');
    });
  }
  const a = Gateway(id: 'a', model: 'chat', models: ['chat', 'title']);
  const b = Gateway(id: 'b', model: 'another');
  final binding = {'providerId': 'a', 'model': 'title'};
  final raw = {
    ...Book([a, b], 1).toJson(),
    'functionModels': {'titleGeneration': binding},
  };
  test('标题模型只保存引用，切换对话模型和清理旧提示词均保留，移除模型则清空', () {
    for (final book in [Book.read(raw), parseConfig(raw)]) {
      expect(book.active.id, 'b');
      expect(
        book
            .put(0, a.choose('title'))
            .withoutLegacyPrompts()
            .toJson()['functionModels'],
        raw['functionModels'],
      );
      expect(book.remove(0).toJson()['functionModels'], isNull);
      expect(
        book
            .put(0, const Gateway(id: 'a', model: 'chat'))
            .toJson()['functionModels'],
        isNull,
      );
    }
  });
  test('不接受失效或含密钥的标题模型引用', () {
    for (final value in [
      'bad',
      {'providerId': 'wrong', 'model': 'title'},
      {...binding, 'key': 'forbidden'},
    ]) {
      expect(
        () => parseConfig({
          ...raw,
          'functionModels': {'titleGeneration': value},
        }),
        throwsFormatException,
      );
    }
  });
}
