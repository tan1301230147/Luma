import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/services/agent/activity.dart';
import 'package:luma_agent/services/agent/tool_executor.dart';
import 'package:luma_agent/services/skills/skill_python.dart';
import 'package:luma_agent/services/skills/skill_store.dart';

import '../support/fixtures.dart' show Memory;

void main() {
  late SkillStore store;
  late SkillPython python;
  var approvals = 0;
  const input = {
    'entry': 'demo/scripts/demo.py',
    'args': ['21'],
    'stdin': '2',
  };
  setUp(() async {
    approvals = 0;
    store = SkillStore(Memory());
    await store.load();
    await store.install(
      LumaSkill(
        name: 'demo',
        source: 'sample',
        description: 'demo',
        body: 'run',
        scripts: const {
          'scripts/demo.py': 'import sys\nprint(int(sys.argv[1])*int(input()))',
        },
      ),
      enabled: true,
    );
    python = SkillPython(
      store,
      store.match('@demo'),
      (title, body) async {
        approvals++;
        expect(body, contains('supplier.invalid'));
        return true;
      },
      'supplier.invalid',
      () => false,
    );
  });
  ToolExecutor executor(Gateway g) => ToolExecutor(
    g,
    ToolActivity((_) {}),
    () => false,
    () async {},
    test: false,
    mcpTools: [],
    python: python,
  );
  test(
    'Approved offline CPython script executes through FFI and returns stdout',
    () async {
      final call = executor(const Gateway());
      expect(jsonEncode(call.available(0)), isNot(contains('import sys')));
      expect(
        await call.execute(
          call.validate(0, [ToolCall('1', 'skill_python', input)]),
        ),
        ['42\n'],
      );
      expect(approvals, 1);
    },
  );
  test(
    'An offline script uses consent and does not incur an external service charge',
    () async {
      final ledger = Ledger(Memory());
      await ledger.saveBudget(const CostBudget(turn: 1));
      const g = Gateway(
        rates: {
          defaultModel: [0, 0, 0],
        },
      );
      final activity = <Json>[];
      final executor = ToolExecutor(
        g,
        ToolActivity((_) {}, activity.add),
        () => false,
        () => ledger.checkBudget(
          g,
          sessionId: 's',
          turnId: 't',
          externalTool: true,
        ),
        test: false,
        mcpTools: [],
        python: python,
      );
      final batch = executor.validate(0, [
        ToolCall('1', 'skill_python', input),
      ]);
      expect(await executor.execute(batch), ['42\n']);
      expect(activity.last['label'], 'Python · demo/scripts/demo.py');
      expect(activity.last.containsKey('args'), isFalse);
      expect(activity.last.containsKey('stdin'), isFalse);
      expect(approvals, 1);
    },
  );
  test(
    'No script access if function or script permission is off or revoked',
    () async {
      for (final g in [
        const Gateway().withTools(['skill_python']),
        const Gateway().withTools(['function']),
      ]) {
        expect(
          () => executor(g).validate(0, [ToolCall('1', 'skill_python', input)]),
          throwsA(isA<Problem>()),
        );
      }
      await expectLater(
        python.call({...input, 'entry': 'demo/scripts/../other.py'}),
        throwsA(isA<Problem>()),
      );
      await store.configure(store.items.single.id, enabled: false);
      await expectLater(python.call(input), throwsA(isA<Problem>()));
      expect(approvals, 0);
    },
  );
  test('Rejected or changed script cannot execute after consent', () async {
    for (final revoke in [false, true]) {
      final restricted = SkillPython(
        store,
        store.match('@demo'),
        (_, _) async {
          if (revoke) await store.remove(store.items.single.id);
          return revoke;
        },
        'supplier.invalid',
        () => false,
      );
      await expectLater(restricted.call(input), throwsA(isA<Problem>()));
    }
  });
}
