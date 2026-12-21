import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

void main() {
  test(
    'Old files allow continuing only interrupted, stopped or failed text',
    () {
      for (final status in AnswerStatus.values) {
        for (final text in ['  ', '前文']) {
          final legacy = Turn('q', 'm', status: status)..answer = text;
          final turn = Turn.from(jsonDecode(jsonEncode(legacy)));
          expect(turn.current.providerId, isNull);
          expect(turn.current.protocol, isNull);
          expect(turn.canUndoContinuation, isFalse);
          final allowed =
              text == '前文' &&
              status != AnswerStatus.success &&
              status != AnswerStatus.streaming;
          expect(turn.canContinue, allowed);
          if (!allowed) expect(turn.beginContinuation, throwsStateError);
        }
      }
    },
  );

  test('An empty continuation cannot turn its old prefix into a success', () {
    for (final chunk in ['', ' \n']) {
      final turn = Turn('q', 'm')
        ..answer = '前文🙂  '
        ..finish(stopped: true)
        ..beginContinuation();
      final resumed = Turn.from(jsonDecode(jsonEncode(turn)))
        ..answer += chunk
        ..finish();
      expect(resumed.status, AnswerStatus.failed);
      expect(resumed.error, isNotEmpty);
      expect(resumed.answer, '前文🙂  ');
      expect(resumed.canContinue, isTrue);
      expect(resumed.canUndoContinuation, isFalse);
    }
  });

  test('Continuing the older version changes the last request destination', () {
    final turn =
        Turn('q', 'one', endpoint: 'a', providerId: 'x', protocol: 'chat')
          ..answer = 'partial'
          ..finish(stopped: true)
          ..regenerate(
            'two',
            endpoint: 'b',
            providerId: 'y',
            protocol: 'responses',
          )
          ..answer = 'done'
          ..finish()
          ..selectVersion(0);
    final thread = Thread('a')..turns.add(turn);
    expect(thread.lastEndpoint, 'b');
    turn
      ..beginContinuation()
      ..answer += ' done'
      ..finish()
      ..selectVersion(1);
    final restored = Thread.from(jsonDecode(jsonEncode(thread)));
    expect(restored.lastEndpoint, 'a');
    expect(restored.requiresConfirmation('b'), isTrue);
    final saved = restored.turns.single;
    expect(saved.versions.first.providerId, 'x');
    expect(saved.versions.first.protocol, 'chat');
    expect(saved.current.providerId, 'y');
    expect(saved.current.protocol, 'responses');
    expect(saved.canUndoContinuation, isFalse);
    saved
      ..selectVersion(0)
      ..undoContinuation();
    expect(saved.answer, 'partial');
    expect(saved.versions.last.answer, 'done');
    saved.regenerate('two', endpoint: 'b');
    expect(restored.lastEndpoint, 'b');
  });

  test('A stop then a failure keep both additions on the selected version', () {
    final turn = Turn('q', 'a')
      ..answer = 'old success'
      ..regenerate('b', endpoint: 'b')
      ..answer = '原文'
      ..note = 'tool note'
      ..tools.add({'name': 'clock'})
      ..current.images.add({'name': 'image'})
      ..usage.add({'total': 1})
      ..finish(error: '达到输出上限')
      ..selectVersion(1);
    final version = turn.current;
    turn.beginContinuation();
    expect(turn.status, AnswerStatus.streaming);
    expect(turn.error, isEmpty);
    expect(turn.canContinue, isFalse);
    expect(turn.answer, '原文');
    turn
      ..answer += '第一段'
      ..finish(stopped: true);
    expect(turn.current, same(version));
    expect(turn.status, AnswerStatus.stopped);
    final stoppedError = turn.error;
    turn.beginContinuation();
    expect(turn.canUndoContinuation, isFalse);
    turn
      ..answer += '第二段'
      ..usage.add({'total': 2})
      ..finish(error: '断流');
    expect(turn.answer, '原文第一段第二段');
    expect(turn.error, '断流');
    expect(turn.canContinue, isTrue);
    expect(turn.current, same(version));
    expect(turn.versions, hasLength(2));
    turn
      ..beginContinuation()
      ..finish();
    final saved = jsonEncode(turn);
    expect('原文'.allMatches(saved), hasLength(1));
    final restored = Turn.from(jsonDecode(saved));
    expect(restored.canUndoContinuation, isTrue);
    restored.undoContinuation();
    expect(restored.canUndoContinuation, isFalse);
    expect(restored.id, turn.id);
    expect(restored.current.id, version.id);
    expect(restored.answer, '原文第一段');
    expect(restored.status, AnswerStatus.stopped);
    expect(restored.error, stoppedError);
    expect(restored.tools.single['name'], 'clock');
    expect(restored.current.images.single['name'], 'image');
    expect(restored.note, 'tool note');
    expect(restored.usage.map((u) => u['total']), [1, 2]);
    expect(restored.versions.first.answer, 'old success');
  });

  test(
    'Reload keeps the latest saved chunk and undo boundary after a crash',
    () async {
      final root = await Directory.systemTemp.createTemp('luma-continuation-');
      addTearDown(() => root.delete(recursive: true));
      final disk = FileVault(root);
      final turn = Turn('q', 'a')
        ..answer = 'old success'
        ..regenerate('b', endpoint: 'b')
        ..answer = '🙂'
        ..finish(error: '达到输出上限')
        ..selectVersion(1)
        ..beginContinuation()
        ..answer += '半截';
      final thread = Thread('a')..turns.add(turn);
      await ConversationStore(disk).save([thread]);
      final loaded = await ConversationStore(disk).load();
      final restored = loaded.single.turns.single;
      expect(restored.current.id, turn.current.id);
      expect(restored.answer, '🙂半截');
      expect(restored.status, AnswerStatus.interrupted);
      expect(restored.canContinue, isTrue);
      expect(restored.canUndoContinuation, isTrue);
      restored.undoContinuation();
      expect(restored.answer, '🙂');
      expect(restored.status, AnswerStatus.failed);
      expect(restored.error, '达到输出上限');
      restored
        ..beginContinuation()
        ..answer += '完成'
        ..finish();
      expect(restored.status, AnswerStatus.success);
      expect(restored.answer, '🙂完成');
      expect(restored.canContinue, isFalse);
    },
  );

  test('A corrupt undo marker cannot truncate the original answer', () {
    final turn = Turn('q', 'm')..answer = '前🙂文';
    for (final offset in [-1, 0, 2, 4, 5, '1']) {
      final data = turn.toJson();
      data['versions'].single['undoContinuation'] = {
        'offset': offset,
        'status': 'interrupted',
        'error': '上次生成已中断',
      };
      expect(() => Turn.from(data), throwsFormatException);
    }
  });

  test(
    'Invalid continuation state cannot redirect recovery to a different version',
    () {
      final turn = Turn('q', 'm')
        ..answer = 'first'
        ..regenerate('b', endpoint: 'b')
        ..answer = 'second'
        ..finish(stopped: true)
        ..selectVersion(1)
        ..beginContinuation();
      for (final change in [
        {'lastRequestIndex': -1},
        {'lastRequestIndex': 0},
        {'lastRequestIndex': 2},
        {'fallback': 0},
        {'versionIndex': 0},
      ]) {
        expect(
          () => Turn.from(turn.toJson()..addAll(change)),
          throwsFormatException,
        );
      }
    },
  );
}
