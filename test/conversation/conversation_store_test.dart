import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/infrastructure/storage/rollout.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

class _FailSecondDelete extends RolloutLog {
  _FailSecondDelete(super.root);
  int deletes = 0;
  @override
  Future<void> deleteThread(String id) async {
    if (++deletes == 2) throw const FileSystemException('deletion failed');
    await super.deleteThread(id);
  }
}

class _FailingVault extends FileVault {
  _FailingVault(super.root);
  late final _log = _FailSecondDelete(root);
  @override
  RolloutLog get log => _log;
}

void main() {
  late FileVault disk;
  late ConversationStore store;
  late Thread first, second;
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp(
      'luma-conversation-',
    );
    addTearDown(() => directory.delete(recursive: true));
    disk = FileVault(directory);
    store = ConversationStore(disk);
    first = Thread('a')
      ..turns.add(Turn('q1', 'm', endpoint: 'a')..answer = 'answer1');
    second = Thread('b')
      ..turns.add(Turn('q2', 'm', endpoint: 'b')..answer = 'answer2');
  });

  File journal(Thread t) => disk.root
      .listSync(recursive: true)
      .whereType<File>()
      .singleWhere((file) => file.path.endsWith('${rolloutId(t.id)}.jsonl'));
  File indexFile() => File('${disk.root.path}/session_index.jsonl');
  test('Only committed rollouts restore, including archived threads', () async {
    await disk.save('conversation-${second.id}', {
      'id': second.id,
      'turns': [],
    });
    await disk.save('conversation-index', {
      'version': 2,
      'threads': [
        {'id': second.id},
      ],
    });
    await disk.putRow({'id': '123', 'sessionId': second.id, 'state': 'done'});
    expect(await store.load(), isEmpty);
    first.draft = 'private draft';
    await store.save([first]);
    expect(await disk.file('conversation-${first.id}').exists(), isFalse);
    final lines = await disk.log.read(first.id);
    expect(lines.first['type'], 'session_meta');
    expect(
      lines
          .where((e) => e['type'] == 'response_item')
          .map((e) => e['payload']['content'][0]['text']),
      ['q1', 'answer1'],
    );
    first.archived = true;
    await store.save([first]);
    expect(
      await Directory('${disk.root.path}/archived_sessions').list().length,
      1,
    );
    await disk.putRow({'id': '234', 'sessionId': first.id, 'state': 'done'});
    await disk.clearRows();
    expect(await disk.loadRows(), isEmpty);
    final restored = (await ConversationStore(
      FileVault(disk.root),
    ).load()).single;
    expect(restored.archived, isTrue);
    expect(restored.turns.single.answer, 'answer1');
    expect(restored.draft, 'private draft');
    expect(await disk.read('conversation-${second.id}'), {
      'id': second.id,
      'turns': [],
    });
    restored.archived = false;
    await store.save([restored]);
    expect(
      await Directory('${disk.root.path}/archived_sessions').list().length,
      0,
    );
  });

  test(
    'Temporary sessions stay off disk, edits append and deleting history preserves unrelated usage',
    () async {
      await disk.putRow({'id': '123'});
      await store.save([
        first,
        second,
        Thread('x', temporary: true)..draft = 'private',
      ]);
      final original = await journal(first).readAsString();
      first.draft = 'edit';
      await store.save([first, second], changed: first);
      final edited = await journal(first).readAsString();
      expect(edited, startsWith(original));
      expect('answer1'.allMatches(edited), hasLength(1));
      expect(edited, isNot(contains('private')));
      expect(await indexFile().readAsLines(), hasLength(2));
      await store.save([second]);
      expect(await disk.log.read(first.id), isEmpty);
      expect((await store.load()).single.id, second.id);
      await store.save([]);
      expect(await store.load(), isEmpty);
      expect((await disk.loadRows()).single['id'], '123');
    },
  );

  test(
    'Rebuild missing index, isolate bad metadata, preserve damaged journal',
    () async {
      await store.save([first, second]);
      final file = journal(first);
      final original = await file.readAsString();
      final lines = await file.readAsLines();
      final last = jsonDecode(lines.last);
      last['luma']['state']['anchor'] = true;
      lines.last = jsonEncode(last);
      final broken = lines.join('\n');
      await file.writeAsString(broken);
      await indexFile().delete();
      final visible = await store.load();
      expect(visible.single.id, second.id);
      expect(store.damagedCount, 1);
      expect(store.indexRecovered, isTrue);
      await store.save(visible);
      expect(await file.readAsString(), broken);
      await file.writeAsString(original);
      expect(await store.load(), hasLength(2));
    },
  );

  test(
    'Index lists sessions without reading message pages, and is disposable',
    () async {
      for (var i = 0; i < 40; i++) {
        first.turns.add(Turn('q$i', 'm')..answer = 'a$i');
      }
      await store.save([first]);
      final reloaded = (await store.load()).single;
      final pages = reloaded.turns as TurnPages;
      expect(pages.loaded, isEmpty);
      expect(reloaded.title, 'q1');
      expect(reloaded.listing?['preview'], 'a39');
      expect(pages.loaded, isEmpty);
      expect(pages.last.answer, 'a39');
      expect(pages.loaded, hasLength(1));
      reloaded.draft = 'new';
      await store.save([reloaded]);
      expect(pages.loaded, hasLength(1));
      await indexFile().delete();
      final rebuilt = (await store.load()).single;
      expect(rebuilt.turns, hasLength(41));
      expect(rebuilt.turns[22].answer, 'a21');
      expect(rebuilt.draft, 'new');
      expect(store.indexRecovered, isTrue);
    },
  );

  test(
    'Clearing usage, archive and undo preserve unread pages and metadata',
    () async {
      first.turns.add(Turn('later', 'm')..answer = 'next');
      await store.save([first]);
      await disk.putRow({
        'id': '81',
        'sessionId': first.id,
        'state': 'done',
        'in': 15,
      });
      first.draft = 'saved';
      await store.save([first]);
      final t = (await store.load()).single;
      expect(t.turns, isA<TurnPages>());
      await disk.clearRows();
      t.archived = true;
      await store.save([t]);
      final archived = (await store.load()).single;
      expect(archived.turns, isA<TurnPages>());
      await store.save([]);
      expect(await disk.log.read(t.id), isEmpty);
      await store.save([archived]);
      final restored = (await store.load()).single;
      expect(restored.turns.map((v) => v.answer), ['answer1', 'next']);
      expect(restored.draft, 'saved');
      expect(restored.archived, isTrue);
      expect(await disk.loadRows(), isEmpty);
    },
  );

  test(
    'Compacted context survives restart without duplicating history',
    () async {
      final version = first.turns.single.current;
      version.compacted = 'bounded excerpt';
      await store.save([first]);
      first.draft = 'edit';
      await store.save([first]);
      final events = await disk.log.read(first.id);
      expect(
        events
            .where((e) => e['type'] == 'compacted')
            .single['payload']['message'],
        'bounded excerpt',
      );
      expect(
        (await store.load()).single.turns.single.current.compacted,
        'bounded excerpt',
      );
    },
  );

  test('Archived index pages can move before the first read', () async {
    await store.save([first]);
    final t = (await store.load()).single;
    t.archived = true;
    await store.save([t]);
    expect(t.turns.single.answer, 'answer1');
    final archived = (await store.load()).single;
    archived.archived = false;
    await store.save([archived]);
    expect(archived.turns.single.answer, 'answer1');
  });

  test('Unreadable cached pages cannot silently replace history', () async {
    await store.save([first]);
    final t = (await store.load()).single;
    final file = journal(first);
    final saved = await file.readAsBytes();
    await file.delete();
    t.draft = 'new edit';
    await expectLater(store.save([t]), throwsA(isA<FileSystemException>()));
    expect(await file.exists(), isFalse);
    await file.writeAsBytes(saved);
    expect((await store.load()).single.turns.single.answer, 'answer1');
  });

  test(
    'Opting out still journals turn boundaries and replays the selected version',
    () async {
      first.debugLogging = false;
      final turn = first.turns.single;
      await store.save([first]);
      turn.regenerate('new', endpoint: 'b');
      await store.save([first]);
      turn.answer = 'partial';
      await store.save([first]);
      turn.finish(stopped: true);
      await store.save([first]);
      final events = await disk.log.read(first.id);
      final types = events.map((e) => e['payload']['type']).toList();
      expect(types.where((v) => v == 'task_started'), hasLength(2));
      expect(types.where((v) => v == 'task_complete'), hasLength(1));
      expect(types.where((v) => v == 'turn_aborted'), hasLength(1));
      final loaded = (await store.load()).single;
      expect(loaded.debugLogging, isFalse);
      expect(loaded.turns.single.answer, 'answer1');
      expect(loaded.turns.single.versions.last.answer, 'partial');
    },
  );

  test(
    'Previous diagnostic files do not become chats, budget rows or clear targets',
    () async {
      await disk.putRow({
        'id': '4242',
        'sessionId': first.id,
        'state': '成功',
        'in': 4,
      });
      final file = journal(first);
      final lines = await file.readAsLines();
      final header = jsonDecode(lines.first);
      header['luma'].remove('format');
      lines.first = jsonEncode(header);
      final old = lines.join('\n');
      await file.writeAsString(old);
      final next = FileVault(disk.root);
      expect(await ConversationStore(next).load(), isEmpty);
      expect(await next.loadRows(), isEmpty);
      await next.clearRows();
      expect(await file.readAsString(), old);
    },
  );

  test('A changed index cannot silently omit referenced attachments', () async {
    first.turns.single.attachments.add({'id': 'a' * 32});
    await store.save([first]);
    final index = jsonDecode(await indexFile().readAsString());
    index['cache']['listing']['files'] = [];
    await indexFile().writeAsString(jsonEncode(index));
    final repaired = (await store.load()).single;
    expect(repaired.turns.single.attachments.single['id'], 'a' * 32);
    expect((await store.load()).single.listing?['files'], ['a' * 32]);
  });

  test('Torn transaction cannot replace earlier complete turns', () async {
    await store.save([first]);
    first.turns.add(Turn('new', 'm')..answer = 'lost');
    await store.save([first]);
    final file = journal(first);
    final lines = await file.readAsLines()
      ..removeLast();
    await file.writeAsBytes([...utf8.encode(lines.join('\n')), 10, 0xe4]);
    final recovered = (await store.load()).single;
    expect(recovered.turns.single.answer, 'answer1');
    expect(store.tornTail, isTrue);
    recovered.draft = 'again';
    await store.save([recovered]);
    expect((await store.load()).single.draft, 'again');
  });

  test(
    'Fork points to parent and revert removes the boundary and later turns',
    () async {
      first.turns.add(Turn('second', 'm')..answer = 'second answer');
      final fork = first.branchFrom(0);
      await store.save([first, fork]);
      expect(
        (await disk.log.read(fork.id)).first['payload']['forked_from_id'],
        rolloutId(first.id),
      );
      final boundary = first.turns.last.id;
      first.revert(beforeTurnId: boundary);
      await store.save([first, fork], changed: first);
      final loaded = await store.load();
      expect(loaded.first.turns.single.question, 'q1');
      expect(loaded.last.forkedFrom, first.id);
      expect(loaded.last.turns.single.usage.single['inherited'], isTrue);
      expect(
        (await disk.log.read(first.id)).last['luma']['state']['beforeTurnId'],
        boundary,
      );
    },
  );

  test(
    'A queued snapshot is independent of later changes to mutable metadata',
    () async {
      first
        ..title = 'Title'
        ..pinned = true
        ..archived = true
        ..lineHeight = 1.8
        ..assistantId = 'assistant'
        ..tags = ['a']
        ..anchor = ReadingAnchor(turnId: first.turns.first.id, offset: 15.5)
        ..draft = 'draft'
        ..draftAttachments = [
          {'name': 'a'},
        ];
      first.turns.first
        ..usage.add({'total': 12})
        ..tools.add({'name': 'clock'});
      final pending = store.save([first]);
      first.tags.clear();
      first.turns.first.usage.first['total'] = 20;
      first.draftAttachments.first['name'] = 'b';
      await pending;
      final loaded = (await store.load()).single;
      expect(loaded.title, 'Title');
      expect(loaded.pinned && loaded.archived, isTrue);
      expect(loaded.lineHeight, 1.8);
      expect(loaded.assistantId, 'assistant');
      expect(loaded.tags, ['a']);
      expect(loaded.anchor?.turnId, first.turns.first.id);
      expect(loaded.anchor?.offset, 15.5);
      expect(loaded.draft, 'draft');
      expect(loaded.draftAttachments.single['name'], 'a');
      expect(loaded.turns.first.usage.single['total'], 12);
      expect(loaded.turns.first.tools.single['name'], 'clock');
    },
  );

  test(
    'Streaming retry interrupted on disk preserves the old selected answer',
    () async {
      final turn = first.turns.first;
      turn.regenerate('b', endpoint: 'b');
      turn.answer = 'partial';
      await store.save([first]);
      final recovered = (await ConversationStore(disk).load()).single;
      expect(recovered.turns.single.answer, 'answer1');
      expect(
        recovered.turns.single.versions.last.status,
        AnswerStatus.interrupted,
      );
      expect(recovered.turns.single.versions.last.answer, 'partial');
      expect(recovered.requiresConfirmation('a'), isTrue);
    },
  );

  test(
    'Queued saves, deletion and re-adding the same ID keep the latest value',
    () async {
      await store.save([first, second]);
      final deletion = store.save([second]);
      final insertion = store.save([first, second], changed: second);
      await deletion;
      await insertion;
      final restored = await store.load();
      expect(restored.map((v) => v.id), [first.id, second.id]);
    },
  );

  test('A deletion queued during creation can be undone', () async {
    final creation = store.save([first, second]);
    final removal = store.save([second], changed: second);
    await creation;
    final undo = store.save([first, second], changed: second);
    await Future.wait([removal, undo]);
    final restored = await ConversationStore(disk).load();
    expect(restored.map((thread) => thread.id), [first.id, second.id]);
  });

  test('A late save after deletion cannot replace the other stream', () async {
    await store.save([first, second]);
    first.turns.single.regenerate('m', endpoint: 'a');
    second.turns.single.regenerate('m', endpoint: 'b');
    first.turns.single.answer = 'a partial';
    final writing = store.save([first, second], changed: first);
    second.turns.single.answer = 'b partial';
    final switched = store.save([second, first], changed: second);
    final deletion = store.save([second]);
    first.turns.single.answer = 'a late';
    final lateSave = store.save([second], changed: first);
    await Future.wait([writing, switched, deletion, lateSave]);
    expect(await disk.log.read(first.id), isEmpty);
    final restored = (await ConversationStore(disk).load()).single;
    final interrupted = restored.turns.single.versions.last;
    expect(interrupted.answer, 'b partial');
    expect(interrupted.status, AnswerStatus.interrupted);
  });

  test('Queued edits do not rewrite an unrelated conversation file', () async {
    await store.save([first, second]);
    final untouched = journal(second);
    final content = '${await untouched.readAsString()}\n';
    await untouched.writeAsString(content);
    first.draft = 'one';
    final writing = store.save([first, second], changed: first);
    first.draft = 'two';
    final following = store.save([first, second], changed: first);
    await writing;
    await following;
    expect(await untouched.readAsString(), content);
    expect((await store.load()).first.draft, 'two');
  });

  test(
    'A failed write keeps the old file and does not poison subsequent saves',
    () async {
      await store.save([first]);
      final file = journal(first);
      final backup = await file.rename('${file.path}.backup');
      final blocker = await Directory(file.path).create();
      first.draft = 'retry later';
      await expectLater(
        store.save([first]),
        throwsA(isA<FileSystemException>()),
      );
      await blocker.delete();
      await backup.rename(file.path);
      expect((await ConversationStore(disk).load()).single.draft, isEmpty);
      await store.save([first]);
      expect((await store.load()).single.draft, 'retry later');
    },
  );

  test(
    'Deleting a chat after its index write failed removes its file',
    () async {
      await store.save([second]);
      final index = indexFile();
      final blocker = await Directory(
        '${disk.root.path}/session_index.json.$pid.tmp',
      ).create();
      await expectLater(
        store.save([first, second], changed: first),
        throwsA(isA<FileSystemException>()),
      );
      await blocker.delete();
      second.draft = 'still working';
      await store.save([second], changed: second);
      await index.writeAsString('{');
      final restored = await ConversationStore(disk).load();
      expect(restored.map((thread) => thread.id), [second.id]);
      expect(restored.single.draft, 'still working');
    },
  );

  test('A partial deletion can be rolled back by the next chat save', () async {
    final local = ConversationStore(_FailingVault(disk.root));
    await local.save([first, second]);
    await expectLater(local.save([]), throwsA(isA<FileSystemException>()));
    second.draft = 'newer';
    await local.save([first, second], changed: second);
    final restored = await ConversationStore(disk).load();
    expect(restored.map((thread) => thread.id), [first.id, second.id]);
    expect(restored.first.turns.single.answer, 'answer1');
    expect(restored.last.draft, 'newer');
  });
}
