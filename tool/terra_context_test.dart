// Manual paid comparison. Never run as part of flutter test discovery.
import 'dart:io';
import 'package:luma_agent/features/chat/request_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/agent.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/meter.dart';
import 'package:luma_agent/pricing.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/features/assistants/assistant_store.dart';

void main() {
  final original = HttpOverrides.current;
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = original;
  test(
    'Terra context comparison (billable)',
    () async {
      final vault = FileVault(
        Directory('docs/测试规范/Terra/profile/Luma/v2').absolute,
      );
      await Prices.instance.load(vault.read);
      final source = Book.read(await vault.read('gateway')).active;
      if (!source.responses ||
          source.model != 'gpt-6.1-terra' ||
          !source.url.startsWith('https://') ||
          source.key.isEmpty) {
        fail('Terra 配置不匹配');
      }
      final ledger = Ledger(vault);
      addTearDown(ledger.dispose);
      const local = ['function', 'local_time', 'ask_user', 'show_result'];
      const all = [...local, 'web_search'];
      final sid = Thread(source.url).id;
      final compare = Platform.environment['LUMA_TERRA_CONTEXT'] == 'compare';
      for (final (name, tools) in <(String, List<String>)>[
        if (compare) ...[
          ('control', all),
          ('keyed', all),
          ('keyedRepeat', all),
          ('demo', all),
        ] else ...[
          ('none', []),
          ('local', local),
          ('web', ['web_search']),
          ('all', all),
          ('repeat', all),
          ('card', local),
        ],
      ]) {
        const demo = '请用 GenUI 分别展示表格、清单、图表、时间线的简单示例。';
        final question = switch (name) {
          'demo' => demo,
          'card' => '用结果卡片展示一个清单，内容为看书、散步，仅展示卡片。',
          _ => '只回复ok',
        };
        final configured = Gateway.from({
          ...source.withTools(tools).toJson(),
          'requestMaxRetries': 0,
          'streamMaxRetries': 0,
        });
        final base = name == 'demo'
            ? toolsForQuestion(configured, question)
            : configured;
        final g = base.withPrompt(
          const AssistantProfile().instructions(
            base,
            hasFunctions: base.uses('function'),
          ),
        );
        final agent = Agent(ledger)
          ..askUser = (_) async => throw const Problem('对照不接受提问');
        final turn = Thread(source.url).id;
        var cards = 0;
        final answer = StringBuffer();
        try {
          await agent
              .run(
                g,
                [
                  {'role': 'user', 'content': question},
                ],
                answer.write,
                (_) {},
                sessionId: name == 'control' ? null : sid,
                turnId: turn,
                attemptId: turn,
                onActivity: (e) {
                  if (e['card'] != null) cards++;
                },
              )
              .timeout(
                const Duration(seconds: 35),
                onTimeout: () {
                  agent.stop();
                  fail('请求超时');
                },
              );
        } on Problem catch (e) {
          fail('Terra 请求失败 ${e.code}');
        }
        final rows = ledger.rows
            .where((r) => r.data['turnId'] == turn)
            .toList();
        expect(rows, isNotEmpty);
        for (final r in rows) {
          stdout.writeln(
            '$name ${r.state} in=${r.input} cached=${r.cache} fresh=${r.measuredFresh} tools=${r.toolInput} parts=${r.freshParts} cards=$cards',
          );
          expect(
            (await vault.loadRows()).singleWhere(
              (entry) => entry['id'] == r.id,
            )['in'],
            r.input,
          );
          expect(r.state, '成功');
        }
        expect(answer.isNotEmpty, true);
        if (name == 'card') expect(cards, greaterThan(0));
        if (name == 'demo') expect(cards, 4);
      }
    },
    skip: !const [
      'yes',
      'compare',
    ].contains(Platform.environment['LUMA_TERRA_CONTEXT']),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
