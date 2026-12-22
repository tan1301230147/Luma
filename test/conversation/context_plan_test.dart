import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/features/chat/request_plan.dart';

void main() {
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
