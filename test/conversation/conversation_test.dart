import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';

void main() {
  test('回答结束时间落盘，续写撤销恢复原时间，旧记录兼容', () {
    final t = Turn('q', 'm')
      ..answer = 'a'
      ..finish(stopped: true);
    final data = jsonDecode(jsonEncode(t.toJson()));
    expect(data['versions'][0]['finishedAt'], isA<String>());
    data['versions'][0]['finishedAt'] = '2026-01-01T01:02:03.000';
    final next = Turn.from(data)
      ..beginContinuation()
      ..answer = 'abc'
      ..finish();
    final restored = Turn.from(jsonDecode(jsonEncode(next.toJson())))
      ..undoContinuation();
    expect(
      restored.toJson()['versions'][0]['finishedAt'],
      '2026-01-01T01:02:03.000',
    );
    data['versions'][0].remove('finishedAt');
    expect(Turn.from(data).answer, 'a');
  });
  test(
    'Resuming a partial answer from another provider needs confirmation',
    () {
      final turn = Turn('q', 'alpha', endpoint: 'a')
        ..answer = 'partial'
        ..finish(stopped: true)
        ..regenerate('beta', endpoint: 'b')
        ..finish(error: 'failed')
        ..selectVersion(0);
      final thread = Thread('a')..turns.add(turn);
      expect(thread.requiresConfirmation('b'), isTrue);
      thread.confirmEndpoint('b');
      expect(thread.requiresConfirmation('b'), isFalse);
    },
  );

  test('Branch including an answer detaches all nested tool records', () {
    final thread = Thread('a')
      ..turns.add(
        Turn('q', 'alpha', endpoint: 'a')
          ..answer = 'full'
          ..tools.add({
            'name': 'clock',
            'meta': {'city': 'original'},
          }),
      )
      ..turns.add(Turn('next', 'alpha'));
    final branch = thread.branchFrom(0, includeAnswer: true);
    expect(branch.draft, isEmpty);
    expect(branch.draftAttachments, isEmpty);
    expect(branch.turns.single.answer, 'full');
    branch.turns.single.tools.first['meta']['city'] = 'new';
    expect(thread.turns.first.tools.first['meta']['city'], 'original');
  });

  test(
    'Confirmation follows actual requests across A → B → A, even after changing visible versions',
    () {
      final thread = Thread('a');
      final turn = Turn('q', 'one', provider: 'alpha', endpoint: 'a')
        ..answer = 'one';
      thread.turns.add(turn);
      expect(thread.requiresConfirmation('a'), isFalse);
      expect(thread.requiresConfirmation('b'), isTrue);
      turn.regenerate('two', provider: 'beta', endpoint: 'b');
      turn.answer = 'two';
      turn.finish();
      turn.selectVersion(0);
      final copy = Thread.from(jsonDecode(jsonEncode(thread)));
      expect(copy.turns.first.provider, 'alpha');
      expect(copy.turns.first.versions.last.provider, 'beta');
      expect(copy.lastEndpoint, 'b');
      expect(copy.requiresConfirmation('a'), isTrue);
      expect(copy.requiresConfirmation('b'), isTrue);
      copy.confirmEndpoint('b');
      expect(copy.requiresConfirmation('b'), isFalse);
      expect(
        Thread.from(jsonDecode(jsonEncode(copy))).requiresConfirmation('b'),
        isFalse,
      );
      copy.turns.add(Turn('q2', 'one', endpoint: 'a'));
      expect(copy.requiresConfirmation('b'), isTrue);
    },
  );

  test(
    'Provider confirmation covers each visible version until it changes',
    () {
      final thread = Thread('a')
        ..turns.add(Turn('q1', 'm', endpoint: 'a')..answer = 'a1')
        ..turns.add(Turn('q2', 'm', endpoint: 'a')..answer = 'a2');
      expect(thread.requiresConfirmation('b'), isTrue);
      thread.confirmEndpoint('b');
      thread.turns.add(Turn('q3', 'm', endpoint: 'b')..answer = 'b');
      expect(thread.requiresConfirmation('b'), isFalse);
      expect(thread.requiresConfirmation('a'), isTrue);
      thread.confirmEndpoint('a');
      thread.turns.add(Turn('q4', 'm', endpoint: 'a')..answer = 'a');
      expect(thread.requiresConfirmation('a'), isFalse);
      expect(thread.requiresConfirmation('b'), isTrue);
    },
  );

  test(
    'Optional local summary uses omitted successful turns only and fits its own budget',
    () {
      final thread = Thread('a')
        ..turns.add(
          Turn('removed', 'm')
            ..answer = '🙂' * 1000
            ..note = 'tool metadata',
        )
        ..turns.add(
          Turn('failure', 'm')
            ..answer = 'bad'
            ..finish(error: 'failed'),
        )
        ..turns.add(Turn('included', 'm')..answer = 'visible')
        ..turns.add(Turn('latest', 'm'));
      final summary = thread.localSummary(maxTurns: 1, summaryTokens: 64);
      expect(summary, contains('removed'));
      expect(summary, contains('🙂'));
      for (final value in [
        'tool metadata',
        'failure',
        'included',
        'latest',
        '�',
      ]) {
        expect(summary, isNot(contains(value)));
      }
      expect(estimateTokens(summary), lessThanOrEqualTo(64));
      expect(thread.localSummary(), isEmpty);
      expect(thread.localSummary(maxTurns: 1, summaryTokens: 0), isEmpty);
    },
  );

  test(
    'Only selected successes enter history, in order with budgeted attachments',
    () {
      final thread = Thread('a')
        ..turns.add(
          Turn(
            'dropped',
            'm',
            attachments: [
              {'kind': 'image', 'size': 100},
            ],
          )..answer = 'long',
        )
        ..turns.add(
          Turn('q', 'm')
            ..answer = 'original'
            ..regenerate('m', endpoint: 'a')
            ..answer = 'chosen'
            ..finish(),
        )
        ..turns.add(
          Turn('p', 'm', status: AnswerStatus.streaming)..answer = 'partial',
        )
        ..turns.add(
          Turn('f', 'm')
            ..answer = 'failed'
            ..finish(error: 'no'),
        )
        ..turns.add(
          Turn('s', 'm')
            ..answer = 'stopped'
            ..finish(stopped: true),
        )
        ..turns.add(
          Turn(
            'z',
            'm',
            attachments: [
              {'kind': 'text', 'size': 3},
            ],
          ),
        );
      final context = thread.context(maxTokens: 32);
      expect(context.map((e) => e['content']), ['q', 'chosen', 'z']);
      expect(context.last['attachments'], [
        {'kind': 'text', 'size': 3},
      ]);
      expect(thread.context(maxTokens: 0), [context.last]);
    },
  );

  test(
    'Attachment and tool estimates ignore image data and count tool outputs',
    () {
      int estimate(Map<String, dynamic> payload) =>
          estimateMessageTokens([payload]);
      expect(
        estimate({
          'content': [
            {'type': 'input_image', 'image_url': 'a' * 100000},
          ],
        }),
        1540,
      );
      expect(
        estimate({
          'content': [
            {
              'type': 'image_url',
              'image_url': {'url': 'test'},
            },
          ],
        }),
        1540,
      );
      expect(
        estimate({'type': 'function_call_output', 'output': '中' * 20}),
        24,
      );
      expect(
        estimate({
          'content': [
            {
              'type': 'tool-result',
              'output': {'value': 'abc'},
            },
          ],
        }),
        5,
      );
      expect(estimate({'type': 'function_call', 'arguments': 'a' * 1200}), 404);
    },
  );

  test(
    'Retry with empty output retains the selected success and its metadata',
    () {
      final turn = Turn('q', 'a', endpoint: 'a')
        ..answer = 'first'
        ..tools.add({'name': 'clock'})
        ..regenerate('b', endpoint: 'b')
        ..answer = 'second'
        ..finish()
        ..selectVersion(0)
        ..regenerate('c', endpoint: 'c')
        ..finish();
      final copy = Turn.from(jsonDecode(jsonEncode(turn)));
      expect(copy.versionIndex, 0);
      expect(copy.answer, 'first');
      expect(copy.tools.single['name'], 'clock');
      expect(copy.versions.last.status, AnswerStatus.failed);
      expect(copy.versions.last.error, isNotEmpty);
      expect(copy.versions.map((v) => v.id).toSet(), hasLength(3));
    },
  );

  test(
    'A failed retry also recovers the last success if a failure was selected',
    () {
      final turn = Turn('q', 'a')
        ..answer = 'a'
        ..regenerate('b', endpoint: 'b')
        ..finish(stopped: true)
        ..selectVersion(1)
        ..regenerate('c', endpoint: 'c')
        ..finish(error: 'failed');
      expect(turn.answer, 'a');
      expect(turn.versions[1].status, AnswerStatus.stopped);
      expect(turn.versions[2].error, 'failed');
    },
  );

  test('Branch draft and prior turns are independent of the source', () {
    final parent = Thread('a', temporary: true)
      ..turns.add(Turn('q1', 'm')..answer = 'a')
      ..turns.add(
        Turn(
          'q2',
          'm',
          attachments: [
            {'name': 'report'},
          ],
        )..answer = 'b',
      )
      ..turns.add(Turn('q3', 'm'));
    final branch = parent.branchFrom(1);
    expect(branch.id, isNot(parent.id));
    expect(branch.draft, 'q2');
    expect(branch.temporary, isTrue);
    branch.turns.single.answer = 'edited';
    branch.draftAttachments.single['name'] = 'new';
    expect(parent.turns.first.answer, 'a');
    expect(parent.turns[1].attachments.single['name'], 'report');
  });

  test('Thread and turn IDs survive a JSON round trip', () {
    final thread = Thread('https://example.org')
      ..turns.add(Turn('hello', 'm')..answer = 'world');
    final raw = jsonDecode(jsonEncode(thread));
    expect(raw['id'], isNotEmpty);
    expect(raw['turns'][0]['id'], isNotEmpty);
    final saved = jsonDecode(jsonEncode(Thread.from(raw)));
    expect(saved['id'], raw['id']);
    expect(saved['turns'][0]['id'], raw['turns'][0]['id']);
  });

  test(
    'History budget drops oversized turns without truncating the prompt',
    () {
      final thread = Thread('https://example.org')
        ..turns.add(Turn('large', 'm')..answer = 'a' * 80000)
        ..turns.add(Turn('small', 'm')..answer = 'ok')
        ..turns.add(Turn('now', 'm'));
      expect(thread.context().length, 3);
      expect(thread.context().map((m) => m['content']), ['small', 'ok', 'now']);
    },
  );
}
