import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/request_plan.dart';

void main() {
  test('仅明确的本地任务省略联网，不影响搜索意图、未知意图和关闭设置', () {
    const g = Gateway();
    for (final text in ['只回复OK', '你好', '请翻译以下内容：测试', '请用 GenUI 演示图表']) {
      expect(
        toolsForQuestion(g, text).uses('web_search'),
        isFalse,
        reason: text,
      );
      expect(g.uses('web_search'), isTrue);
    }
    for (final text in [
      '搜一下表格示例',
      '只回复比赛冠军',
      '今天热搜清单示例',
      '帮我继续',
      'https://example.com 图表演示',
      'search GenUI example',
    ]) {
      expect(toolsForQuestion(g, text), same(g), reason: text);
    }
    final disabled = g.withTools([]);
    expect(toolsForQuestion(disabled, '请联网'), same(disabled));
    final persistent = g.tune('persistent');
    expect(toolsForQuestion(persistent, '你好'), same(persistent));
  });
  test('跨轮同 ID 只保留最近的时间，其他调用和历史正文不变', () {
    const g = Gateway(apiTools: ['function', 'local_time']);
    final thread = Thread('clock');
    for (final (id, text) in [('a', 'old'), ('b', 'other'), ('a', 'latest')]) {
      final turn = Turn(
        text,
        g.model,
        endpoint: g.url,
        providerId: g.id,
        protocol: g.protocol,
      )..answer = 'reply $text';
      turn.current.initialClock = (id: id, output: text);
      thread.turns.add(turn);
    }
    final messages = planRequest(
      thread,
      'next',
      [],
      g,
      functions: const [
        {'name': 'local_time'},
      ],
    ).messages;
    expect(messages.map((m) => m['content']).whereType<String>(), [
      'old',
      'reply old',
      'other',
      'reply other',
      'latest',
      'reply latest',
      'next',
    ]);
    expect(
      [
        for (final m in messages)
          if (m['role'] == 'tool') m['content'].single['output']['value'],
      ],
      ['other', 'latest'],
    );
    expect(
      [
        for (final m in messages)
          if (m['content'] is List) m['content'].single['toolCallId'],
      ],
      ['b', 'b', 'a', 'a'],
    );
  });

  test('Responses preserves an authorized leading clock pair across turns', () {
    const g = Gateway(apiTools: ['function', 'local_time', 'web_search']);
    final turn = Turn(
      'one',
      g.model,
      endpoint: g.url,
      providerId: g.id,
      protocol: g.protocol,
    )..answer = 'reply';
    const time = '2025-01-01 12:00:00 星期三 UTC+08:00';
    turn.current.initialClock = (id: 'call_a', output: time);
    final thread = Thread('one')..turns.add(turn);
    const functions = <Json>[
      {'name': 'local_time'},
    ];
    final history = planRequest(
      thread,
      'two',
      [],
      g,
      functions: functions,
    ).messages;
    expect(history.map((m) => m['role']), [
      'user',
      'assistant',
      'tool',
      'assistant',
      'user',
    ]);
    expect(history[1]['content'].single['toolCallId'], 'call_a');
    expect(history[2]['content'].single['toolCallId'], 'call_a');
    expect(history[2]['content'].single['output']['value'], time);
    expect(history[3]['content'], 'reply');
    expect(planRequest(thread, 'two', [], g).messages, hasLength(3));
    expect(
      planRequest(
        thread,
        'two',
        [],
        const Gateway(id: 'other', apiTools: ['function', 'local_time']),
        functions: functions,
      ).messages,
      hasLength(3),
    );
    expect(
      planRequest(
        thread,
        'one',
        [],
        g,
        retry: true,
        functions: functions,
      ).messages,
      hasLength(1),
    );
    const limited = Gateway(
      prompt: 'x',
      apiTools: ['function', 'local_time', 'web_search'],
      modelOptions: {
        defaultModel: ModelOptions(contextWindow: 100, outputBudget: 10),
      },
    );
    expect(
      planRequest(thread, 'two', [], limited, functions: functions).messages,
      hasLength(1),
    );
    expect(turn.current.toJson().toString(), isNot(contains(time)));
    turn.current.initialClock = null;
    expect(
      planRequest(thread, 'two', [], limited, functions: functions).messages,
      hasLength(3),
    );
  });

  test(
    'Tool schemas and arguments cannot disguise content as a message or file',
    () {
      for (final key in ['role', 'type']) {
        final data = {
          key: {'type': 'image', 'description': '中' * 2000},
        };
        expect(
          estimateMessageTokens([
            {
              'type': 'function',
              'inputSchema': {'properties': data},
            },
          ]),
          greaterThanOrEqualTo(2000),
        );
        expect(
          estimateMessageTokens([
            {
              'type': 'tool-call',
              'input': {
                'type': 'file',
                'kind': 'text',
                'size': 1,
                'payload': data,
              },
            },
          ]),
          greaterThanOrEqualTo(2000),
        );
      }
    },
  );

  test('Malformed attachment sizes cannot wrap and admit older history', () {
    const max = 0x7fffffffffffffff;
    final files = [
      {'kind': 'text', 'size': max},
      {'kind': 'text', 'size': 100},
    ];
    final t = Thread('a')
      ..turns.add(Turn('private', 'm')..answer = 'older')
      ..turns.add(Turn('new', 'm', attachments: files));
    expect(t.context(), hasLength(1));
    expect(estimateMessageTokens(t.context()), max);
    expect(
      estimateMessageTokens([
        {'kind': 'document', 'size': max},
      ]),
      32772,
    );
  });

  test('History and estimates follow the selected version and latest text', () {
    final t = Thread('a');
    for (var n = 0; n < 78; n++) {
      t.turns.add(Turn('q$n', 'm')..answer = 'abc');
    }
    t.turns.add(Turn('now', 'm'));
    final previous = t.turns[77];
    expect(t.context(maxTurns: 80), hasLength(157));
    expect(t.context(maxTokens: 15), hasLength(3));
    previous.answer = '中' * 500;
    expect(t.context(maxTokens: 15), hasLength(1));
    previous.regenerate('m', endpoint: 'a');
    previous.answer = 'abc';
    previous.finish();
    expect(t.context(maxTokens: 15), hasLength(3));
    previous.selectVersion(0);
    expect(t.context(maxTokens: 15), hasLength(1));
  });

  test('Hosted definitions consume history budget only when sent', () {
    final t = Thread('a')..turns.add(Turn('one', 'm')..answer = '中' * 67);
    const g = Gateway(
      model: 'm',
      models: ['m'],
      prompt: 'x',
      modelOptions: {'m': ModelOptions(contextWindow: 110, outputBudget: 10)},
    );
    expect(planRequest(t, 'new', [], g.withTools([])).messages, hasLength(3));
    expect(
      planRequest(t, 'new', [], g.withTools(['web_search'])).messages,
      hasLength(1),
    );
  });

  test(
    'Reservation includes instructions, current question and continuation',
    () {
      final t = Thread('a')..turns.add(Turn('one', 'm')..answer = '中' * 50);
      const g = Gateway(
        model: 'm',
        prompt: 'x',
        modelOptions: {'m': ModelOptions(contextWindow: 118, outputBudget: 10)},
      );
      final plan = planRequest(t, 'new', [], g);
      expect(plan.messages, hasLength(3));
      expect(plan.warning, contains('即将用满'));
      final resume = planRequest(t, 'new', [], g, partial: '中' * 10);
      expect(resume.messages, hasLength(3));
      expect(resume.messages.first['content'], 'new');
      expect(resume.warning, contains('省略'));
    },
  );
}
