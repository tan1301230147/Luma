import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/pricing.dart';
import 'package:luma_agent/style.dart';
import 'package:luma_agent/stats.dart';
import 'package:luma_agent/follow_chat.dart';
import 'widget_test.dart' show Memory;

class TestVault extends Memory {
  final writes = <Json>[];
  @override
  Future<void> clearRows() async {
    writes.clear();
  }

  @override
  Future<void> putRow(Json row) async {
    writes.add({...row});
  }
}

void main() {
  test(
    'Backfill estimates once and preserve original cost and missing usage',
    () async {
      final vault = TestVault();
      final ledger = Ledger(vault);
      final prices = Prices.instance;
      final initial = prices.values;
      addTearDown(() => prices.values = initial);
      prices.values = {
        defaultModel: [8, 40, .4, 10],
      };
      final sample = {
        'name': 'OpenAI',
        'provider': 'OpenAI',
        'model': defaultModel,
        'state': '成功',
        'in': 94,
        'out': 157,
        'total': 251,
      };
      final row = RecordRow({...sample});
      final billed = RecordRow({...sample, 'billed': true, 'cost': .25});
      final missing = RecordRow({...sample, 'out': null, 'state': '失败'});
      final saved = RecordRow({
        ...sample,
        'cache': 0,
        'rates': [1, 2, 3, 4],
      });
      ledger.rows = [row, billed, missing, saved];
      await ledger.fillMissing(Book.read(null));
      expect(row.cost, closeTo(.007032, 1e-10));
      expect(row.data['rateSource'], contains('历史补估'));
      expect(row.cache, isNull);
      expect(billed.cost, .25);
      expect(missing.cost, isNull);
      expect(saved.cost, closeTo(.000408, 1e-10));
      prices.values = {
        defaultModel: [80, 400, 4, 100],
      };
      await ledger.fillMissing(Book.read(null));
      expect(vault.writes.length, 2);
      ledger.rows.add(RecordRow({...sample}));
      final pending = ledger.fillMissing(Book.read(null));
      expect(ledger.rows.last.cost, closeTo(.07032, 1e-10));
      await ledger.clear();
      expect(await pending, 0);
      expect(vault.writes, isEmpty);
      expect(row.cost, closeTo(.007032, 1e-10));
    },
  );

  testWidgets(
    'A short drag suspends streaming, resume button and manual end restore following',
    (w) async {
      late ScrollController sc;
      var height = 1250.0;
      Future<void> frame() async {
        await w.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FollowChat((s) {
                sc = s;
                return ListView(
                  controller: s,
                  children: [SizedBox(height: height)],
                );
              }),
            ),
          ),
        );
        await w.pumpAndSettle();
      }

      await frame();
      expect(sc.position.extentAfter, 0);
      final finger = await w.startGesture(const Offset(220, 230));
      await finger.moveBy(const Offset(0, 28));
      await w.pump();
      await finger.moveBy(const Offset(0, 42));
      await w.pump();
      final held = sc.offset;
      expect(sc.position.extentAfter, inInclusiveRange(1, 109));
      height += 65;
      await frame();
      expect(sc.offset, held);
      await w.pump(const Duration(milliseconds: 500));
      await finger.up();
      await w.pumpAndSettle();
      height += 380;
      await frame();
      expect(sc.offset, held);
      await w.tap(find.byTooltip('回到最新消息'));
      await w.pumpAndSettle();
      expect(sc.position.extentAfter, 0);
      height += 210;
      await frame();
      expect(sc.position.extentAfter, 0);
      await w.drag(find.byType(ListView), const Offset(0, 128));
      await w.pumpAndSettle();
      expect(find.byTooltip('回到最新消息'), findsOneWidget);
      await w.drag(find.byType(ListView), const Offset(0, -480));
      await w.pumpAndSettle();
      height += 210;
      await frame();
      expect(sc.position.extentAfter, 0);
      expect(find.byTooltip('回到最新消息'), findsNothing);
    },
  );
  for (final size in [
    const Size(375, 812),
    const Size(320, 680),
    const Size(844, 390),
  ]) {
    testWidgets('anchored filters and custom calendar $size', (w) async {
      w.view.devicePixelRatio = 1;
      w.view.physicalSize = size;
      addTearDown(w.view.resetDevicePixelRatio);
      addTearDown(w.view.resetPhysicalSize);
      final ledger = Ledger(Memory())
        ..rows = [
          RecordRow({
            'time': DateTime.now().millisecondsSinceEpoch,
            'provider': 'OpenAI',
            'model': defaultModel,
            'state': '成功',
            'status': 200,
            'total': 251,
            'cost': .007032,
          }),
        ];
      await w.pumpWidget(
        MaterialApp(
          theme: design(dark: true),
          builder: (ctx, page) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
            ),
            child: page!,
          ),
          home: Stats(ledger),
        ),
      );
      await w.pumpAndSettle();
      Future<void> tap(Finder f) async {
        if (f.hitTestable().evaluate().isEmpty) {
          await w.ensureVisible(f);
          await w.pumpAndSettle();
        }
        await w.tap(f);
        await w.pumpAndSettle();
        expect(w.takeException(), isNull);
      }

      Finder key(String label) => find.byKey(ValueKey('trigger-$label'));
      final popup = find.byKey(const ValueKey('usage-popup'));
      await tap(key('供应商'));
      expect(
        w.getTopLeft(popup).dy,
        closeTo(w.getBottomLeft(key('供应商')).dy + 6, .1),
      );
      await tap(find.text('OpenAI'));
      await tap(key('状态与状态码'));
      expect(find.text('清除筛选'), findsNothing);
      expect(find.text('200'), findsNothing);
      if (size.width == 375) {
        expect(w.getSize(popup).width, 174);
        expect(w.getSize(popup).height, 252);
        expect(w.getTopLeft(find.text('成功')).dx - w.getTopLeft(popup).dx, 54);
      }
      await tap(find.text('状态码'));
      await tap(find.text('200'));
      expect(find.text('HTTP 200'), findsOneWidget);
      await tap(key('状态与状态码'));
      await tap(find.text('清除筛选'));
      expect(find.text('HTTP 200'), findsNothing);
      await tap(key('状态与状态码'));
      await tap(find.text('成功'));
      await tap(key('日期'));
      await tap(find.text('近 14 天'));
      expect(find.text('近 14 天'), findsOneWidget);
      await tap(key('日期'));
      await tap(find.text('自定义时间'));
      expect(w.getRect(popup).bottom, lessThanOrEqualTo(size.height));
      await tap(find.text('取消'));
      expect(find.text('近 14 天'), findsOneWidget);
    });
  }
}
