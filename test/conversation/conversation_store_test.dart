import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luma_agent/data.dart';
import 'package:luma_agent/file_vault.dart';
import 'package:luma_agent/infrastructure/storage/conversation_store.dart';

class _Memory extends Vault {
  final data = <String, dynamic>{};
  @override
  Future<List> loadRows() async => [];
  @override
  Future<dynamic> read(String name) async => data[name];
  @override
  Future<void> save(String name, Object value) async {
    data[name] = jsonDecode(jsonEncode(value));
  }
}

class _FailSecondDelete extends FileVault {
  _FailSecondDelete(super.root);

  int deletes = 0;

  @override
  Future<void> deleteConversation(String id) async {
    if (++deletes == 2) throw const FileSystemException('deletion failed');
    await super.deleteConversation(id);
  }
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

  test(
    'Split files skip temporary chats and leave unrelated data untouched',
    () async {
      await disk.save('history', ['legacy']);
      await disk.putRow({'id': '123'});
      await disk.save('conversation-other', ['unrelated']);
      expect(await store.load(), isEmpty);
      final ephemeral = Thread('x', temporary: true)..draft = 'private';
      await store.save([first, second, ephemeral]);
      expect(
        await disk.conversationIds(),
        unorderedEquals([first.id, second.id]),
      );
      final index = await disk.read('conversation-index');
      expect(index['threads'], hasLength(2));
      expect(jsonEncode(index), isNot(contains('private')));
      expect(jsonEncode(index), isNot(contains('answer1')));
      await store.save([second]);
      expect(await disk.conversationIds(), [second.id]);
      expect((await ConversationStore(disk).load()).single.id, second.id);
      await store.save([]);
      expect(await disk.conversationIds(), isEmpty);
      expect(await disk.read('history'), ['legacy']);
      expect(await disk.read('conversation-other'), ['unrelated']);
      expect((await disk.loadRows()).single['id'], '123');
    },
  );

  test(
    'One unreadable session survives a subsequent save of a healthy session',
    () async {
      await store.save([first, second]);
      final damaged = disk.file('conversation-${first.id}');
      await damaged.writeAsString('{');
      final reloaded = ConversationStore(disk);
      final visible = await reloaded.load();
      expect(visible.single.turns.single.answer, 'answer2');
      expect(reloaded.damagedCount, 1);
      visible.single.draft = 'kept';
      await reloaded.save(visible);
      expect(await damaged.readAsString(), '{');
      await damaged.writeAsString(jsonEncode(first));
      expect(await store.load(), hasLength(2));
    },
  );

  test('Broken index recovers valid files and skips invalid content', () async {
    await store.save([first, second]);
    await disk.file('conversation-index').writeAsString('{');
    await disk.save('conversation-${first.id}', {'id': first.id, 'turns': []});
    expect((await store.load()).single.id, second.id);
    expect(store.damagedCount, 1);
    expect(store.indexRecovered, isTrue);
  });

  test(
    'Wrongly typed metadata cannot block loading the next conversation',
    () async {
      await store.save([first, second]);
      await disk.save(
        'conversation-${first.id}',
        first.toJson()..['anchor'] = true,
      );
      expect((await store.load()).single.id, second.id);
      expect(store.damagedCount, 1);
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
        ..bookmarked = true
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
      expect(loaded.turns.first.bookmarked, isTrue);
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
    expect(await disk.conversationIds(), [second.id]);
    final restored = (await ConversationStore(disk).load()).single;
    final interrupted = restored.turns.single.versions.last;
    expect(interrupted.answer, 'b partial');
    expect(interrupted.status, AnswerStatus.interrupted);
  });

  test('Injected memory vault keeps the history fixture interface', () async {
    final memory = _Memory();
    final local = ConversationStore(memory);
    await memory.save('history', [first]);
    expect((await local.load()).single.id, first.id);
    await local.save([first, second], changed: second);
    expect(memory.data['history'], hasLength(2));
    await local.save([]);
    expect(memory.data['history'], isEmpty);
  });

  test('Queued edits do not rewrite an unrelated conversation file', () async {
    await store.save([first, second]);
    final untouched = disk.file('conversation-${second.id}');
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
      final file = disk.file('conversation-${first.id}');
      final blocker = await Directory('${file.path}.$pid.tmp').create();
      first.draft = 'retry later';
      await expectLater(
        store.save([first]),
        throwsA(isA<FileSystemException>()),
      );
      expect((await ConversationStore(disk).load()).single.draft, isEmpty);
      await blocker.delete();
      await store.save([first]);
      expect((await store.load()).single.draft, 'retry later');
    },
  );

  test(
    'Deleting a chat after its index write failed removes its file',
    () async {
      await store.save([second]);
      final index = disk.file('conversation-index');
      final blocker = await Directory('${index.path}.$pid.tmp').create();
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
    final local = ConversationStore(_FailSecondDelete(disk.root));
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
